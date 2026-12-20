import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/state/refresh_coordinator.dart';
import 'package:material_ui/material_ui.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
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

class _FakeOfflineRustApi implements HostelRustApi {
  _FakeOfflineRustApi({this.available = true, this.onInit});

  final bool available;
  final Future<void> Function(String dbPath, String hexKey, String scope)?
  onInit;
  String? initDbPath;
  String? initHexKey;
  int initCalls = 0;
  final Map<String, Map<String, List<Map<String, dynamic>>>> records = {};
  final Map<String, Map<String, Map<String, dynamic>>> outbox = {};
  final List<String> ackedOps = [];
  final List<String> wipedScopes = [];

  @override
  bool get isNativeAvailable => available;

  @override
  Future<String> ping() async => 'hostel_core:fake:0.1.0';

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async => bytes;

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
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {
    initCalls++;
    initDbPath = dbPath;
    initHexKey = hexKey;
    final handler = onInit;
    if (handler != null) {
      await handler(dbPath, hexKey, accountScope);
    }
  }

  @override
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  }) async {
    final decoded = (jsonDecode(rowsJson) as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final scopeMap = records.putIfAbsent(scope, () => {});
    final list = scopeMap.putIfAbsent(collection, () => []);
    for (final row in decoded) {
      list.removeWhere((item) => item['id'] == row['id']);
      list.add(row);
    }
    return decoded.length;
  }

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    final list = records[scope]?[collection] ?? const [];
    final q = query.trim().toLowerCase();
    final hits = list
        .where((item) {
          final text = (item['search_text'] ?? '').toString().toLowerCase();
          return q.isEmpty || text.contains(q);
        })
        .take(limit)
        .map(
          (item) => {
            'id': item['id'],
            'payload_json': item['payload_json'],
            'updated_at_ms': item['updated_at_ms'],
          },
        )
        .toList();
    return jsonEncode(hits);
  }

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
    wipedScopes.add(scope);
    records.remove(scope);
    outbox.remove(scope);
  }

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'generates, persists, and validates 256-bit DB encryption key',
    () async {
      final storage = _InMemorySecureStorage();
      final api = _FakeOfflineRustApi();
      final service = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/offline_test.db',
        random: Random(7),
      );

      expect(await service.ensureInitializedForScope('scope-a'), isTrue);
      expect(api.initHexKey, matches(RegExp(r'^[0-9a-f]{64}$')));
      final firstKey = api.initHexKey!;
      expect(api.initDbPath, '/tmp/offline_test.db');

      final restarted = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/offline_test.db',
        random: Random(99),
      );
      expect(await restarted.ensureInitializedForScope('scope-a'), isTrue);
      expect(api.initHexKey, firstKey);

      // Corrupt key is replaced safely.
      storage.values[OfflineSyncService.encryptionKeySlot] = 'bad-key';
      final repaired = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/offline_test.db',
        random: Random(42),
      );
      expect(await repaired.ensureInitializedForScope('scope-a'), isTrue);
      expect(api.initHexKey, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(api.initHexKey, isNot(firstKey));
    },
  );

  test('upsert and search snapshots are partitioned by scope', () async {
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/offline_test.db',
      clock: () => DateTime.fromMillisecondsSinceEpoch(1760000000000),
    );

    final written = await service.upsertSnapshot(
      scope: 'scope-a',
      collection: 'residents',
      rows: const [
        (
          id: 'res-1',
          searchText: 'Kavya Room 204',
          payload: {'name': 'Kavya', 'room_no': '204'},
        ),
      ],
    );
    expect(written, 1);

    final hitsA = await service.searchSnapshot(
      scope: 'scope-a',
      collection: 'residents',
      query: 'kav',
    );
    expect(hitsA, hasLength(1));
    expect(hitsA.single.tryDecodePayload()?['name'], 'Kavya');

    final hitsB = await service.searchSnapshot(
      scope: 'scope-b',
      collection: 'residents',
      query: 'kav',
    );
    expect(hitsB, isEmpty);
  });

  test('drainPendingMutations deduplicates concurrent flushes and acks only successes', () async {
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/offline_test.db',
    );

    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-1',
      opType: 'mess_opt_in',
      payload: {'meal': 'lunch'},
    );
    // Duplicate enqueue is idempotent.
    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-1',
      opType: 'mess_opt_in',
      payload: {'meal': 'dinner'},
    );
    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-2',
      opType: 'ticket_note',
      payload: {'note': 'leak'},
    );

    final seen = <String>[];
    final gate = Completer<void>();
    Future<bool> sender(PendingSyncMutation mutation) async {
      seen.add(mutation.opId);
      if (mutation.opId == 'op-1') {
        await gate.future;
        return true;
      }
      return false;
    }

    final firstDrain = service.drainPendingMutations(
      scope: 'scope-a',
      sender: sender,
    );
    final duplicateDrain = service.drainPendingMutations(
      scope: 'scope-a',
      sender: sender,
    );
    await Future<void>.delayed(Duration.zero);
    gate.complete();

    final results = await Future.wait([firstDrain, duplicateDrain]);
    expect(results, [1, 1]);
    expect(seen, ['op-1', 'op-2']);
    expect(api.ackedOps, ['scope-a:op-1']);
    expect(api.outbox['scope-a']?.keys, ['op-2']);
  });

  test('wipeScope prevents concurrent drain from acking stale ops and StudentReadCache.clearScope wipes store', () async {
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/offline_test.db',
    );

    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-a',
      opType: 'sync',
      payload: {'x': 1},
    );
    await service.enqueueMutation(
      scope: 'scope-b',
      opId: 'op-b',
      opType: 'sync',
      payload: {'x': 2},
    );

    final sendStarted = Completer<void>();
    final allowFinish = Completer<void>();
    final drain = service.drainPendingMutations(
      scope: 'scope-a',
      sender: (_) async {
        sendStarted.complete();
        await allowFinish.future;
        return true;
      },
    );

    await sendStarted.future;
    final wiped = <String>[];
    final cache = StudentReadCache(
      storage: _InMemorySecureStorage(),
      onClearScope: (scope) async {
        wiped.add(scope);
        await service.wipeScope(scope);
      },
    );
    await cache.clearScope('scope-a');
    allowFinish.complete();

    expect(await drain, 0);
    expect(wiped, ['scope-a']);
    expect(api.ackedOps, isEmpty);
    expect(api.wipedScopes, ['scope-a']);
    expect(api.outbox.containsKey('scope-a'), isFalse);
    expect(api.outbox['scope-b']?.containsKey('op-b'), isTrue);
  });

  test(
    'web/unavailable bridge returns safe empty fallbacks without writing keys',
    () async {
      final storage = _InMemorySecureStorage();
      final api = _FakeOfflineRustApi(available: false);
      final service = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/offline_test.db',
      );

      expect(await service.ensureInitializedForScope('scope-a'), isFalse);
      expect(storage.values, isEmpty);
      expect(
        await service.upsertSnapshot(
          scope: 'scope-a',
          collection: 'residents',
          rows: const [(id: '1', searchText: 'a', payload: {})],
        ),
        0,
      );
      expect(
        await service.searchSnapshot(
          scope: 'scope-a',
          collection: 'residents',
          query: 'a',
        ),
        isEmpty,
      );
      expect(
        await service.enqueueMutation(
          scope: 'scope-a',
          opId: 'op-1',
          opType: 'x',
          payload: {},
        ),
        isFalse,
      );
      expect(
        await service.drainPendingMutations(
          scope: 'scope-a',
          sender: (_) async => true,
        ),
        0,
      );
    },
  );

  test('recovers once by deleting unreadable DB sidecars and rotating key on decryption failure', () async {
    final storage = _InMemorySecureStorage();
    storage.values[OfflineSyncService.encryptionKeySlot] =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    var lockedWithOldDb = true;
    final resetPaths = <String>[];
    final api = _FakeOfflineRustApi(
      onInit: (dbPath, hexKey, scope) async {
        if (lockedWithOldDb) {
          throw StateError('invalid_encryption_key_or_corrupt_db');
        }
      },
    );
    final service = OfflineSyncService(
      bridge: api,
      storage: storage,
      dbPathResolver: () async => '/tmp/recovery.db',
      dbResetter: (path) async {
        resetPaths.add(path);
        lockedWithOldDb = false;
      },
      random: Random(123),
    );

    expect(await service.ensureInitializedForScope('scope-a'), isTrue);
    expect(resetPaths, ['/tmp/recovery.db']);
    expect(api.initCalls, 2);
    expect(
      storage.values[OfflineSyncService.encryptionKeySlot],
      isNot('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
    );
    expect(
      storage.values[OfflineSyncService.encryptionKeySlot],
      matches(RegExp(r'^[0-9a-f]{64}$')),
    );

    // If recovery retry still fails, fails cleanly once without looping.
    final alwaysBroken = OfflineSyncService(
      bridge: _FakeOfflineRustApi(
        onInit: (_, _, _) async =>
            throw StateError('sqlite_prepare_failed:26:file is not a database'),
      ),
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/broken.db',
      dbResetter: (_) async {},
      random: Random(456),
    );
    expect(await alwaysBroken.ensureInitializedForScope('scope-a'), isFalse);
  });

  test('wipeScopeIfInitialized during in-flight init blocks resurrection and wipes after init completes', () async {
    final initStarted = Completer<void>();
    final allowInitFinish = Completer<void>();
    final api = _FakeOfflineRustApi(
      onInit: (_, _, _) async {
        if (!initStarted.isCompleted) initStarted.complete();
        await allowInitFinish.future;
      },
    );
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/race.db',
    );

    final upsertFuture = service.upsertSnapshot(
      scope: 'scope-a',
      collection: 'residents',
      rows: const [
        (id: 'res-1', searchText: 'Kavya', payload: {'name': 'Kavya'}),
      ],
    );
    final enqueueFuture = service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-race',
      opType: 'sync',
      payload: {'x': 1},
    );
    await initStarted.future;

    final wipeFuture = service.wipeScopeIfInitialized('scope-a');
    allowInitFinish.complete();

    expect(await upsertFuture, 0);
    expect(await enqueueFuture, isFalse);
    await wipeFuture;
    expect(api.wipedScopes, ['scope-a']);
    expect(api.records, isEmpty);
    expect(api.outbox, isEmpty);
  });

  test('default StudentReadCache clearScope hook wipes initialized OfflineSyncService.instance', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _FakeOfflineRustApi();
    HostelRustBridge.overrideForTesting(api);
    OfflineSyncService.instance.resetForTesting();
    addTearDown(() {
      OfflineSyncService.instance.resetForTesting();
      HostelRustBridge.overrideForTesting(null);
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/tmp/default_hook_test',
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          ),
    );

    expect(
      await OfflineSyncService.instance.ensureInitializedForScope('scope-a'),
      isTrue,
    );
    await OfflineSyncService.instance.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-default-1',
      opType: 'sync',
      payload: {'ok': true},
    );

    final cache = StudentReadCache(storage: _InMemorySecureStorage());
    await cache.clearScope('scope-a');

    expect(api.wipedScopes, ['scope-a']);
    expect(api.outbox.containsKey('scope-a'), isFalse);
  });

  testWidgets(
    'RefreshCoordinator offline -> available transition drains active outbox once',
    (tester) async {
      final api = _FakeOfflineRustApi();
      final service = OfflineSyncService(
        bridge: api,
        storage: _InMemorySecureStorage(),
        dbPathResolver: () async => '/tmp/connectivity.db',
      );
      addTearDown(service.resetForTesting);

      await service.enqueueMutation(
        scope: 'scope-a',
        opId: 'op-net-1',
        opType: 'mess_opt_in',
        payload: {'meal': 'lunch'},
      );
      final drained = <String>[];
      service.configureOutboxSender((mutation) async {
        drained.add(mutation.opId);
        return true;
      });

      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.none],
        changes: controller.stream,
      );
      connectivity.start();
      addTearDown(() async {
        connectivity.dispose();
        await controller.close();
      });
      await tester.pump();

      final coordA = RefreshCoordinator(() async {});
      final coordB = RefreshCoordinator(() async {});
      addTearDown(() {
        coordA.dispose();
        coordB.dispose();
      });

      Widget buildHost() => AppConnectivityScope(
        connectivity: connectivity,
        child: Builder(
          builder: (context) {
            coordA.bindTo(context);
            coordB.bindTo(context);
            return const Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox.shrink(),
            );
          },
        ),
      );

      await tester.pumpWidget(buildHost());
      controller.add([ConnectivityResult.wifi]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(drained, ['op-net-1']);
      expect(api.ackedOps, ['scope-a:op-net-1']);
    },
  );
}
