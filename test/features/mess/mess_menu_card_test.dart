import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/mess/mess_menu_card.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _jsonResponse(
  http.Request request,
  Object body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

Future<SupabaseClient> _createClient(
  MockClient transport, {
  String userId = 'resident-1',
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'sb_publishable_test',
    httpClient: transport,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  await client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'test-session-token',
      'token_type': 'bearer',
      'user': {'id': userId},
    }),
  );
  return client;
}

Future<void> _waitUntil(WidgetTester tester, bool Function() condition) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > const Duration(seconds: 5)) break;
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump();
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(TimeService.resetForTesting);

  testWidgets(
    '0-row RLS delete throws PostgrestException, reverts toggle, and avoids success snackbar',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is still unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      http.Request? deleteRequest;
      final transport = MockClient((request) async {
        if (request.method == 'DELETE') {
          deleteRequest = request;
          // PostgREST .select('id').single() returns 406 / PGRST116 on 0 rows.
          return _jsonResponse(request, {
            'code': 'PGRST116',
            'details': 'The result contains 0 rows',
            'hint': null,
            'message': 'JSON object requested, multiple (or no) rows returned',
          }, status: 406);
        }
        return _jsonResponse(request, [
          {'meal_type': 'dinner'},
        ]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _createClient(transport),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessMealPlanScreen(client: client)),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );
        final dinnerFinder = find.byType(Switch).last;
        expect(tester.widget<Switch>(dinnerFinder).value, isTrue);

        await tester.ensureVisible(dinnerFinder);
        await tester.tap(dinnerFinder);
        await _waitUntil(tester, () => deleteRequest != null);
        await _waitUntil(
          tester,
          () =>
              find.textContaining('Information changed.').evaluate().isNotEmpty,
        );

        expect(deleteRequest!.url.queryParameters['select'], 'id');
        expect(
          deleteRequest!.headers['Accept'] ?? deleteRequest!.headers['accept'],
          contains('application/vnd.pgrst.object+json'),
        );
        expect(find.text('Meal plan updated.'), findsNothing);
        expect(tester.widget<Switch>(dinnerFinder).value, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'mid-fetch auth switch throws AppSessionExpiredException instead of staying stuck loading',
    (tester) async {
      final readGate = Completer<void>();
      final transport = MockClient((request) async {
        await readGate.future;
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _createClient(transport),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessMealPlanScreen(client: client)),
        );
        await tester.pump();
        await tester.runAsync(
          () => client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token',
              'token_type': 'bearer',
              'user': {'id': 'resident-2'},
            }),
          ),
        );
        readGate.complete();
        await _waitUntil(
          tester,
          () => find.text('Session expired').evaluate().isNotEmpty,
        );
        final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
        expect(view.state.isLoading, isFalse);
        expect(find.byType(Switch), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!readGate.isCompleted) readGate.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    '4 PM cutoff timer locks dinner and midnight rollover timer advances date and refetches',
    (tester) async {
      // 15:59:50 IST on Oct 12 (10:29:50 UTC)
      var fakeUtc = DateTime.utc(2026, 10, 12, 10, 29, 50);
      TimeService.configureForTesting(clock: () => fakeUtc);

      final queriedDates = <String>[];
      final transport = MockClient((request) async {
        final date = request.url.queryParameters['opt_in_date'] ?? '';
        queriedDates.add(date);
        if (date == 'eq.2026-10-13') {
          return _jsonResponse(request, [
            {'meal_type': 'breakfast'},
          ]);
        }
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _createClient(transport),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessMealPlanScreen(client: client)),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );
        expect(find.text('Monday, Oct 12'), findsOneWidget);
        expect(
          tester.widget<Switch>(find.byType(Switch).last).onChanged,
          isNotNull,
        );
        expect(find.text('Chapati, Paneer Curry'), findsOneWidget);

        // Cross 4:00 PM IST -> cutoff timer locks dinner automatically.
        fakeUtc = DateTime.utc(2026, 10, 12, 10, 30, 1);
        await tester.pump(const Duration(seconds: 10));
        expect(
          tester.widget<Switch>(find.byType(Switch).last).onChanged,
          isNull,
        );
        expect(find.text('Chapati, Paneer Curry'), findsNothing);
        expect(find.text('Changes locked'), findsNWidgets(3));

        // Advance to 23:59:50 IST and trigger midnight timer into Oct 13.
        fakeUtc = DateTime.utc(2026, 10, 12, 18, 29, 50);
        await tester.pump(const Duration(hours: 7, minutes: 59, seconds: 49));
        fakeUtc = DateTime.utc(2026, 10, 12, 18, 30, 1);
        await tester.pump(const Duration(seconds: 11));
        await _waitUntil(
          tester,
          () =>
              find.text('Tuesday, Oct 13').evaluate().isNotEmpty &&
              queriedDates.contains('eq.2026-10-13') &&
              tester.widget<Switch>(find.byType(Switch).first).value,
        );
        expect(
          tester.widget<Switch>(find.byType(Switch).last).onChanged,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'app resume refreshes across midnight and tapping newly locked meal calls setState',
    (tester) async {
      // 15:59:00 IST on Oct 12 (10:29:00 UTC)
      var fakeUtc = DateTime.utc(2026, 10, 12, 10, 29, 0);
      TimeService.configureForTesting(clock: () => fakeUtc);

      final queriedDates = <String>[];
      final transport = MockClient((request) async {
        queriedDates.add(request.url.queryParameters['opt_in_date'] ?? '');
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _createClient(transport),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessMealPlanScreen(client: client)),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        // Move wall clock past 4 PM without firing the timer yet, then tap dinner.
        fakeUtc = DateTime.utc(2026, 10, 12, 10, 31, 0);
        final dinnerSwitch = find.byType(Switch).last;
        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await tester.pump();
        expect(
          find.text('Cutoff time has passed for this meal.'),
          findsOneWidget,
        );
        // setState immediately locks the row in UI.
        expect(tester.widget<Switch>(dinnerSwitch).onChanged, isNull);
        expect(find.text('Changes locked'), findsNWidgets(3));

        // Simulate app suspension past midnight and resume -> rolls over & refetches.
        addTearDown(() {
          if (WidgetsBinding.instance.lifecycleState !=
              AppLifecycleState.resumed) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
        });
        fakeUtc = DateTime.utc(2026, 10, 12, 19, 0, 0); // 00:30 IST Oct 13
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _waitUntil(
          tester,
          () =>
              find.text('Tuesday, Oct 13').evaluate().isNotEmpty &&
              queriedDates.contains('eq.2026-10-13'),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets('pull-to-refresh is guarded while _isUpdatingMeal is true', (
    tester,
  ) async {
    // 09:00 IST on Oct 12: dinner unlocked.
    TimeService.configureForTesting(
      clock: () => DateTime.utc(2026, 10, 12, 3, 30),
    );
    final writeGate = Completer<void>();
    var getCount = 0;
    var postCount = 0;
    final transport = MockClient((request) async {
      if (request.method == 'POST') {
        postCount++;
        await writeGate.future;
        return _jsonResponse(request, <Object>[]);
      }
      getCount++;
      return _jsonResponse(
        request,
        postCount > 0 && writeGate.isCompleted
            ? [
                {'meal_type': 'dinner'},
              ]
            : <Object>[],
      );
    });
    late SupabaseClient client;
    await tester.runAsync(() async => client = await _createClient(transport));

    try {
      await tester.pumpWidget(
        MaterialApp(home: MessMealPlanScreen(client: client)),
      );
      await _waitUntil(
        tester,
        () => find.byType(Switch).evaluate().length == 3,
      );
      expect(getCount, 1);

      final dinnerSwitch = find.byType(Switch).last;
      await tester.ensureVisible(dinnerSwitch);
      await tester.pumpAndSettle();
      await tester.tap(dinnerSwitch);
      await _waitUntil(tester, () => postCount == 1);
      expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);

      // Scroll back to top, then pull RefreshIndicator while write is in flight.
      final scrollable = find.byType(SingleChildScrollView);
      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pump();
      await tester.fling(scrollable, const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(getCount, 1);
      expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);

      // Completing the write triggers post-write reconciliation fetch.
      writeGate.complete();
      await _waitUntil(tester, () => getCount == 2);
      expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      if (!writeGate.isCompleted) writeGate.complete();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await client.dispose();
        transport.close();
      });
    }
  });

  testWidgets(
    'segmented tabs grow cleanly at 2.0x scale without clipping and expose selected semantics',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transport = MockClient(
        (request) async => _jsonResponse(request, <Object>[]),
      );
      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _createClient(transport),
      );
      final semanticsHandle = tester.ensureSemantics();

      try {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          tester.view.physicalSize = const Size(320, 1000);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: MessMealPlanScreen(client: client),
            ),
          );
          await _waitUntil(
            tester,
            () => find.text('Tomorrow').evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();

          final todaySize = tester.getSize(find.text('Today'));
          final tomorrowSize = tester.getSize(find.text('Tomorrow'));
          expect(todaySize.height, greaterThan(0));
          expect(tomorrowSize.height, greaterThan(0));

          final todaySemantics = tester
              .getSemantics(find.text('Today'))
              .getSemanticsData();
          final tomorrowSemantics = tester
              .getSemantics(find.text('Tomorrow'))
              .getSemanticsData();
          expect(todaySemantics.flagsCollection.isButton, isTrue);
          expect(todaySemantics.flagsCollection.isSelected, Tristate.isTrue);
          expect(
            todaySemantics.flagsCollection.isInMutuallyExclusiveGroup,
            isTrue,
          );
          expect(tomorrowSemantics.flagsCollection.isButton, isTrue);
          expect(
            tomorrowSemantics.flagsCollection.isSelected,
            Tristate.isFalse,
          );
          expect(
            tomorrowSemantics.flagsCollection.isInMutuallyExclusiveGroup,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        }

        // Switching to Tomorrow flips selected semantics.
        await tester.tap(find.text('Tomorrow'));
        await _waitUntil(
          tester,
          () => find.text('Tuesday, Oct 13').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        final todayAfter = tester
            .getSemantics(find.text('Today'))
            .getSemanticsData();
        final tomorrowAfter = tester
            .getSemantics(find.text('Tomorrow'))
            .getSemanticsData();
        expect(todayAfter.flagsCollection.isSelected, Tristate.isFalse);
        expect(tomorrowAfter.flagsCollection.isSelected, Tristate.isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        semanticsHandle.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );
}
