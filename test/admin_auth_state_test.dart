import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart';
import 'package:hostel_admin/admin/manage_users_screen.dart';
import 'package:hostel_admin/admin/rent_ledger_screen.dart';
import 'package:hostel_admin/admin/room_matrix_screen.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/shared/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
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
    for (var attempt = 0; attempt < 50; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      if (find.text(label).evaluate().isNotEmpty) return;
    }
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
      findsOneWidget,
      reason:
          'Mock state snapshots: $states; rendered fake-fixture text: $texts',
    );
  }

  Future<void> close(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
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
        final refresh = tester.widget<RefreshIndicator>(
          find.byType(RefreshIndicator),
        );
        await tester.runAsync(refresh.onRefresh);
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
      await tester.runAsync(
        tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh,
      );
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
        final submit = tester.widget<ElevatedButton>(button).onPressed!;
        submit();
        submit();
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
        final pay = tester.widget<InkWell>(target).onTap!;
        pay();
        pay();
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
        pay();
        expect(writes, 1);
        await tester.runAsync(
          tester
              .widget<RefreshIndicator>(find.byType(RefreshIndicator))
              .onRefresh,
        );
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
        final pay = tester.widget<InkWell>(target).onTap!;
        final refresh = tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh;
        holdReads = true;
        var oldRefreshDone = false;
        unawaited(refresh().then((_) => oldRefreshDone = true));
        for (var attempt = 0; attempt < 50 && pendingReads < 2; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(pendingReads, 2);
        pay();
        await waitForText(
          tester,
          'Could not confirm the result. Check your connection and refresh before trying again.',
        );
        holdReads = false;
        oldReadGate.complete();
        // The refresh began in the fake test zone. Pump its completion there;
        // awaiting that future inside runAsync would stop the fake clock.
        for (var attempt = 0; attempt < 50 && !oldRefreshDone; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(oldRefreshDone, isTrue);
        expect(tester.widget<InkWell>(target).onTap, isNull);
        pay();
        expect(writes, 1);
        await tester.runAsync(refresh);
        await tester.pump();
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
        final open = tester.widget<InkWell>(edit).onTap!;
        open();
        open();
        await tester.pumpAndSettle();
        expect(find.text('Edit Finances for Sam'), findsOneWidget);
        await tester.enterText(find.byType(TextField).at(0), '9000');
        await tester.enterText(find.byType(TextField).at(1), '12000');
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
          tester
              .widget<TextField>(find.byType(TextField).at(0))
              .controller!
              .text,
          '8500',
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(1))
              .controller!
              .text,
          '10000',
        );
        await tester.enterText(find.byType(TextField).at(0), '9100');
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
