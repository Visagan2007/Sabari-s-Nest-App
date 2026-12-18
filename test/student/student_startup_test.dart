import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/student/student_dashboard.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TimeService.resetForTesting();
    addTearDown(TimeService.resetForTesting);
  });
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
    Future<void> Function(http.Request)? beforeRead,
    String accessToken = 'test-session-token',
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient((request) async {
      requests.add(request);
      await beforeRead?.call(request);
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
          'access_token': accessToken,
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

  Future<void> waitForText(
    WidgetTester tester,
    String label, {
    bool visible = true,
  }) async {
    // Supabase decodes JSON in its worker isolate, outside the fake clock.
    final stopwatch = Stopwatch()..start();
    while (find.text(label).evaluate().isNotEmpty != visible) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      // Advance motion and debounced refresh work alongside the HTTP isolate.
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump();
    expect(find.text(label), visible ? findsOneWidget : findsNothing);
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
      await waitForText(tester, 'Lunch');
      await waitForText(tester, 'Loading rent summary…', visible: false);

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

      final scrollable = find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.fling(scrollable.first, const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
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
      expect(tester.takeException(), isNull);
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
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('Home opens while the avatar and summary reads are stalled', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final avatar = Completer<void>();
    final summary = Completer<void>();
    final transport = await initialize(
      tester,
      requests,
      beforeRead: (request) async {
        if (request.url.queryParameters['select'] == 'avatar_url') {
          await avatar.future;
        }
        if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
          await summary.future;
        }
      },
    );
    try {
      await tester.pumpWidget(
        const MaterialApp(home: StudentDashboardScreen()),
      );
      expect(find.text('Campus Support Desk'), findsOneWidget);
      expect(find.text('Loading rent summary…'), findsOneWidget);
      expect(find.text('Payments'), findsOneWidget);

      await waitForText(tester, 'Lunch');
      expect(find.text('Loading rent summary…'), findsOneWidget);
      summary.complete();
      await waitForText(tester, 'Room 102 • Bed 2');
      expect(avatar.isCompleted, isFalse);
      expect(tester.takeException(), isNull);
    } finally {
      if (!summary.isCompleted) summary.complete();
      avatar.complete();
      await close(tester, transport);
    }
  });

  testWidgets('Home shows same-session saved rent and meals before refresh', (
    tester,
  ) async {
    TimeService.configureForTesting(
      clock: () => DateTime.utc(2026, 10, 15, 10),
    );
    String encode(Map<String, Object> json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final header = encode({'alg': 'HS256', 'typ': 'JWT'});
    final claims = encode({
      'iss': 'https://example.supabase.co/auth/v1',
      'sub': userId,
      'session_id': 'home-saved-session',
      'exp':
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
          1000,
    });
    final network = Completer<void>();
    final transport = await initialize(
      tester,
      [],
      beforeRead: (_) => network.future,
      accessToken: '$header.$claims.AA',
    );
    try {
      await tester.runAsync(() async {
        final scope = StudentReadCache.scopeFor(
          Supabase.instance.client.auth.currentSession,
        )!;
        await StudentReadCache.instance.write(scope, 'payments', {
          'profile': freshProfile,
          'invoices': [
            {
              'id': 'invoice-saved',
              'amount_due': 8500,
              'amount_paid': 0,
              'status': 'pending',
              'month_year': 'October 2026',
            },
          ],
        });
        await StudentReadCache.instance.write(scope, 'home.meals', {
          'date': DateFormat('yyyy-MM-dd').format(TimeService.now()),
          'meals': ['lunch'],
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: StudentDashboardScreen(initialProfile: initialProfile()),
        ),
      );
      await waitForText(tester, 'October 2026 Rent');
      await waitForText(tester, 'Going');
      expect(find.text('Showing saved data.'), findsOneWidget);
      expect(find.text('Room 101 • Bed 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      network.complete();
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
        await waitForText(tester, 'Lunch');
        await waitForText(tester, 'Loading rent summary…', visible: false);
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
        await waitForText(tester, 'Lunch');

        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Room not assigned yet'), findsNothing);
        expect(find.text('Payment Complete • View Ledger'), findsNothing);
        expect(find.text('Campus Support Desk'), findsOneWidget);
        expect(find.text('Skip'), findsNWidgets(3));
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
        final mealReadsBeforeRetry = requests
            .where((request) => request.url.path.endsWith('/mess_opt_ins'))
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
            (request) => request.url.path.endsWith('/mess_opt_ins'),
          ),
          hasLength(mealReadsBeforeRetry),
        );
        expect(
          requests.where(
            (request) =>
                request.url.path.endsWith('/rpc/get_my_payment_summary'),
          ),
          hasLength(summaryReadsBeforeRetry + 1),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );
}
