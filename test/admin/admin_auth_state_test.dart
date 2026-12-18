import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart';
import 'package:hostel_admin/admin/admin_approvals_screen.dart';
import 'package:hostel_admin/admin/admin_ticket_detail_screen.dart';
import 'package:hostel_admin/admin/admin_tickets_screen.dart';
import 'package:hostel_admin/admin/manage_users_screen.dart';
import 'package:hostel_admin/admin/rent_ledger_screen.dart';
import 'package:hostel_admin/admin/room_matrix_screen.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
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

  const resident = {
    'id': 'resident-1',
    'name': 'Sam',
    'role': 'student',
    'room_no': 'F1',
    'bed_no': '1',
    'security_deposit': 10000,
    'deposit_paid': true,
  };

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

  Future<MockClient> initialize(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(respond);
    await tester.runAsync(
      () => Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        httpClient: transport,
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      ),
    );
    return transport;
  }

  Future<void> waitForText(WidgetTester tester, String label) async {
    final stopwatch = Stopwatch()..start();
    while (find.text(label).evaluate().isEmpty) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump();
    final states = <String>[
      for (final widget in tester.widgetList<LoadStateView>(
        find.byType(LoadStateView),
      ))
        'view: ${widget.state.phase.name}, loaded=${widget.state.hasLoaded}, error=${widget.state.error.runtimeType}',
      for (final widget in tester.widgetList<LoadStateBanner>(
        find.byType(LoadStateBanner),
      ))
        'banner: ${widget.state.phase.name}, loaded=${widget.state.hasLoaded}, error=${widget.state.error.runtimeType}',
    ];
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data ?? widget.textSpan?.toPlainText())
        .toList();
    expect(
      find.text(label),
      findsWidgets,
      reason:
          'Mock state snapshots: $states; rendered fake-fixture text: $texts',
    );
  }

  Future<void> pullToRefresh(WidgetTester tester) async {
    final scrollable = find.descendant(
      of: find.byType(RefreshIndicator).first,
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    final scrollableState = tester.state<ScrollableState>(scrollable.first);
    if (scrollableState.position.pixels > 0) {
      scrollableState.position.jumpTo(0);
      await tester.pump();
    }
    await tester.fling(scrollable.first, const Offset(0, 400), 1000);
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

  for (final page in <String, Widget>{
    'dashboard': const AdminDashboardScreen(),
    'residents': const ManageUsersScreen(),
    'approvals': const AdminApprovalsScreen(),
    'ledger': const RentLedgerScreen(),
    'rooms': const RoomMatrixScreen(),
    'tickets': const AdminTicketsScreen(),
    'ticket detail': const AdminTicketDetailScreen(ticketId: 'ticket-1'),
  }.entries) {
    testWidgets('${page.key} fits narrow and enlarged-text viewports', (
      tester,
    ) async {
      const fixtureResident = {
        ...resident,
        'phone': '+91 98765 43210',
        'guardian_phone': '+91 98765 43210',
        'guardian_name': 'Resident Guardian',
        'institution': 'Technical Institution',
        'is_approved': false,
        'created_at': '2026-10-20T05:00:00Z',
      };
      const fixtureTicket = {
        'id': 'ticket-1',
        'display_id': 'TKT-12345',
        'title': 'Room maintenance request',
        'description':
            'A fixture description of the reported maintenance issue.',
        'location': 'Room F1 near the main corridor',
        'status': 'In Progress',
        'priority': 'Urgent',
        'created_at': '2026-10-18T05:00:00Z',
        'categories': {'id': 'category-1', 'name': 'Electrical'},
        'profiles': fixtureResident,
      };
      final transport = await initialize(tester, (request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/1',
            },
            request: request,
          );
        }
        return response(request, switch (table) {
          'profiles' =>
            request.url.queryParameters['select'] == 'name'
                ? {'name': 'Sam'}
                : [fixtureResident],
          'tickets' =>
            request.url.queryParameters.containsKey('id')
                ? fixtureTicket
                : [fixtureTicket],
          'rent_ledger' => [
            {
              'id': 'invoice-1',
              'resident_id': 'resident-1',
              'amount_due': 8500,
              'amount_paid': 0,
              'status': 'pending',
            },
          ],
          'mess_opt_ins' => [
            {'resident_id': 'resident-1'},
          ],
          _ => <Object>[],
        });
      });
      final reportedErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        reportedErrors.add(details);
        previousErrorHandler?.call(details);
      };
      try {
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token',
              'token_type': 'bearer',
              'user': {'id': 'admin-1'},
            }),
          ),
        );
        for (final (width, scale) in const [
          (1280.0, 1.0),
          (360.0, 2.0),
          (1920.0, 2.0),
        ]) {
          reportedErrors.clear();
          await tester.binding.setSurfaceSize(Size(width, 1100));
          await tester.pumpWidget(
            MaterialApp(
              home: page.value,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: Size(width, 1100),
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
            ),
          );
          await waitForText(tester, switch (page.key) {
            'dashboard' => 'Occupancy',
            'rooms' => 'Room Matrix',
            'tickets' || 'ticket detail' => 'Room maintenance request',
            _ => 'Sam',
          });
          await tester.pump(const Duration(seconds: 1));
          expect(
            tester.takeException(),
            isNull,
            reason:
                '${page.key}: width=$width, text scale=$scale\n'
                '${reportedErrors.take(4).join('\n')}',
          );
        }
      } finally {
        await close(tester, transport);
        await tester.binding.setSurfaceSize(null);
        FlutterError.onError = previousErrorHandler;
      }
    });
  }

  testWidgets('dashboard failures never invent zero metrics', (tester) async {
    final transport = await initialize(
      tester,
      (request) async => response(request, {
        'code': 'PGRST002',
        'message': 'private failure',
      }, status: 503),
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: AdminDashboardScreen()));
      await waitForText(tester, 'Service temporarily unavailable');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Service temporarily unavailable'), findsNWidgets(4));
      expect(find.text('Collected'), findsNothing);
      expect(find.text('Occupancy'), findsNothing);
      expect(find.text('Diners'), findsNothing);
      expect(find.textContaining('private failure'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('resident initial failure retries into a real empty state', (
    tester,
  ) async {
    var reads = 0;
    var allowSuccess = false;
    final transport = await initialize(tester, (request) async {
      reads++;
      if (!allowSuccess) throw http.ClientException('test network failure');
      return response(request, <Object>[]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: ManageUsersScreen()));
      await waitForText(tester, 'Could not connect');
      expect(find.text('No residents found.'), findsNothing);
      final failedReads = reads;
      allowSuccess = true;
      await tester.tap(find.text('Retry'));
      await waitForText(tester, 'No residents found.');
      expect(find.text('Refresh'), findsOneWidget);
      expect(reads, failedReads + 1);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets(
    'resident refresh failure retains data and shows a dated retry banner',
    (tester) async {
      var failRefresh = false;
      final transport = await initialize(tester, (request) async {
        if (failRefresh) throw http.ClientException('test network failure');
        return response(request, [resident]);
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: ManageUsersScreen()));
        await waitForText(tester, 'Sam');
        failRefresh = true;
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.text('Sam'), findsOneWidget);
        expect(find.textContaining('Showing saved data.'), findsOneWidget);
        expect(find.textContaining('Last updated'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets('revoked resident access hides the previous snapshot', (
    tester,
  ) async {
    var denied = false;
    final transport = await initialize(
      tester,
      (request) async => denied
          ? response(request, {
              'code': '42501',
              'message': 'private backend detail',
            }, status: 403)
          : response(request, [resident]),
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: ManageUsersScreen()));
      await waitForText(tester, 'Sam');
      denied = true;
      await pullToRefresh(tester);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.text('Access denied'), findsOneWidget);
      expect(find.text('Sam'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('private backend'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  for (final entry in <String, Widget>{
    'rent ledger': const RentLedgerScreen(),
    'resident approvals': const AdminApprovalsScreen(),
  }.entries) {
    testWidgets('${entry.key} hides saved data when access is revoked', (
      tester,
    ) async {
      var denied = false;
      final transport = await initialize(tester, (request) async {
        if (denied) {
          return response(request, {
            'code': '42501',
            'message': 'private backend detail',
          }, status: 403);
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? [
                  {...resident, 'is_approved': false},
                ]
              : [
                  {
                    'id': 'invoice-1',
                    'resident_id': 'resident-1',
                    'amount_due': 8500,
                    'amount_paid': 0,
                    'status': 'pending',
                  },
                ],
        );
      });
      try {
        await tester.pumpWidget(MaterialApp(home: entry.value));
        await waitForText(tester, 'Sam');
        denied = true;
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(find.text('Access denied'), findsOneWidget);
        expect(find.text('Sam'), findsNothing);
        expect(find.text('MARK PAID'), findsNothing);
        expect(find.textContaining('private backend detail'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    });
  }

  testWidgets(
    'legacy approvals fallback never lists verified residents pending',
    (tester) async {
      final transport = await initialize(tester, (request) async {
        if (request.url.queryParameters['select']!.contains('is_approved')) {
          return response(request, {
            'code': '42703',
            'message': 'column profiles.is_approved does not exist',
          }, status: 400);
        }
        return response(request, [resident]);
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: AdminApprovalsScreen()),
        );
        await waitForText(tester, 'All Caught Up!');
        expect(find.text('Sam'), findsNothing);
        await tester.tap(find.text('Verified Residents'));
        await tester.pumpAndSettle();
        expect(find.text('Sam'), findsOneWidget);
        expect(find.text('Verified & Active'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets('failed room data cannot claim that every bed is vacant', (
    tester,
  ) async {
    final transport = await initialize(
      tester,
      (request) async => response(request, {
        'code': 'PGRST002',
        'message': 'private server failure',
      }, status: 503),
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: RoomMatrixScreen()));
      await waitForText(tester, 'Service temporarily unavailable');
      expect(find.text('Room Matrix'), findsNothing);
      expect(find.text('No residents yet.'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets(
    'login pending request is guarded and invalid credentials remain inline',
    (tester) async {
      final gate = Completer<void>();
      var attempts = 0;
      final transport = await initialize(tester, (request) async {
        attempts++;
        await gate.future;
        return response(request, {
          'msg': 'Invalid login credentials',
          'code': 'invalid_credentials',
          'error_code': 'invalid_credentials',
        }, status: 400);
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
        await tester.enterText(find.byType(TextField).at(0), 'sam@example.com');
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final button = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();
        final loadingButton = find.byType(ElevatedButton).first;
        expect(tester.widget<ElevatedButton>(loadingButton).onPressed, isNull);
        await tester.tap(loadingButton, warnIfMissed: false);
        await tester.pump(const Duration(seconds: 5));
        expect(
          find.textContaining('This is taking longer than expected.'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<ElevatedButton>(find.byType(ElevatedButton).first)
              .onPressed,
          isNull,
        );
        gate.complete();
        await waitForText(tester, 'Could not sign in');
        expect(attempts, 1);
        expect(find.text('Session expired'), findsNothing);
        expect(
          find.text('Check your email and password, then try again.'),
          findsOneWidget,
        );
        expect(find.text('Sign in again'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'rent payment rejects duplicate writes and reports an uncertain result',
    (tester) async {
      final gate = Completer<void>();
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.url.path.endsWith('/rpc/mark_rent_paid')) {
          writes++;
          await gate.future;
          throw http.ClientException('test transport failure');
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? [resident]
              : [
                  {
                    'id': 'invoice-1',
                    'resident_id': 'resident-1',
                    'amount_due': 8500,
                    'amount_paid': 0,
                    'status': 'pending',
                  },
                ],
        );
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: RentLedgerScreen()));
        await waitForText(tester, 'MARK PAID');
        final target = find
            .ancestor(
              of: find.text('MARK PAID'),
              matching: find.byType(InkWell),
            )
            .first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pump();
        expect(tester.widget<InkWell>(target).onTap, isNull);
        await tester.tap(target, warnIfMissed: false);
        await tester.pump();
        expect(tester.widget<InkWell>(target).onTap, isNull);
        expect(find.text('Saving rent changes…'), findsOneWidget);
        gate.complete();
        await waitForText(
          tester,
          'Could not confirm the result. Check your connection and refresh before trying again.',
        );
        expect(writes, 1);
        expect(find.text('Sam'), findsOneWidget);
        expect(find.text('MARK PAID'), findsOneWidget);
        expect(tester.widget<InkWell>(target).onTap, isNull);
        expect(find.text('Refresh ledger'), findsOneWidget);
        // A stale gesture cannot repeat the uncertain write. A successful read
        // confirms the current invoice before the payment control re-enables.
        await tester.tap(target, warnIfMissed: false);
        await tester.pump();
        expect(writes, 1);
        await pullToRefresh(tester);
        final refreshStopwatch = Stopwatch()..start();
        while (find.text('Refresh ledger').evaluate().isNotEmpty &&
            refreshStopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump();
        expect(tester.widget<InkWell>(target).onTap, isNotNull);
        expect(writes, 1);
        expect(tester.takeException(), isNull);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'a read started before an ambiguous payment cannot unlock finance writes',
    (tester) async {
      final oldReadGate = Completer<void>();
      final oldReadsArrived = Completer<void>();
      var holdReads = false;
      var pendingReads = 0;
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.url.path.endsWith('/rpc/mark_rent_paid')) {
          writes++;
          throw http.ClientException('test transport failure');
        }
        if (holdReads) {
          pendingReads++;
          if (pendingReads == 2 && !oldReadsArrived.isCompleted) {
            oldReadsArrived.complete();
          }
          await oldReadGate.future;
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? [resident]
              : [
                  {
                    'id': 'invoice-1',
                    'resident_id': 'resident-1',
                    'amount_due': 8500,
                    'amount_paid': 0,
                    'status': 'pending',
                  },
                ],
        );
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: RentLedgerScreen()));
        await waitForText(tester, 'MARK PAID');
        final target = find
            .ancestor(
              of: find.text('MARK PAID'),
              matching: find.byType(InkWell),
            )
            .first;
        holdReads = true;
        await pullToRefresh(tester);
        await tester.runAsync(
          () => oldReadsArrived.future.timeout(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(pendingReads, 2);
        await tester.tap(target);
        await waitForText(
          tester,
          'Could not confirm the result. Check your connection and refresh before trying again.',
        );
        holdReads = false;
        oldReadGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(tester.widget<InkWell>(target).onTap, isNull);
        await tester.tap(target, warnIfMissed: false);
        await tester.pump();
        expect(writes, 1);
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(tester.widget<InkWell>(target).onTap, isNotNull);
        expect(writes, 1);
        expect(tester.takeException(), isNull);
      } finally {
        if (!oldReadGate.isCompleted) oldReadGate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'a previous month refresh cannot expose invoices in the new month',
    (tester) async {
      final oldReadGate = Completer<void>();
      final newReadGate = Completer<void>();
      final oldReadsArrived = Completer<void>();
      final newReadsArrived = Completer<void>();
      var phase = 0;
      var oldReads = 0;
      var newReads = 0;
      final transport = await initialize(tester, (request) async {
        final requestPhase = phase;
        if (requestPhase == 1) {
          oldReads++;
          if (oldReads == 2 && !oldReadsArrived.isCompleted) {
            oldReadsArrived.complete();
          }
          await oldReadGate.future;
        } else if (requestPhase == 2) {
          newReads++;
          if (newReads == 2 && !newReadsArrived.isCompleted) {
            newReadsArrived.complete();
          }
          await newReadGate.future;
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? [resident]
              : [
                  {
                    'id': 'invoice-1',
                    'resident_id': 'resident-1',
                    'amount_due': requestPhase == 2 ? 9000 : 8500,
                    'amount_paid': 0,
                    'status': 'pending',
                  },
                ],
        );
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: RentLedgerScreen()));
        await waitForText(tester, 'MARK PAID');
        final nextMonthFinder = find
            .ancestor(
              of: find.byIcon(Icons.chevron_right_rounded),
              matching: find.byType(InkWell),
            )
            .first;
        phase = 1;
        await pullToRefresh(tester);
        await tester.runAsync(
          () => oldReadsArrived.future.timeout(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(oldReads, 2);
        phase = 2;
        await tester.ensureVisible(nextMonthFinder);
        await tester.pump();
        await tester.tap(nextMonthFinder);
        await tester.pump();
        oldReadGate.complete();
        await tester.runAsync(
          () => newReadsArrived.future.timeout(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(newReads, 2);
        expect(find.text('Sam'), findsNothing);
        expect(find.text('MARK PAID'), findsNothing);
        expect(find.text('Loading financial ledger...'), findsOneWidget);
        newReadGate.complete();
        await waitForText(tester, 'MARK PAID');
        await tester.pumpAndSettle();
        expect(find.text('Sam'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!oldReadGate.isCompleted) oldReadGate.complete();
        if (!newReadGate.isCompleted) newReadGate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets('nonfinite deposits are rejected without throwing or writing', (
    tester,
  ) async {
    var writes = 0;
    final transport = await initialize(tester, (request) async {
      if (request.method == 'POST') writes++;
      return response(
        request,
        request.url.path.endsWith('/profiles')
            ? [resident]
            : [
                {
                  'id': 'invoice-1',
                  'resident_id': 'resident-1',
                  'amount_due': 8500,
                  'amount_paid': 0,
                  'status': 'pending',
                },
              ],
      );
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: RentLedgerScreen()));
      await waitForText(tester, 'MARK PAID');
      final edit = find
          .ancestor(of: find.byIcon(Icons.edit), matching: find.byType(InkWell))
          .first;
      for (final amount in ['NaN', 'Infinity', '-Infinity']) {
        await tester.tap(edit);
        await tester.pumpAndSettle();
        await tester.enterText(
          find
              .descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(TextField),
              )
              .at(1),
          amount,
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(
          find.text('Enter valid non-negative rent and deposit amounts.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
      expect(writes, 0);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets(
    'edited finance dialog keeps controllers through cancel and resets on reopen',
    (tester) async {
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.method == 'POST') writes++;
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? [resident]
              : [
                  {
                    'id': 'invoice-1',
                    'resident_id': 'resident-1',
                    'amount_due': 8500,
                    'amount_paid': 0,
                    'status': 'pending',
                  },
                ],
        );
      });
      try {
        await tester.pumpWidget(const MaterialApp(home: RentLedgerScreen()));
        await waitForText(tester, 'MARK PAID');
        final edit = find
            .ancestor(
              of: find.byIcon(Icons.edit),
              matching: find.byType(InkWell),
            )
            .first;
        await tester.ensureVisible(edit);
        await tester.pumpAndSettle();
        await tester.tap(edit);
        await tester.pump();
        await tester.tap(edit, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.text('Edit Finances for Sam'), findsOneWidget);
        final dialogFields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(dialogFields.at(0), '9000');
        await tester.enterText(dialogFields.at(1), '12000');
        await tester.tap(find.text('Cancel'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.widget<InkWell>(edit).onTap, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(edit);
        await tester.pumpAndSettle();
        expect(find.text('Edit Finances for Sam'), findsOneWidget);
        expect(
          tester.widget<TextField>(dialogFields.at(0)).controller!.text,
          '8500',
        );
        expect(
          tester.widget<TextField>(dialogFields.at(1)).controller!.text,
          '10000',
        );
        await tester.enterText(dialogFields.at(0), '9100');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(writes, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );
}
