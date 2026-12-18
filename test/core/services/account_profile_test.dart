import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';
  const profileRow = {
    'id': userId,
    'role': ' Student ',
    'name': 'Sabari Kumar',
    'room_no': '101',
    'bed_no': 'A',
    'avatar_url': 'https://example.com/avatar.jpg',
  };

  http.Response response(Map<String, dynamic> body, http.Request request) =>
      http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );

  SupabaseClient clientFor(MockClient transport) {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(() async {
      await client.dispose();
      transport.close();
    });
    return client;
  }

  test(
    'one server read supplies role and the initial resident profile',
    () async {
      final requests = <http.Request>[];
      final client = clientFor(
        MockClient((request) async {
          requests.add(request);
          return response(profileRow, request);
        }),
      );

      final profile = await loadAccountProfile(client, userId);

      expect(requests, hasLength(1));
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/rest/v1/profiles');
      expect(request.url.queryParameters['id'], 'eq.$userId');
      expect(request.url.queryParameters['select']!.split(',').toSet(), {
        'id',
        'role',
        'name',
        'room_no',
        'bed_no',
        'avatar_url',
        'is_approved',
      });
      expect(profile.userId, userId);
      expect(profile.role, 'student');
      expect(profile.name, 'Sabari Kumar');
      expect(profile.roomNo, '101');
      expect(profile.bedNo, 'A');
      expect(profile.avatarUrl, 'https://example.com/avatar.jpg');
    },
  );

  test('nullable resident details do not block a valid account', () {
    final profile = AccountProfile.fromJson({
      'id': userId,
      'role': 'professional',
    }, userId: userId);

    expect(profile.role, 'professional');
    expect(profile.name, isNull);
    expect(profile.roomNo, isNull);
    expect(profile.bedNo, isNull);
    expect(profile.avatarUrl, isNull);
  });

  test('an unknown or missing role never becomes resident access', () {
    for (final role in [null, '', 'owner', 'superadmin']) {
      expect(
        () => AccountProfile.fromJson({
          'id': userId,
          'role': role,
        }, userId: userId),
        throwsStateError,
      );
    }
  });

  test('a snapshot for a different account is rejected', () {
    expect(
      () => AccountProfile.fromJson({
        ...profileRow,
        'id': 'other-resident',
      }, userId: userId),
      throwsStateError,
    );
  });

  test('a stalled account read times out and a later retry succeeds', () async {
    final stalledResponse = Completer<http.Response>();
    late http.Request stalledRequest;
    var calls = 0;
    final client = clientFor(
      MockClient((request) async {
        if (++calls == 1) {
          stalledRequest = request;
          return stalledResponse.future;
        }
        return response(profileRow, request);
      }),
    );

    await expectLater(
      loadAccountProfile(
        client,
        userId,
        timeout: const Duration(milliseconds: 20),
      ),
      throwsA(isA<TimeoutException>()),
    );
    stalledResponse.complete(response(profileRow, stalledRequest));

    expect((await loadAccountProfile(client, userId)).role, 'student');
    expect(calls, 2);
  });

  test('server denial remains an error instead of a role fallback', () async {
    final client = clientFor(
      MockClient(
        (request) async => http.Response(
          jsonEncode({'code': '42501', 'message': 'permission denied'}),
          403,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );

    await expectLater(
      loadAccountProfile(client, userId),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('partial payload without is_approved fails closed for residents but approves staff', () async {
    final profile = AccountProfile.fromJson({
      'id': userId,
      'role': 'student',
    }, userId: userId);
    expect(profile.isApproved, isFalse);
    expect(profile.canRestoreResidentDashboard, isFalse);

    final staff = AccountProfile.fromJson({
      'id': userId,
      'role': 'warden',
    }, userId: userId);
    expect(staff.isApproved, isTrue);
    expect(staff.canRestoreResidentDashboard, isFalse);

    final client = clientFor(
      MockClient((request) async => response(profileRow, request)),
    );
    final loaded = await loadAccountProfile(client, userId);
    expect(loaded.isApproved, isFalse);
  });

  test('empty or whitespace userId is rejected before reading', () async {
    var calls = 0;
    final client = clientFor(
      MockClient((request) async {
        calls++;
        return response(profileRow, request);
      }),
    );

    expect(
      () => AccountProfile.fromJson(profileRow, userId: ''),
      throwsStateError,
    );
    expect(
      () =>
          AccountProfile.fromJson({...profileRow, 'id': '   '}, userId: '   '),
      throwsStateError,
    );
    await expectLater(loadAccountProfile(client, '  '), throwsStateError);
    expect(calls, 0);
  });

  test(
    'legacy 42703 fallback approves resident and shares timeout budget',
    () async {
      var calls = 0;
      final client = clientFor(
        MockClient((request) async {
          calls++;
          if (calls == 1) {
            return http.Response(
              jsonEncode({'code': '42703', 'message': 'column does not exist'}),
              400,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return response(profileRow, request);
        }),
      );

      final loaded = await loadAccountProfile(client, userId);
      expect(calls, 2);
      expect(loaded.isApproved, isTrue);

      // Primary query succeeds with 42703 after 110ms of a 200ms budget;
      // fallback takes 140ms (< 200ms) so it only times out if it inherits the
      // remaining ~90ms budget rather than getting a fresh 200ms timeout.
      var sharedCalls = 0;
      final sharedBudgetClient = clientFor(
        MockClient((request) async {
          sharedCalls++;
          if (sharedCalls == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 110));
            return http.Response(
              jsonEncode({'code': '42703', 'message': 'column does not exist'}),
              400,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 140));
          return response(profileRow, request);
        }),
      );

      await expectLater(
        loadAccountProfile(
          sharedBudgetClient,
          userId,
          timeout: const Duration(milliseconds: 200),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(sharedCalls, 2);

      // Exhausted budget before issuing fallback throws immediately without
      // starting the fallback request.
      var exhaustedCalls = 0;
      final exhaustedClient = clientFor(
        MockClient((request) async {
          exhaustedCalls++;
          final spin = Stopwatch()..start();
          while (spin.elapsedMilliseconds < 25) {}
          return http.Response(
            jsonEncode({'code': '42703', 'message': 'column does not exist'}),
            400,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );

      await expectLater(
        loadAccountProfile(
          exhaustedClient,
          userId,
          timeout: const Duration(milliseconds: 10),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(exhaustedCalls, 1);
    },
  );
}
