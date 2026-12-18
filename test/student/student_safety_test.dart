import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/features/mess/mess_management_screen.dart';
import 'package:hostel_admin/features/mess/mess_menu_card.dart';
import 'package:hostel_admin/features/outpass/student_outpass_screen.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/widgets/autopay_card.dart';
import 'package:hostel_admin/student/student_dashboard.dart';
import 'package:hostel_admin/student/student_home_screen.dart';
import 'package:hostel_admin/student/student_payments_screen.dart';
import 'package:hostel_admin/student/student_profile_screen.dart';
import 'package:hostel_admin/student/student_room_screen.dart';
import 'package:hostel_admin/student/student_ticket_detail_screen.dart';
import 'package:hostel_admin/student/student_tickets_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AccountWriteGuard.instance.verified = false;
    TimeService.resetForTesting();
    addTearDown(() {
      AccountWriteGuard.instance.verified = false;
      TimeService.resetForTesting();
    });
  });

  Future<MockClient> initialize(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond, {
    bool signedIn = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(respond);
    await tester.runAsync(() async {
      await Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        httpClient: transport,
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      );
      if (signedIn) {
        await Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'test-session-token',
            'token_type': 'bearer',
            'user': {'id': userId},
          }),
        );
      }
    });
    return transport;
  }

  http.Response response(
    http.Request request,
    Object body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<void> waitForText(WidgetTester tester, String label) async {
    final stopwatch = Stopwatch()..start();
    while (find.text(label).evaluate().isEmpty) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();
    expect(find.text(label), findsWidgets);
  }

  Future<void> pullToRefresh(
    WidgetTester tester, {
    Finder? refreshFinder,
  }) async {
    final target = find.descendant(
      of: refreshFinder ?? find.byType(RefreshIndicator),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.fling(target.first, const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets('autopay remains stable when resized with reduced motion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transport = await initialize(
      tester,
      (request) async => response(request, []),
      signedIn: false,
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const Scaffold(body: AutopayCard()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final width in [280.0, 520.0, 390.0]) {
        tester.view.physicalSize = Size(width, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Width: $width');
      }
    } finally {
      await close(tester, transport);
    }
  });

  final responsiveScreens =
      <String, ({Widget Function() build, String ready, String? open})>{
        'home': (
          build: () => StudentHomeScreen(onNavigateTab: (_) {}),
          ready: 'Room 101 • Bed 1',
          open: null,
        ),
        'profile': (
          build: () => const StudentProfileScreen(),
          ready: 'Resident Student',
          open: null,
        ),
        'tickets': (
          build: () => const StudentTicketsScreen(),
          ready: 'Fan repair request',
          open: null,
        ),
        'ticket form': (
          build: () => const StudentTicketsScreen(),
          ready: 'Fan repair request',
          open: 'Raise Ticket',
        ),
        'outpass': (
          build: () => const StudentOutpassScreen(),
          ready: 'DIGITAL GATE PASS',
          open: null,
        ),
        'outpass form': (
          build: () => const StudentOutpassScreen(),
          ready: 'No Active Gate Pass',
          open: 'New Request',
        ),
        'meal plan': (
          build: () => const MessMealPlanScreen(),
          ready: 'Attending Dinner?',
          open: null,
        ),
        'mess attendance': (
          build: () => const MessManagementScreen(),
          ready: 'Resident Student',
          open: null,
        ),
      };
  for (final entry in responsiveScreens.entries) {
    testWidgets('${entry.key} fits resident viewport and text sizes', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.utc(2026, 10, 15, 10, 0);
      TimeService.configureForTesting(clock: () => now);
      final profile = <String, Object?>{
        'id': userId,
        'name': 'Resident Student',
        'role': 'student',
        'room_no': '101',
        'bed_no': 'A',
        'avatar_url': null,
        'phone': '9876543210',
        'institution': 'Anna University',
        'created_at': '2026-08-01T00:00:00Z',
        'deposit_paid': true,
        'security_deposit': 10000,
      };
      final invoice = <String, Object?>{
        'id': 'invoice-1',
        'amount_due': 8500,
        'amount_paid': 0,
        'status': 'pending',
        'month_year': 'October 2026',
        'due_date': now.add(const Duration(days: 3)).toIso8601String(),
        'created_at': now.toIso8601String(),
      };
      final pass = <String, Object?>{
        'id': 'outpass-1',
        'student_id': userId,
        'status': 'approved',
        'destination': 'Home',
        'purpose': 'Family Visit',
        'leave_type': 'Day Out',
        'departure_time': now.add(const Duration(hours: 1)).toIso8601String(),
        'return_time': now.add(const Duration(hours: 3)).toIso8601String(),
        'created_at': now.toIso8601String(),
        'profiles': {'name': 'Resident Student', 'room_no': '101'},
      };
      final transport = await initialize(tester, (request) async {
        final path = request.url.path;
        final query = request.url.queryParameters;
        final Object body;
        if (path.endsWith('/profiles')) {
          body = query.containsKey('role') ? [profile] : profile;
        } else if (path.endsWith('/rent_ledger')) {
          body = query['limit'] == '1' ? invoice : [invoice];
        } else if (path.endsWith('/mess_opt_ins')) {
          body = [
            for (final meal in ['breakfast', 'lunch', 'dinner'])
              {'resident_id': userId, 'meal_type': meal},
          ];
        } else if (path.endsWith('/tickets')) {
          body = [
            {
              'id': 'ticket-1',
              'student_id': userId,
              'title': 'Fan repair request',
              'description': 'The ceiling fan needs repair',
              'location': 'Room 101',
              'status': 'Open',
              'priority': 'Medium',
              'created_at': now.toIso8601String(),
              'categories': {'id': 'category-1', 'name': 'Electrical'},
            },
          ];
        } else if (path.endsWith('/categories')) {
          body = [
            {'id': 'category-1', 'name': 'Electrical'},
          ];
        } else if (path.endsWith('/outpasses')) {
          body =
              entry.key == 'outpass form' || query['or']!.contains('completed')
              ? <Object>[]
              : [pass];
        } else {
          body = <Object>[];
        }
        return response(request, body);
      });
      final layoutErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        layoutErrors.add(details);
        previousErrorHandler?.call(details);
      };
      try {
        var opened = false;
        for (final (width, scale) in const [
          (1280.0, 1.0),
          (360.0, 2.0),
          (1920.0, 2.0),
        ]) {
          tester.view.physicalSize = Size(width, 1000);
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: entry.value.build(),
            ),
          );
          if (!opened) {
            await waitForText(tester, entry.value.ready);
            if (entry.value.open case final label?) {
              await tester.tap(find.text(label));
            }
            opened = true;
          }
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason:
                '${entry.key}: $width px / $scale text\n'
                '${layoutErrors.map((error) => error.toString()).join('\n')}',
          );
        }
      } finally {
        FlutterError.onError = previousErrorHandler;
        await close(tester, transport);
      }
    });
  }

  testWidgets(
    'room slots tolerate blank names without allocating a resident twice',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final transport = await initialize(tester, (request) async {
        final path = request.url.path;
        final Object body = path.endsWith('/profiles')
            ? {'id': userId, 'room_no': '101', 'bed_no': 'A'}
            : path.endsWith('/rpc/get_my_roommates')
            ? [
                {'id': userId, 'name': '', 'bed_no': null},
                {'id': 'resident-2', 'name': ' ', 'bed_no': null},
              ]
            : path.endsWith('/rooms')
            ? {'id': 'room-1', 'floor_number': 1}
            : [
                {'bed_identifier': 'A', 'resident_id': userId},
                {'bed_identifier': 'B', 'resident_id': 'resident-2'},
                {'bed_identifier': 'C', 'resident_id': null},
              ];
        return response(request, body);
      });
      try {
        for (final (width, scale) in const [
          (1280.0, 1.0),
          (360.0, 2.0),
          (1920.0, 2.0),
        ]) {
          tester.view.physicalSize = Size(width, 1000);
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: const StudentRoomScreen(),
            ),
          );
          await waitForText(tester, 'Room 101');
          await tester.pumpAndSettle();
          expect(find.text('Roommate'), findsNWidgets(2));
          expect(find.text('Available'), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: '$width px / $scale text',
          );
        }
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'Dashboard Payments shows one offline notice and silently refreshes its saved balance',
    (tester) async {
      final changes = StreamController<List<ConnectivityResult>>.broadcast(
        sync: true,
      );
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: changes.stream,
      );
      final refreshGate = Completer<void>();
      var holdPaymentRead = false;
      var paymentReads = 0;
      var amountDue = 100;
      final transport = await initialize(tester, (request) async {
        if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
          paymentReads++;
          if (holdPaymentRead) await refreshGate.future;
          return response(request, {
            'profile': {'name': 'Resident', 'room_no': '101', 'bed_no': 'A'},
            'invoices': [
              {
                'id': 'invoice-1',
                'amount_due': amountDue,
                'amount_paid': 0,
                'status': 'pending',
                'month_year': 'October 2026',
              },
            ],
          });
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? {
                  'name': 'Resident',
                  'room_no': '101',
                  'bed_no': 'A',
                  'avatar_url': null,
                }
              : <Object>[],
        );
      });
      try {
        final initialProfile = AccountProfile.fromJson({
          'id': userId,
          'role': 'student',
          'name': 'Resident',
          'room_no': '101',
          'bed_no': 'A',
          'avatar_url': null,
        }, userId: userId);
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: connectivity,
              child: StudentDashboardScreen(initialProfile: initialProfile),
            ),
          ),
        );
        await waitForText(tester, 'Room 101 • Bed 1');
        final paymentsDestination = find.descendant(
          of: find.byType(LiquidGlassNavigationBar),
          matching: find.text('Payments'),
        );
        expect(paymentsDestination, findsOneWidget);
        await tester.tap(paymentsDestination);
        await waitForText(tester, 'Total Payable Balance');
        expect(find.text(Money.format(100)), findsWidgets);

        changes.add([ConnectivityResult.none]);
        await tester.pump();
        expect(
          find.text(
            'No internet. Connect to Wi-Fi or mobile data to load updates.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Showing saved data'), findsNothing);
        expect(find.textContaining('You are offline.'), findsNothing);
        expect(find.text(Money.format(100)), findsWidgets);

        final refreshFinder = find.descendant(
          of: find.byType(StudentPaymentsScreen),
          matching: find.byType(RefreshIndicator),
        );
        expect(refreshFinder, findsOneWidget);
        final readsBeforeRefresh = paymentReads;
        holdPaymentRead = true;
        await pullToRefresh(tester, refreshFinder: refreshFinder);
        await tester.pump(const Duration(seconds: 4));
        expect(find.text('Refreshing…'), findsNothing);
        expect(find.textContaining('Still refreshing'), findsNothing);
        expect(find.textContaining('Showing saved data'), findsNothing);
        expect(find.text(Money.format(100)), findsWidgets);

        amountDue = 250;
        refreshGate.complete();
        await waitForText(tester, Money.format(250));
        await tester.pump(const Duration(seconds: 1));
        expect(paymentReads, greaterThan(readsBeforeRefresh));
        expect(find.text(Money.format(250)), findsWidgets);
        expect(
          find.text(
            'No internet. Connect to Wi-Fi or mobile data to load updates.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Showing saved data'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!refreshGate.isCompleted) refreshGate.complete();
        await close(tester, transport);
        connectivity.dispose();
        await changes.close();
      }
    },
  );

  testWidgets(
    'profile tolerates malformed dates and refuses insecure avatars or invented billing values',
    (tester) async {
      final transport = await initialize(
        tester,
        (request) async => response(
          request,
          request.url.path.endsWith('/profiles')
              ? {
                  'name': 'Resident',
                  'role': 'student',
                  'created_at': 'bad date',
                  'avatar_url': 'http://example.com/avatar.png',
                  'security_deposit': null,
                }
              : <Object>[],
        ),
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForText(tester, 'Resident');
        expect(find.text('Not recorded'), findsNWidgets(3));
        expect(find.text('01 Aug 2024'), findsNothing);
        expect(find.text('₹8,500/mo'), findsNothing);
        final avatar = tester.widget<CircleAvatar>(
          find.byType(CircleAvatar).first,
        );
        expect(avatar.backgroundImage, isNull);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'denied room reads explain access instead of claiming no assignment',
    (tester) async {
      final transport = await initialize(
        tester,
        (request) async => response(request, {
          'code': '42501',
          'message': 'permission denied',
        }, status: 403),
      );
      try {
        await tester.pumpWidget(const MaterialApp(home: StudentRoomScreen()));
        await waitForText(tester, 'Access denied');
        expect(find.text('Retry'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'ticket detail accepts short IDs and scopes cancellation while blocking duplicate writes',
    (tester) async {
      final requests = <http.Request>[];
      final updateGate = Completer<void>();
      final transport = await initialize(tester, (request) async {
        requests.add(request);
        if (request.method == 'PATCH') {
          await updateGate.future;
          return response(request, {'id': 'x'});
        }
        if (request.method == 'POST') return response(request, <Object>[]);
        if (request.url.path.endsWith('/ticket_activity')) {
          return response(request, <Object>[]);
        }
        return response(request, {
          'id': 'x',
          'title': 'Fan issue',
          'status': 'Open',
          'categories': [],
          'location': 'Room 101',
        });
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketDetailScreen(ticketId: 'x')),
        );
        await waitForText(tester, 'TKT-X');
        final read = requests.singleWhere(
          (request) =>
              request.method == 'GET' && request.url.path.endsWith('/tickets'),
        );
        expect(read.url.queryParameters['student_id'], 'eq.$userId');
        await tester.ensureVisible(find.text('Cancel Ticket'));
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await tester.pump();
        expect(find.text('Cancelling…'), findsOneWidget);
        final button = tester.widget<TextButton>(
          find.ancestor(
            of: find.text('Cancelling…'),
            matching: find.byType(TextButton),
          ),
        );
        expect(button.onPressed, isNull);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        final writes = requests
            .where((request) => request.method == 'PATCH')
            .toList();
        expect(writes, hasLength(1));
        expect(writes.single.url.queryParameters['student_id'], 'eq.$userId');
        expect(writes.single.url.queryParameters['status'], 'eq.Open');
        // Completing the request after leaving must not navigate or call setState.
        await tester.pumpWidget(const SizedBox.shrink());
        updateGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(tester.takeException(), isNull);
      } finally {
        if (!updateGate.isCompleted) updateGate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets('empty history is successful and offers a manual refresh', (
    tester,
  ) async {
    var reads = 0;
    final transport = await initialize(tester, (request) async {
      reads++;
      return response(request, {
        'profile': {'name': 'Resident'},
        'invoices': <Object>[],
      });
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: StudentPaymentsScreen()));
      await waitForText(tester, 'Total Payable Balance');
      await tester.tap(find.text('History & Receipts'));
      await waitForText(tester, 'No receipts match filter');
      await tester.pumpAndSettle();
      final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
      expect(view.state.hasLoaded, isTrue);
      expect(view.state.error, isNull);
      final readsBeforeRefresh = reads;
      await pullToRefresh(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(reads, greaterThan(readsBeforeRefresh));
      expect(find.text('No receipts match filter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets(
    'history preserves receipts on server failure and hides them on revoked access',
    (tester) async {
      var mode = 'ready';
      final transport = await initialize(tester, (request) async {
        if (mode != 'ready') {
          return response(request, {
            'code': mode == 'permission' ? '42501' : '500',
            'message': 'private backend detail',
          }, status: mode == 'permission' ? 403 : 500);
        }
        return response(request, {
          'profile': {'name': 'Resident'},
          'invoices': [
            {
              'id': 'invoice-1',
              'amount_due': 100,
              'amount_paid': 100,
              'status': 'paid',
              'month_year': 'October 2026',
            },
          ],
        });
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentPaymentsScreen()),
        );
        await waitForText(tester, 'Total Payable Balance');
        await tester.tap(find.text('History & Receipts'));
        await waitForText(tester, 'October 2026 Dues');
        await tester.pumpAndSettle();
        final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
        mode = 'server';
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.text('October 2026 Dues'), findsOneWidget);
        expect(
          find.textContaining('Service temporarily unavailable'),
          findsOneWidget,
        );
        expect(find.textContaining('Showing saved data.'), findsOneWidget);
        expect(find.textContaining('private backend detail'), findsNothing);
        mode = 'permission';
        await tester.tap(find.text('Retry'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.text('October 2026 Dues'), findsNothing);
        expect(find.text('Access denied'), findsOneWidget);
        expect(view.state.hasLoaded, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'saved ticket list and details render while server verification is pending',
    (tester) async {
      final pending = Completer<void>();
      final requests = <http.Request>[];
      final transport = await initialize(tester, (request) async {
        requests.add(request);
        await pending.future;
        final ticket = {
          'id': 'ticket-1',
          'title': 'Updated issue',
          'status': 'Open',
        };
        return response(
          request,
          request.url.queryParameters.containsKey('id') ? ticket : [ticket],
        );
      }, signedIn: false);
      try {
        FlutterSecureStorage.setMockInitialValues({});
        String encode(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value)));
        await tester.runAsync(() async {
          final client = Supabase.instance.client;
          await client.auth.setInitialSession(
            jsonEncode({
              'access_token':
                  '${encode({'alg': 'HS256'})}.'
                  '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': 'tickets-test'})}.AA',
              'token_type': 'bearer',
              'user': {'id': userId},
            }),
          );
          await StudentReadCache.instance.write(
            StudentReadCache.scopeFor(client.auth.currentSession)!,
            'tickets',
            [
              {'id': 'ticket-1', 'title': 'Saved fan issue', 'status': 'Open'},
            ],
          );
        });
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketsScreen()),
        );
        await waitForText(tester, 'Saved fan issue');
        expect(find.text('Showing saved data.'), findsOneWidget);
        expect(find.text('Cancel'), findsNothing);
        expect(requests, hasLength(1));
        expect(requests.single.url.path, endsWith('/tickets'));

        await tester.tap(find.text('Saved fan issue'));
        await waitForText(tester, 'Connect to see the latest ticket activity.');
        final detail = find.byType(StudentTicketDetailScreen);
        expect(
          find.descendant(of: detail, matching: find.text('Saved fan issue')),
          findsOneWidget,
        );
        expect(find.text('Cancel Ticket'), findsNothing);

        pending.complete();
        await waitForText(tester, 'Cancel Ticket');
        expect(
          find.descendant(of: detail, matching: find.text('Updated issue')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        if (!pending.isCompleted) pending.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'signed out ticket reads show session recovery without a request',
    (tester) async {
      var reads = 0;
      final transport = await initialize(tester, (request) async {
        reads++;
        return response(request, <Object>[]);
      }, signedIn: false);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AppSessionActions(
              onSignInAgain: () async {},
              child: const StudentTicketDetailScreen(ticketId: 'x'),
            ),
          ),
        );
        await waitForText(tester, 'Session expired');
        expect(find.text('Sign in again'), findsOneWidget);
        expect(reads, 0);
        expect(
          tester.widget<LoadStateView>(find.byType(LoadStateView)).state.error,
          isA<AppSessionExpiredException>(),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'uncertain cancellation blocks another write until a successful refresh',
    (tester) async {
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.method == 'PATCH') {
          writes++;
          throw TimeoutException('private transport detail');
        }
        return response(request, {
          'id': 'x',
          'title': 'Fan issue',
          'status': 'Open',
        });
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketDetailScreen(ticketId: 'x')),
        );
        await waitForText(tester, 'TKT-X');
        await tester.ensureVisible(find.text('Cancel Ticket'));
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await waitForText(tester, 'Refresh ticket');
        final finder = find.ancestor(
          of: find.text('Cancel Ticket'),
          matching: find.byType(TextButton),
        );
        expect(tester.widget<TextButton>(finder).onPressed, isNull);
        expect(writes, 1);
        expect(
          find.textContaining('Could not confirm the result.'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.text('Refresh ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Refresh ticket'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(tester.widget<TextButton>(finder).onPressed, isNotNull);
        expect(find.text('Refresh ticket'), findsNothing);
        expect(writes, 1);
        expect(find.textContaining('private transport detail'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'photo cancellation stays quiet and permission denial explains device settings',
    (tester) async {
      var denied = false;
      const channel = MethodChannel('plugins.flutter.io/image_picker');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (denied) throw PlatformException(code: 'photo_access_denied');
            return null;
          });
      final transport = await initialize(
        tester,
        (request) async => response(
          request,
          request.url.path.endsWith('/profiles')
              ? {'name': 'Resident', 'role': 'student'}
              : <Object>[],
        ),
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForText(tester, 'Resident');
        Future<void> pick() async {
          await tester.tap(find.byType(CircleAvatar).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Change Photo'));
          await tester.pumpAndSettle();
        }

        await pick();
        expect(find.text('Permission needed'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        denied = true;
        await pick();
        expect(find.text('Permission needed'), findsOneWidget);
        expect(find.textContaining('device Settings'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await close(tester, transport);
      }
    },
  );
}
