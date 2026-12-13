import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'unverified accounts can read and reauthenticate before writing',
    () async {
      final project = Uri.parse('https://example.supabase.co');
      final requests = <String>[];
      final guard = AccountWriteGuard();
      final client = guard.wrap(
        project,
        inner: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          return http.Response('', 200);
        }),
      );
      addTearDown(client.close);

      await client.get(project.resolve('/rest/v1/profiles'));
      await client.post(project.resolve('/rest/v1/rpc/get_my_payment_summary'));
      await client.post(project.resolve('/rest/v1/rpc/get_my_roommates'));
      await client.post(project.resolve('/auth/v1/token'));
      await client.post(project.resolve('/auth/v1/logout'));
      final denied = isA<AccountVerificationRequiredException>().having(
        (error) => AppFailure.from(error).message,
        'message',
        'Reconnect to verify your account before making changes.',
      );
      await expectLater(
        client.post(project.resolve('/rest/v1/tickets')),
        throwsA(denied),
      );
      await expectLater(
        client.post(project.resolve('/storage/v1/object/avatars/test.jpg')),
        throwsA(denied),
      );
      expect(requests, [
        'GET /rest/v1/profiles',
        'POST /rest/v1/rpc/get_my_payment_summary',
        'POST /rest/v1/rpc/get_my_roommates',
        'POST /auth/v1/token',
        'POST /auth/v1/logout',
      ]);

      guard.verified = true;
      await client.post(project.resolve('/rest/v1/tickets'));
      expect(requests.last, 'POST /rest/v1/tickets');
    },
  );

  test('a timed-out password response cannot replace the next session', () async {
    final project = Uri.parse('https://example.supabase.co');
    final transport = _PasswordTransport();
    final client = AccountWriteGuard().wrap(
      project,
      inner: transport,
      authTimeout: const Duration(milliseconds: 100),
    );
    final auth = GoTrueClient(
      url: '$project/auth/v1',
      autoRefreshToken: false,
      httpClient: client,
    );
    addTearDown(auth.dispose);
    addTearDown(client.close);

    final first = auth.signInWithPassword(
      email: 'first@example.com',
      password: 'first',
    );
    await expectLater(
      first,
      throwsA(
        isA<AuthRetryableFetchException>().having(
          (error) => AppFailure.from(error).kind,
          'failure kind',
          FailureKind.timeout,
        ),
      ),
    );
    await transport.firstAbort;
    expect(auth.currentSession, isNull);

    await auth.signInWithPassword(
      email: 'second@example.com',
      password: 'second',
    );
    expect(auth.currentUser?.id, 'second');

    // The fake transport ignores cancellation and delivers a late body anyway.
    transport.firstBody.add(_authBody('first'));
    await transport.firstBody.close();
    expect(auth.currentUser?.id, 'second');
  });
}

class _PasswordTransport extends http.BaseClient {
  final firstBody = StreamController<List<int>>();
  late Future<void> firstAbort;
  var _requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.queryParameters['grant_type'], 'password');
    if (++_requests == 1) {
      firstAbort = (request as http.AbortableRequest).abortTrigger!;
      return http.StreamedResponse(firstBody.stream, 200);
    }
    return http.StreamedResponse(Stream.value(_authBody('second')), 200);
  }

  @override
  void close() {
    if (!firstBody.isClosed) unawaited(firstBody.close());
    super.close();
  }
}

List<int> _authBody(String userId) => utf8.encode(
  jsonEncode({
    'access_token': 'test-token-$userId',
    'token_type': 'bearer',
    'refresh_token': 'refresh-token-$userId',
    'user': {'id': userId},
  }),
);
