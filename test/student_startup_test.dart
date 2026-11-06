import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/account_role.dart';
import 'package:hostel_admin/student/student_dashboard.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';
  const freshProfile = {
    'id': userId,
    'role': 'student',
    'name': 'Fresh Resident',
    'room_no': '102',
    'bed_no': 'B',
    'avatar_url': null,
  };

  AccountProfile initialProfile({String id = userId}) =>
      AccountProfile.fromJson({
        'id': id,
        'role': 'student',
        'name': 'Launch Resident',
        'room_no': '101',
        'bed_no': 'A',
        'avatar_url': null,
      }, userId: id);

  Future<MockClient> initialize(
    WidgetTester tester,
    List<http.Request> requests, {
    bool Function()? failSummary,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient((request) async {
      requests.add(request);
      final summary = request.url.path.endsWith('/rpc/get_my_payment_summary');
      if (summary && failSummary?.call() == true) {
        return http.Response(
          jsonEncode({'code': '503', 'message': 'service unavailable'}),
          503,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      final Object body = summary
          ? {'invoices': <Object>[], 'profile': freshProfile}
          : request.url.path.endsWith('/profiles')
          ? freshProfile
          : <Object>[];
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    });
    await tester.runAsync(() async {
      await Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        httpClient: transport,
        // Screen recovery is tested independently of SDK GET backoff.
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
        realtimeClientOptions: RealtimeClientOptions(
          // These tests exercise HTTP loading, without opening real sockets.
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      );
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-session-token',
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

  Future<void> waitForText(WidgetTester tester, String label) async {
    // Supabase decodes JSON in its worker isolate, outside the fake clock.
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      // Advance motion and debounced refresh work alongside the HTTP isolate.
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text(label).evaluate().isNotEmpty) return;
    }
    expect(find.text(label), findsOneWidget);
  }

  Future<void> close(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets('launch profile is reused, then refresh reads current details', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final transport = await initialize(tester, requests);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: StudentDashboardScreen(initialProfile: initialProfile()),
        ),
      );
      await waitForText(tester, 'Room 101 • Bed 1');

      expect(find.textContaining(', Launch'), findsOneWidget);
      expect(
        requests.where((request) => request.url.path.endsWith('/profiles')),
        isEmpty,
      );
      expect(
        requests.where(
          (request) => request.url.path.endsWith('/rpc/get_my_payment_summary'),
        ),
        hasLength(1),
      );
      expect(
        requests.where((request) => request.url.path.endsWith('/mess_opt_ins')),
        hasLength(1),
      );
      expect(
        requests.where((request) => request.url.path.endsWith('/rent_ledger')),
        isEmpty,
      );

      final refresh = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );
      await tester.runAsync(() async {
        await refresh.onRefresh();
        await Future<void>.delayed(Duration.zero);
      });
      await waitForText(tester, 'Room 102 • Bed 2');

      expect(find.textContaining(', Fresh'), findsOneWidget);
      final profileRequests = requests
          .where((request) => request.url.path.endsWith('/profiles'))
          .toList();
      expect(profileRequests, hasLength(1));
      expect(
        profileRequests.map((request) => request.url.queryParameters['select']),
        ['avatar_url'],
      );
      expect(
        requests.where(
          (request) => request.url.path.endsWith('/rpc/get_my_payment_summary'),
        ),
        hasLength(2),
      );
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('a different user snapshot is ignored by home and avatar', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final transport = await initialize(tester, requests);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: StudentDashboardScreen(
            initialProfile: initialProfile(id: 'other-resident'),
          ),
        ),
      );
      await waitForText(tester, 'Room 102 • Bed 2');

      expect(find.textContaining(', Launch'), findsNothing);
      expect(find.textContaining(', Fresh'), findsOneWidget);
      final profileRequests = requests
          .where((request) => request.url.path.endsWith('/profiles'))
          .toList();
      expect(profileRequests, hasLength(1));
      expect(
        profileRequests.every(
          (request) => request.url.queryParameters['id'] == 'eq.$userId',
        ),
        isTrue,
      );
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets(
    'Home has one compact aging notice without a duplicate avatar notice',
    (tester) async {
      final requests = <http.Request>[];
      final transport = await initialize(tester, requests);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentDashboardScreen(initialProfile: initialProfile()),
          ),
        );
        await waitForText(tester, 'Room 101 • Bed 1');
        await tester.pump(const Duration(minutes: 5));
        expect(find.textContaining('Last updated'), findsOneWidget);
        expect(find.text('Refresh'), findsOneWidget);
        expect(find.textContaining('Data may be outdated'), findsNothing);
        expect(find.textContaining(', Launch'), findsOneWidget);
        await tester.tap(find.text('Refresh'));
        await waitForText(tester, 'Room 102 • Bed 2');
        expect(find.textContaining('Last updated'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'failed initial Home data shows Retry and a fresh read recovers',
    (tester) async {
      var failSummary = true;
      final requests = <http.Request>[];
      final transport = await initialize(
        tester,
        requests,
        failSummary: () => failSummary,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentDashboardScreen(initialProfile: initialProfile()),
          ),
        );
        await waitForText(tester, 'Service temporarily unavailable');

        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Room not assigned yet'), findsNothing);
        expect(find.text('Payment Complete • View Ledger'), findsNothing);
        expect(find.text('Skip'), findsNothing);
        expect(
          requests.where((request) => request.url.path.endsWith('/profiles')),
          isEmpty,
        );

        final summaryReadsBeforeRetry = requests
            .where(
              (request) =>
                  request.url.path.endsWith('/rpc/get_my_payment_summary'),
            )
            .length;
        failSummary = false;
        await tester.tap(find.text('Retry'));
        await tester.pump();
        await waitForText(tester, 'Room 102 • Bed 2');

        expect(find.textContaining(', Fresh'), findsOneWidget);
        expect(find.textContaining('Unable to load Home'), findsNothing);
        final profileRequests = requests
            .where((request) => request.url.path.endsWith('/profiles'))
            .toList();
        expect(profileRequests, isEmpty);
        expect(
          requests.where(
            (request) =>
                request.url.path.endsWith('/rpc/get_my_payment_summary'),
          ),
          hasLength(summaryReadsBeforeRetry + 1),
        );
      } finally {
        await close(tester, transport);
      }
    },
  );
}
