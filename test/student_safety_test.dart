import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/account_role.dart';
import 'package:hostel_admin/shared/app_connectivity.dart';
import 'package:hostel_admin/shared/app_failure.dart';
import 'package:hostel_admin/shared/app_state_widgets.dart';
import 'package:hostel_admin/shared/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/student_dashboard.dart';
import 'package:hostel_admin/student/student_payments_screen.dart';
import 'package:hostel_admin/student/student_profile_screen.dart';
import 'package:hostel_admin/student/student_room_screen.dart';
import 'package:hostel_admin/student/student_ticket_detail_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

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
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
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
        var refreshCompleted = false;
        unawaited(
          tester.widget<RefreshIndicator>(refreshFinder).onRefresh().then((_) {
            refreshCompleted = true;
          }),
        );
        await tester.pump(const Duration(seconds: 4));
        expect(find.text('Refreshing…'), findsNothing);
        expect(find.textContaining('Still refreshing'), findsNothing);
        expect(find.textContaining('Showing saved data'), findsNothing);
        expect(find.text(Money.format(100)), findsWidgets);

        amountDue = 250;
        refreshGate.complete();
        await waitForText(tester, Money.format(250));
        await tester.pump();
        expect(refreshCompleted, isTrue);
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
        final read = requests.singleWhere((request) => request.method == 'GET');
        expect(read.url.queryParameters['student_id'], 'eq.$userId');
        await tester.ensureVisible(find.text('Cancel Ticket'));
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pump();
        expect(find.text('Cancelling…'), findsOneWidget);
        final button = tester.widget<TextButton>(
          find.ancestor(
            of: find.text('Cancelling…'),
            matching: find.byType(TextButton),
          ),
        );
        expect(button.onPressed, isNull);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        final writes = requests
            .where((request) => request.method == 'PATCH')
            .toList();
        expect(writes, hasLength(1));
        expect(writes.single.url.queryParameters['student_id'], 'eq.$userId');
        expect(writes.single.url.queryParameters['status'], 'eq.Open');
        // Completing the request after leaving must not navigate or call setState.
        await tester.pumpWidget(const SizedBox.shrink());
        updateGate.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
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
      final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
      expect(view.state.hasLoaded, isTrue);
      expect(view.state.error, isNull);
      final readsBeforeRefresh = reads;
      await tester.runAsync(
        tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh,
      );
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
        final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
        mode = 'server';
        await tester.runAsync(view.onRetry);
        await tester.pump();
        expect(find.text('October 2026 Dues'), findsOneWidget);
        expect(
          find.textContaining('Service temporarily unavailable'),
          findsOneWidget,
        );
        expect(find.textContaining('Showing saved data.'), findsOneWidget);
        expect(find.textContaining('private backend detail'), findsNothing);
        mode = 'permission';
        await tester.runAsync(view.onRetry);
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
        await tester.runAsync(
          tester.widget<LoadStateView>(find.byType(LoadStateView)).onRetry,
        );
        await tester.pump();
        expect(tester.widget<TextButton>(finder).onPressed, isNotNull);
        expect(find.text('Refresh ticket'), findsNothing);
        expect(writes, 1);
        expect(find.textContaining('private transport detail'), findsNothing);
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
