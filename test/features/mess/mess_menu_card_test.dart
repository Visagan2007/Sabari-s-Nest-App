import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/services/hostel_outbox_processor.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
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
  String? sessionId,
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'sb_publishable_test',
    httpClient: transport,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value)));
  final token = sessionId == null
      ? 'test-session-token'
      : '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 4102444800})}.AA';
  await client.auth.setInitialSession(
    jsonEncode({
      'access_token': token,
      'token_type': 'bearer',
      'user': {'id': userId},
    }),
  );
  return client;
}

class _MessInMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.remove(key);
}

class _MessInMemoryOutboxBridge implements HostelRustApi {
  final Map<String, Map<String, Map<String, dynamic>>> outbox = {};
  final List<String> ackedOps = [];

  @override
  bool get isNativeAvailable => true;

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<String> ping() async => 'hostel_core:test:0.1.0';

  @override
  Future<dynamic> noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox.putIfAbsent(
      opId,
      () => {
        'op_id': opId,
        'op_type': opType,
        'payload_json': payloadJson,
        'created_at_ms': createdAtMs,
        'attempts': 0,
      },
    );
  }

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox[opId] = {
      'op_id': opId,
      'op_type': opType,
      'payload_json': payloadJson,
      'created_at_ms': createdAtMs,
      'attempts': 0,
    };
  }

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async {
    final scopeBox = outbox[scope] ?? const {};
    final items = scopeBox.values.toList()
      ..sort(
        (a, b) =>
            (a['created_at_ms'] as int).compareTo(b['created_at_ms'] as int),
      );
    return jsonEncode(items.take(limit).toList());
  }

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {
    ackedOps.add('$scope:$opId');
    outbox[scope]?.remove(opId);
  }

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    outbox.remove(scope);
  }
}

class _RecordingOfflineSyncService extends OfflineSyncService {
  _RecordingOfflineSyncService({this.enqueueResult = true});

  final bool enqueueResult;
  final List<
    ({String scope, String opId, String opType, Object? payload, bool replace})
  >
  enqueued = [];

  @override
  bool isSupportedForScope(String scope) => scope.trim().isNotEmpty;

  @override
  Future<bool> enqueueMutation({
    required String scope,
    required String opId,
    required String opType,
    required Object? payload,
    bool replace = false,
  }) async {
    enqueued.add((
      scope: scope,
      opId: opId,
      opType: opType,
      payload: payload,
      replace: replace,
    ));
    return enqueueResult;
  }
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

