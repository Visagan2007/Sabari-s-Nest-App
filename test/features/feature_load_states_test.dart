import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/features/mess/mess_menu_card.dart';
import 'package:hostel_admin/features/mess/mess_management_screen.dart';
import 'package:hostel_admin/features/outpass/student_outpass_screen.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:hostel_admin/student/student_tickets_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'feature-resident';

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

  Future<void> waitUntil(WidgetTester tester, bool Function() condition) async {
    final stopwatch = Stopwatch()..start();
    while (!condition()) {
      if (stopwatch.elapsed > const Duration(seconds: 8)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      // SupabaseClient.from() currently keeps its builder's retry defaults,
      // even when PostgrestClientOptions disables retries on rest/rpc.
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump();
    expect(
      condition(),
      isTrue,
      reason:
          'Expected feature state did not appear. '
          '${tester.widgetList<LoadStateView>(find.byType(LoadStateView)).map((view) => 'phase=${view.state.phase.name}, loaded=${view.state.hasLoaded}, error=${view.state.error?.runtimeType}').join('; ')}',
    );
  }

  Future<void> pullToRefresh(WidgetTester tester) async {
    final target = find.descendant(
      of: find.byType(RefreshIndicator),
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

  Map<String, dynamic> ticket() => {
    'id': 'ticket-1',
    'student_id': userId,
    'categories': {'id': 'electrical', 'name': 'Electrical'},
    'title': 'Broken fan',
    'description': 'Fan needs repair',
    'priority': 'medium',
    'status': 'open',
    'created_at': '2026-10-11T10:00:00Z',
  };

  testWidgets(
    'legacy lowercase open tickets cancel with their original status',
    (tester) async {
      var closed = false;
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.method == 'PATCH') {
          writes++;
          expect(request.url.queryParameters['id'], 'eq.ticket-1');
          expect(request.url.queryParameters['student_id'], 'eq.$userId');
          expect(request.url.queryParameters['status'], 'eq.open');
          closed = true;
          return response(request, {'id': 'ticket-1'});
        }
        if (request.method == 'POST') return response(request, <Object>[]);
        if (request.url.path.endsWith('/profiles')) {
          return response(request, {'room_no': '101', 'name': 'Resident'});
        }
        if (request.url.path.endsWith('/categories')) {
          return response(request, <Object>[]);
        }
        return response(request, closed ? <Object>[] : [ticket()]);
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketsScreen()),
        );
        await waitUntil(
          tester,
          () => find.text('Broken fan').evaluate().isNotEmpty,
        );
        await tester.ensureVisible(find.text('Cancel'));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await waitUntil(
          tester,
          () => find.text('Ticket cancelled.').evaluate().isNotEmpty,
        );
        expect(writes, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets('failed cached meal attendance waits before another refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var failReads = false;
    var failedReads = 0;
    final extraReadGate = Completer<void>();
    final transport = await initialize(tester, (request) async {
      if (request.url.path.endsWith('/profiles')) {
        if (failReads) {
          failedReads++;
          if (failedReads > 1) await extraReadGate.future;
          return response(request, {
            'code': '22000',
            'message': 'private backend detail',
          }, status: 400);
        }
        return response(request, [
          {'id': userId, 'name': '', 'role': 'student', 'avatar_url': null},
        ]);
      }
      return response(request, [
        {'resident_id': userId, 'meal_type': 'dinner'},
      ]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: MessManagementScreen()));
      await waitUntil(
        tester,
        () => find.text('Unknown Resident').evaluate().isNotEmpty,
      );
      failReads = true;
      final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
      await pullToRefresh(tester);
      await waitUntil(
        tester,
        () => failedReads == 1 && view.state.error != null,
      );
      expect(failedReads, 1);
      expect(view.state.hasLoaded, isTrue);
      expect(view.state.error, isNotNull);
      expect(find.text('Unknown Resident'), findsOneWidget);
      expect(find.textContaining('Showing saved data.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      extraReadGate.complete();
      await close(tester, transport);
    }
  });

  testWidgets(
    'complaints retry initial failure and preserve a failed refresh',
    (tester) async {
      var failReads = true;
      var empty = false;
      final transport = await initialize(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return response(request, {'room_no': '101', 'name': 'Resident'});
        }
        if (request.url.path.endsWith('/categories')) {
          return response(request, <Object>[]);
        }
        if (failReads) {
          return response(request, {
            'code': '503',
            'message': 'internal details',
          }, status: 503);
        }
        return response(request, empty ? <Object>[] : [ticket()]);
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketsScreen()),
        );
        await waitUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
        expect(find.text('All clear! No active complaints'), findsNothing);
        expect(find.text('internal details'), findsNothing);

        failReads = false;
        await tester.tap(find.text('Retry'));
        await waitUntil(
          tester,
          () => find.text('Broken fan').evaluate().isNotEmpty,
        );

        failReads = true;
        await pullToRefresh(tester);
        await waitUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
        expect(find.text('Broken fan'), findsOneWidget);
        expect(find.textContaining('Showing saved data.'), findsOneWidget);
        expect(find.text('All clear! No active complaints'), findsNothing);

        failReads = false;
        empty = true;
        await tester.tap(find.text('Retry'));
        await waitUntil(
          tester,
          () => find
              .text('All clear! No active complaints')
              .evaluate()
              .isNotEmpty,
        );
        expect(find.text('Broken fan'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets(
    'complaint writes show progress and require a read after ambiguity',
    (tester) async {
      final writeGate = Completer<void>();
      var writes = 0;
      final transport = await initialize(tester, (request) async {
        if (request.method == 'POST') {
          writes++;
          await writeGate.future;
          throw http.ClientException('internal transport details');
        }
        return response(
          request,
          request.url.path.endsWith('/profiles')
              ? {'room_no': '101', 'name': 'Resident'}
              : <Object>[],
        );
      });
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentTicketsScreen()),
        );
        await waitUntil(
          tester,
          () => find
              .text('All clear! No active complaints')
              .evaluate()
              .isNotEmpty,
        );
        await tester.tap(find.text('Raise Ticket'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Fan repair');
        await tester.enterText(find.byType(TextField).last, 'Fan needs repair');
        await tester.ensureVisible(find.text('Submit Complaint Ticket'));
        await tester.tap(find.text('Submit Complaint Ticket'));
        await waitUntil(tester, () => writes == 1);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        final submitButton = find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(BouncingButton),
        );
        expect(tester.widget<BouncingButton>(submitButton).onTap, isNull);
        await tester.tap(submitButton);
        await tester.pump();
        expect(writes, 1);

        writeGate.complete();
        await waitUntil(
          tester,
          () => find
              .textContaining('Could not confirm the result.')
              .evaluate()
              .isNotEmpty,
        );
        expect(find.textContaining('internal transport details'), findsNothing);
        final retrySubmitButton = find.ancestor(
          of: find.text('Submit Complaint Ticket'),
          matching: find.byType(BouncingButton),
        );
        expect(tester.widget<BouncingButton>(retrySubmitButton).onTap, isNull);
        await tester.tap(retrySubmitButton);
        await tester.pump();
        expect(writes, 1);
        expect(find.text('Refresh tickets'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!writeGate.isCompleted) writeGate.complete();
        await close(tester, transport);
      }
    },
  );

  testWidgets('meal refresh keeps selections and blocks writes while stale', (
    tester,
  ) async {
    var failReads = false;
    final transport = await initialize(tester, (request) async {
      return failReads
          ? response(request, {
              'code': '503',
              'message': 'internal details',
            }, status: 503)
          : response(request, [
              {'meal_type': 'dinner'},
            ]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: MessMealPlanScreen()));
      await waitUntil(tester, () => find.byType(Switch).evaluate().length == 3);
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
      failReads = true;
      await pullToRefresh(tester);
      await waitUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.onChanged, isNull);
      }
      expect(find.text('No meals selected for this date.'), findsNothing);
      expect(find.textContaining('Showing saved data.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('meal changes prevent duplicates and report uncertain writes', (
    tester,
  ) async {
    final writeGate = Completer<void>();
    var writes = 0;
    final transport = await initialize(tester, (request) async {
      if (request.method == 'POST') {
        writes++;
        await writeGate.future;
        throw http.ClientException('internal transport details');
      }
      return response(request, <Object>[]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: MessMealPlanScreen()));
      await waitUntil(tester, () => find.byType(Switch).evaluate().length == 3);
      await tester.ensureVisible(find.text('Tomorrow'));
      await tester.tap(find.text('Tomorrow'));
      await waitUntil(
        tester,
        () =>
            find.byType(Switch).evaluate().length == 3 &&
            tester.widget<Switch>(find.byType(Switch).first).onChanged != null,
      );
      await tester.ensureVisible(find.byType(Switch).first);
      await tester.tap(find.byType(Switch).first);
      await waitUntil(tester, () => writes == 1);
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.onChanged, isNull);
      }
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      expect(writes, 1);
      writeGate.complete();
      await waitUntil(
        tester,
        () => find
            .textContaining('Could not confirm the result.')
            .evaluate()
            .isNotEmpty,
      );
      expect(writes, 1);
      expect(find.textContaining('internal transport details'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      if (!writeGate.isCompleted) writeGate.complete();
      await close(tester, transport);
    }
  });

  testWidgets(
    'missing meal session asks for sign-in instead of empty attendance',
    (tester) async {
      final transport = await initialize(
        tester,
        (request) async => response(request, <Object>[]),
        signedIn: false,
      );
      try {
        await tester.pumpWidget(const MaterialApp(home: MessMealPlanScreen()));
        await waitUntil(
          tester,
          () => find.text('Session expired').evaluate().isNotEmpty,
        );
        expect(find.byType(Switch), findsNothing);
        expect(find.text('No meals selected for this date.'), findsNothing);
        expect(find.text('Retry'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await close(tester, transport);
      }
    },
  );

  testWidgets('failed first outpass load never presents a false empty pass', (
    tester,
  ) async {
    final transport = await initialize(
      tester,
      (request) async => response(request, {
        'code': '503',
        'message': 'internal details',
      }, status: 503),
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: StudentOutpassScreen()));
      await waitUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
      expect(find.text('No Active Gate Pass'), findsNothing);
      expect(find.text('internal details'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('known empty complaints remain visible after a failed refresh', (
    tester,
  ) async {
    var failReads = false;
    final transport = await initialize(tester, (request) async {
      if (request.url.path.endsWith('/profiles')) {
        return response(request, {'room_no': '101', 'name': 'Resident'});
      }
      if (request.url.path.endsWith('/categories')) {
        return response(request, <Object>[]);
      }
      if (failReads) throw http.ClientException('internal transport details');
      return response(request, <Object>[]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: StudentTicketsScreen()));
      await waitUntil(
        tester,
        () =>
            find.text('All clear! No active complaints').evaluate().isNotEmpty,
      );
      failReads = true;
      await pullToRefresh(tester);
      await waitUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
      expect(find.text('All clear! No active complaints'), findsOneWidget);
      expect(find.textContaining('Showing saved data.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await close(tester, transport);
    }
  });

  testWidgets('slow initial meal read stays loading and cleans up after exit', (
    tester,
  ) async {
    final readGate = Completer<void>();
    final transport = await initialize(tester, (request) async {
      await readGate.future;
      return response(request, <Object>[]);
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: MessMealPlanScreen()));
      await tester.pump(const Duration(seconds: 5));
      expect(
        find.textContaining('This is taking longer than expected.'),
        findsOneWidget,
      );
      expect(find.byType(Switch), findsNothing);
      expect(find.text('No meals selected for this date.'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      readGate.complete();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(tester.takeException(), isNull);
    } finally {
      if (!readGate.isCompleted) readGate.complete();
      await close(tester, transport);
    }
  });
}
