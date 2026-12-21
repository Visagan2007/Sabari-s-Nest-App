import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/core/theme/motion.dart';
import 'package:hostel_admin/features/mess/mess_management_screen.dart';
import 'package:hostel_admin/shared/widgets/app_avatar.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRealtimeChannel implements RealtimeChannel {
  _FakeRealtimeChannel({required this.name, required this.opts});

  final String name;
  final RealtimeChannelConfig opts;
  final List<void Function(PostgresChangePayload)> _postgresCallbacks = [];
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool unsubscribed = false;

  void emitStatus(RealtimeSubscribeStatus status, [Object? error]) {
    _subscribeCb?.call(status, error);
  }

  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload payload) callback,
  }) {
    _postgresCallbacks.add(callback);
    return this;
  }

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) {
    _subscribeCb = callback;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSupabaseClient implements SupabaseClient {
  _TestSupabaseClient(this._inner);

  final SupabaseClient _inner;
  final List<_FakeRealtimeChannel> createdChannels = [];
  final List<_FakeRealtimeChannel> removedChannels = [];

  @override
  GoTrueClient get auth => _inner.auth;

  @override
  SupabaseQueryBuilder from(String table) => _inner.from(table);

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final fake = _FakeRealtimeChannel(name: name, opts: opts);
    createdChannels.add(fake);
    return fake;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final fake = channel as _FakeRealtimeChannel;
    fake.unsubscribed = true;
    removedChannels.add(fake);
    return 'ok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
  String userId = 'staff-1',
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
    'mid-fetch user switch throws AppSessionExpiredException instead of hanging',
    (tester) async {
      final readGate = Completer<void>();
      final transport = MockClient((request) async {
        await readGate.future;
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessManagementScreen(client: client)),
        );
        await tester.pump();
        await tester.runAsync(
          () => inner.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token',
              'token_type': 'bearer',
              'user': {'id': 'staff-2'},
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
        expect(find.text('Session expired'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!readGate.isCompleted) readGate.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'LoadStateBanner surfaces refresh errors and stale data notices',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var failReads = false;
      final transport = MockClient((request) async {
        if (failReads) {
          return _jsonResponse(request, {
            'code': '22000',
            'message': 'internal db error',
          }, status: 400);
        }
        if (request.url.path.endsWith('/profiles')) {
          return _jsonResponse(request, [
            {'id': 'r1', 'name': 'Aarav', 'avatar_url': null},
          ]);
        }
        return _jsonResponse(request, [
          {'resident_id': 'r1', 'meal_type': 'lunch'},
        ]);
      });
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessManagementScreen(client: client)),
        );
        await _waitUntil(
          tester,
          () => find.text('Aarav').evaluate().isNotEmpty,
        );

        // Stale timer (5 minutes) surfaces LoadStateBanner without an error.
        await tester.pump(const Duration(minutes: 5, seconds: 1));
        expect(find.byType(LoadStateBanner), findsOneWidget);
        expect(find.text('Refresh'), findsOneWidget);

        // Failed refresh keeps cached data and shows error banner with Retry.
        failReads = true;
        await tester.tap(find.text('Refresh'));
        await _waitUntil(
          tester,
          () =>
              find.textContaining('Showing saved data.').evaluate().isNotEmpty,
        );
        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Aarav'), findsOneWidget);
        expect(find.textContaining('internal db error'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'normalizes UTC dates, avoids same-day double begin/refetch, and clamps out-of-range initialDate',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var fakeUtc = DateTime.utc(2026, 10, 12, 10, 0);
      TimeService.configureForTesting(clock: () => fakeUtc);

      final queriedDates = <String>[];
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/mess_opt_ins')) {
          queriedDates.add(request.url.queryParameters['opt_in_date'] ?? '');
          return _jsonResponse(request, <Object>[]);
        }
        return _jsonResponse(request, <Object>[]);
      });
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessManagementScreen(client: client)),
        );
        await _waitUntil(
          tester,
          () => find.text('Monday, Oct 12, 2026').evaluate().isNotEmpty,
        );
        expect(queriedDates, ['eq.2026-10-12']);

        final loadState = tester
            .widget<LoadStateView>(find.byType(LoadStateView))
            .state;
        var beginLoadingTransitions = 0;
        loadState.addListener(() {
          if (loadState.isLoading &&
              !loadState.hasLoaded &&
              loadState.error == null) {
            beginLoadingTransitions++;
          }
        });

        // Pick the exact same calendar day -> no reset, no refetch.
        await tester.tap(find.text('Monday, Oct 12, 2026'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(queriedDates, ['eq.2026-10-12']);
        expect(beginLoadingTransitions, 0);

        // Pick an earlier boundary day (Sep 12, 2026 = today - 30 days).
        await tester.tap(find.text('Monday, Oct 12, 2026'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Previous month'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('12'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await _waitUntil(
          tester,
          () => find.text('Saturday, Sep 12, 2026').evaluate().isNotEmpty,
        );
        expect(queriedDates, ['eq.2026-10-12', 'eq.2026-09-12']);
        expect(beginLoadingTransitions, 1);

        // Advance time by 3 days so Sep 12 is now before firstDate (Sep 15).
        // Opening the date picker must clamp initialDate without crashing.
        fakeUtc = DateTime.utc(2026, 10, 15, 10, 0);
        await tester.tap(find.text('Saturday, Sep 12, 2026'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'reconciles on RealtimeSubscribeStatus.subscribed reconnect, omits dead role column, sorts opt-ins deterministically, and uses AppAvatar + MotionSliverList',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var phase = 0;
      String? profileSelect;
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          profileSelect = request.url.queryParameters['select'];
          return _jsonResponse(request, [
            {'id': 'id-2', 'name': 'zara', 'avatar_url': null},
            {'id': 'id-1', 'name': 'Aarav', 'avatar_url': null},
            {'id': 'id-3', 'name': 'aarav', 'avatar_url': null},
            {'id': 'id-0', 'name': '   ', 'avatar_url': null},
          ]);
        }
        if (phase == 0) {
          return _jsonResponse(request, [
            {'resident_id': 'id-2', 'meal_type': 'dinner'},
            {'resident_id': 'id-3', 'meal_type': 'lunch'},
            {'resident_id': 'id-1', 'meal_type': 'breakfast'},
            {'resident_id': 'id-0', 'meal_type': 'dinner'},
          ]);
        }
        return _jsonResponse(request, [
          {'resident_id': 'id-1', 'meal_type': 'breakfast'},
          {'resident_id': 'id-1', 'meal_type': 'lunch'},
        ]);
      });
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        await tester.pumpWidget(
          MaterialApp(home: MessManagementScreen(client: client)),
        );
        await _waitUntil(tester, () => find.text('zara').evaluate().isNotEmpty);

        expect(profileSelect, isNotNull);
        expect(profileSelect, isNot(contains('role')));
        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.byType(ListView), findsNothing);
        expect(
          find.byType(MotionSliverList<Map<String, dynamic>>),
          findsOneWidget,
        );
        expect(find.byType(AppAvatar), findsNWidgets(4));

        // Deterministic sort: Aarav (id-1), aarav (id-3), Unknown Resident (id-0), zara (id-2).
        final sliverList = tester
            .widget<MotionSliverList<Map<String, dynamic>>>(
              find.byType(MotionSliverList<Map<String, dynamic>>),
            );
        expect(sliverList.items.map((item) => item['id']).toList(), [
          'id-1',
          'id-3',
          'id-0',
          'id-2',
        ]);

        // Initial healthy subscribe does not duplicate startup read.
        final channel = client.createdChannels.single;
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('zara'), findsOneWidget);

        // Disconnect then reconnect triggers reconciliation via RefreshCoordinator.
        phase = 1;
        channel.emitStatus(RealtimeSubscribeStatus.closed);
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 350));
        await _waitUntil(tester, () => find.text('zara').evaluate().isEmpty);
        expect(find.text('Aarav'), findsOneWidget);
        expect(find.text('LUNCH'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'fits narrow 320px viewport at 2.0x text scale in light and dark themes without overflows',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return _jsonResponse(request, [
            {
              'id': 'u1',
              'name': 'Very Long Resident Name For Narrow Screen',
              'avatar_url': null,
            },
          ]);
        }
        return _jsonResponse(request, [
          {'resident_id': 'u1', 'meal_type': 'breakfast'},
          {'resident_id': 'u1', 'meal_type': 'lunch'},
          {'resident_id': 'u1', 'meal_type': 'dinner'},
        ]);
      });
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          tester.view.physicalSize = const Size(320, 1200);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: MessManagementScreen(
                key: ValueKey(brightness),
                client: client,
              ),
            ),
          );
          await _waitUntil(
            tester,
            () => find.text('Breakfast').evaluate().isNotEmpty,
          );
          await tester.scrollUntilVisible(
            find.text('BREAKFAST'),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(find.text('DINNER'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'persists snapshot online, restores with offline banner on connection failure, and ignores stale scope',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String jwtFor(String userId, String sessionId) {
        String encode(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value)));
        return '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 2000000000})}.AA';
      }

      var failNetwork = false;
      final api = _MessFakeRustApi();
      final storage = _MessMemoryStorage();
      final offlineService = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/mess_widget.db',
      );
      final transport = MockClient((request) async {
        if (failNetwork) {
          throw http.ClientException('Network unreachable', request.url);
        }
        if (request.url.path.endsWith('/profiles')) {
          return _jsonResponse(request, [
            {'id': 'u1', 'name': 'Kavya Nair', 'avatar_url': null},
          ]);
        }
        return _jsonResponse(request, [
          {'resident_id': 'u1', 'meal_type': 'breakfast'},
          {'resident_id': 'u1', 'meal_type': 'dinner'},
        ]);
      });
      final inner = SupabaseClient(
        'https://example.supabase.co',
        'sb_publishable_test',
        httpClient: transport,
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      );
      await tester.runAsync(
        () => inner.auth.setInitialSession(
          jsonEncode({
            'access_token': jwtFor('staff-1', 'sess-1'),
            'token_type': 'bearer',
            'user': {'id': 'staff-1'},
          }),
        ),
      );
      final client = _TestSupabaseClient(inner);
      final searchStarted = Completer<void>();
      final allowSearchFinish = Completer<void>();

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: MessManagementScreen(
              client: client,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.text('Kavya Nair').evaluate().isNotEmpty,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        final scope1 = StudentReadCache.scopeFor(inner.auth.currentSession)!;
        expect(api.records[scope1]?['mess_opt_ins_snapshot'], hasLength(1));
        expect(api.records[scope1]?['mess_opt_ins_residents'], hasLength(1));
        expect(
          find.text(
            'Showing saved offline snapshot. Refresh when online for latest counts.',
          ),
          findsNothing,
        );

        // Cold-start offline restores saved snapshot with offline banner.
        failNetwork = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: MessManagementScreen(
              client: client,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find
              .text(
                'Showing saved offline snapshot. Refresh when online for latest counts.',
              )
              .evaluate()
              .isNotEmpty,
        );
        expect(find.text('Kavya Nair'), findsOneWidget);

        // Cross-scope session switch mid-restore discards stale snapshot.
        final slowApi = _MessFakeRustApi(
          seededRecords: api.records,
          onSearch: () async {
            if (!searchStarted.isCompleted) searchStarted.complete();
            await allowSearchFinish.future;
          },
        );
        final slowService = OfflineSyncService(
          bridge: slowApi,
          storage: storage,
          dbPathResolver: () async => '/tmp/mess_widget.db',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: MessManagementScreen(
              client: client,
              offlineSyncService: slowService,
            ),
          ),
        );
        await _waitUntil(tester, () => searchStarted.isCompleted);
        await tester.runAsync(
          () => inner.auth.setInitialSession(
            jsonEncode({
              'access_token': jwtFor('staff-2', 'sess-2'),
              'token_type': 'bearer',
              'user': {'id': 'staff-2'},
            }),
          ),
        );
        allowSearchFinish.complete();
        await _waitUntil(
          tester,
          () => find.byType(AppFailureView).evaluate().isNotEmpty,
        );
        expect(find.text('Kavya Nair'), findsNothing);
      } finally {
        if (!allowSearchFinish.isCompleted) allowSearchFinish.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          transport.close();
        });
      }
    },
  );
}