  testWidgets(
    'queues mess_opt_in_set with deterministic opId on transport failure before cutoff and keeps optimistic UI',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      var failWrites = true;
      final transport = MockClient((request) async {
        if (request.method == 'POST' && failWrites) {
          throw http.ClientException('connection reset');
        }
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async =>
            client = await _createClient(transport, sessionId: 'sess-mess-1'),
      );
      final offlineSync = _RecordingOfflineSyncService();
      final expectedScope = StudentReadCache.scopeFor(
        client.auth.currentSession,
      )!;

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: MessMealPlanScreen(
              client: client,
              offlineSyncService: offlineSync,
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        final dinnerSwitch = find.byType(Switch).last;
        expect(tester.widget<Switch>(dinnerSwitch).value, isFalse);

        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await _waitUntil(tester, () => offlineSync.enqueued.length == 1);
        await _waitUntil(
          tester,
          () => find
              .text('Saved offline — will sync when online')
              .evaluate()
              .isNotEmpty,
        );

        expect(offlineSync.enqueued.single.scope, expectedScope);
        expect(offlineSync.enqueued.single.opId, 'mess:2026-10-12:dinner');
        expect(offlineSync.enqueued.single.opType, 'mess_opt_in_set');
        expect(offlineSync.enqueued.single.replace, isTrue);
        expect(offlineSync.enqueued.single.payload, {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': true,
        });
        expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);
        expect(find.byType(Switch), findsNWidgets(3));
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
    'queues mess_opt_in_set immediately when known offline via AppConnectivityScope',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      var postCalls = 0;
      var deleteCalls = 0;
      final transport = MockClient((request) async {
        if (request.method == 'POST') postCalls++;
        if (request.method == 'DELETE') deleteCalls++;
        return _jsonResponse(request, [
          {'meal_type': 'dinner'},
        ]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async =>
            client = await _createClient(transport, sessionId: 'sess-mess-2'),
      );
      final offlineSync = _RecordingOfflineSyncService();
      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: controller.stream,
      );
      connectivity.start();

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AppConnectivityScope(
              connectivity: connectivity,
              child: MessMealPlanScreen(
                client: client,
                offlineSyncService: offlineSync,
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        // Transition offline after initial load.
        controller.add([ConnectivityResult.none]);
        await tester.pump();

        final dinnerSwitch = find.byType(Switch).last;
        expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);

        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await _waitUntil(tester, () => offlineSync.enqueued.length == 1);

        expect(postCalls, 0);
        expect(deleteCalls, 0);
        expect(offlineSync.enqueued.single.opId, 'mess:2026-10-12:dinner');
        expect(offlineSync.enqueued.single.opType, 'mess_opt_in_set');
        expect(offlineSync.enqueued.single.replace, isTrue);
        expect(offlineSync.enqueued.single.payload, {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': false,
        });
        expect(tester.widget<Switch>(dinnerSwitch).value, isFalse);
        expect(
          find.text('Saved offline — will sync when online'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        connectivity.dispose();
        await controller.close();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'reverts toggle and shows action failure when offline enqueue returns false (e.g. Web/unavailable store)',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      final transport = MockClient((request) async {
        if (request.method == 'POST') {
          throw http.ClientException('network down');
        }
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async =>
            client = await _createClient(transport, sessionId: 'sess-mess-3'),
      );
      final offlineSync = _RecordingOfflineSyncService(enqueueResult: false);

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: MessMealPlanScreen(
              client: client,
              offlineSyncService: offlineSync,
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        final dinnerSwitch = find.byType(Switch).last;
        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await _waitUntil(tester, () => offlineSync.enqueued.length == 1);
        await _waitUntil(
          tester,
          () => find
              .textContaining('Could not confirm the result.')
              .evaluate()
              .isNotEmpty,
        );

        expect(
          find.text('Saved offline — will sync when online'),
          findsNothing,
        );
        expect(tester.widget<Switch>(dinnerSwitch).value, isFalse);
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
    'offline toggle Dinner ON then OFF on same date passes replace: true with same deterministic opId',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      final transport = MockClient(
        (request) async => _jsonResponse(request, <Object>[]),
      );
      late SupabaseClient client;
      await tester.runAsync(
        () async =>
            client = await _createClient(transport, sessionId: 'sess-mess-4'),
      );
      final offlineSync = _RecordingOfflineSyncService();
      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: controller.stream,
      );
      connectivity.start();

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AppConnectivityScope(
              connectivity: connectivity,
              child: MessMealPlanScreen(
                client: client,
                offlineSyncService: offlineSync,
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        controller.add([ConnectivityResult.none]);
        await tester.pump();

        final dinnerSwitch = find.byType(Switch).last;
        expect(tester.widget<Switch>(dinnerSwitch).value, isFalse);

        // Toggle ON offline.
        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await _waitUntil(tester, () => offlineSync.enqueued.length == 1);
        expect(tester.widget<Switch>(dinnerSwitch).value, isTrue);

        // Toggle OFF offline on the same date/meal.
        await tester.tap(dinnerSwitch);
        await _waitUntil(tester, () => offlineSync.enqueued.length == 2);
        expect(tester.widget<Switch>(dinnerSwitch).value, isFalse);

        expect(offlineSync.enqueued[0].opId, 'mess:2026-10-12:dinner');
        expect(offlineSync.enqueued[0].replace, isTrue);
        expect(offlineSync.enqueued[0].payload, {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': true,
        });

        expect(offlineSync.enqueued[1].opId, 'mess:2026-10-12:dinner');
        expect(offlineSync.enqueued[1].replace, isTrue);
        expect(offlineSync.enqueued[1].payload, {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': false,
        });
        expect(tester.takeException(), isNull);
      } finally {
        connectivity.dispose();
        await controller.close();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'end-to-end offline ON then OFF replays DELETE (attending: false) and not UPSERT on recovery',
    (tester) async {
      // 09:00 IST on Oct 12: dinner is unlocked.
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      var postCalls = 0;
      var deleteCalls = 0;
      final transport = MockClient((request) async {
        if (request.method == 'POST') {
          postCalls++;
          return _jsonResponse(request, <Object>[], status: 201);
        }
        if (request.method == 'DELETE') {
          deleteCalls++;
          return _jsonResponse(request, <Object>[]);
        }
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient client;
      await tester.runAsync(
        () async =>
            client = await _createClient(transport, sessionId: 'sess-mess-e2e'),
      );
      final expectedScope = StudentReadCache.scopeFor(
        client.auth.currentSession,
      )!;
      final bridge = _MessInMemoryOutboxBridge();
      final offlineSync = OfflineSyncService(
        bridge: bridge,
        storage: _MessInMemorySecureStorage(),
        dbPathResolver: () async => '/tmp/mess_e2e_test.db',
      );
      final processor = HostelOutboxProcessor(
        client: client,
        now: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      offlineSync.configureOutboxSender(processor.processMutation);

      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: controller.stream,
      );
      connectivity.start();

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AppConnectivityScope(
              connectivity: connectivity,
              child: MessMealPlanScreen(
                client: client,
                offlineSyncService: offlineSync,
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.byType(Switch).evaluate().length == 3,
        );

        // Go offline and toggle Dinner ON -> OFF.
        controller.add([ConnectivityResult.none]);
        await tester.pump();

        final dinnerSwitch = find.byType(Switch).last;
        await tester.ensureVisible(dinnerSwitch);
        await tester.tap(dinnerSwitch);
        await _waitUntil(
          tester,
          () =>
              bridge
                  .outbox[expectedScope]?['mess:2026-10-12:dinner']?['payload_json']
                  ?.toString()
                  .contains('"attending":true') ==
              true,
        );

        await tester.tap(dinnerSwitch);
        await _waitUntil(
          tester,
          () =>
              bridge
                  .outbox[expectedScope]?['mess:2026-10-12:dinner']?['payload_json']
                  ?.toString()
                  .contains('"attending":false') ==
              true,
        );
        expect(postCalls, 0);
        expect(deleteCalls, 0);

        // Recover connectivity and drain via RefreshCoordinator / OfflineSyncService.
        controller.add([ConnectivityResult.wifi]);
        await tester.pump();
        final drained = await tester.runAsync(
          () => offlineSync.drainActiveScope(),
        );

        expect(drained, 1);
        expect(postCalls, 0);
        expect(deleteCalls, 1);
        expect(bridge.ackedOps, ['$expectedScope:mess:2026-10-12:dinner']);
        expect(bridge.outbox[expectedScope], isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        offlineSync.resetForTesting();
        connectivity.dispose();
        await controller.close();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );
}