class _MessMemoryStorage extends FlutterSecureStorage {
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
}

class _MessFakeRustApi implements HostelRustApi {
  _MessFakeRustApi({
    Map<String, Map<String, List<Map<String, dynamic>>>>? seededRecords,
    this.onSearch,
  }) : records = seededRecords ?? {};

  final Map<String, Map<String, List<Map<String, dynamic>>>> records;
  final Future<void> Function()? onSearch;

  @override
  bool get isNativeAvailable => true;

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<String> ping() async => 'hostel_core:fake:0.1.0';

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async => bytes;

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: rgbaBytes, thumbPng: rgbaBytes);

  @override
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: bytes, thumbPng: bytes);

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async =>
      const QrVerificationOutcome(valid: false, reason: 'native_unavailable');

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async => null;

  @override
  Future<DecodedBarcodeFrame?> decodeBgraFrame(
    Uint8List bgraBytes, {
    required int width,
    required int height,
    required int rowStride,
    int? cropLeft,
    int? cropTop,
    int? cropWidth,
    int? cropHeight,
  }) async => null;

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  }) async {
    final rows = (jsonDecode(rowsJson) as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final list = records
        .putIfAbsent(scope, () => {})
        .putIfAbsent(collection, () => []);
    for (final row in rows) {
      list.removeWhere((item) => item['id'] == row['id']);
      list.add(row);
    }
    return rows.length;
  }

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    final list = records
        .putIfAbsent(scope, () => {})
        .putIfAbsent(collection, () => []);
    for (final row in rows) {
      list.removeWhere((item) => item['id'] == row.id);
      list.add({
        'id': row.id,
        'search_text': row.searchText,
        'payload_json': row.payloadJson,
        'updated_at_ms': row.updatedAtMs,
      });
    }
    return rows.length;
  }

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    final hits = await searchOfflineRecordsTyped(
      scope: scope,
      collection: collection,
      query: query,
      limit: limit,
    );
    return jsonEncode([
      for (final hit in hits)
        {
          'id': hit.id,
          'payload_json': hit.payloadJson,
          'updated_at_ms': hit.updatedAtMs,
        },
    ]);
  }

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    final handler = onSearch;
    if (handler != null) await handler();
    final list = records[scope]?[collection] ?? const [];
    final q = query.trim().toLowerCase();
    return list
        .where(
          (item) =>
              (item['search_text'] ?? '').toString().toLowerCase().contains(q),
        )
        .take(limit)
        .map(
          (item) => OfflineRecordHit(
            id: item['id'] as String,
            payloadJson: item['payload_json'] as String,
            updatedAtMs: item['updated_at_ms'] as int,
          ),
        )
        .toList();
  }

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    for (final item in records[scope]?[collection] ?? const []) {
      if (item['id'] == recordId) {
        return OfflineRecordHit(
          id: item['id'] as String,
          payloadJson: item['payload_json'] as String,
          updatedAtMs: item['updated_at_ms'] as int,
        );
      }
    }
    return null;
  }

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    records[scope]?[collection]?.removeWhere((item) => item['id'] == recordId);
  }

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async => '[]';

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {}

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    records.remove(scope);
  }

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async => '';
}
