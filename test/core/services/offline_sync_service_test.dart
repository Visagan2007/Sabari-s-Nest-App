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
  _FakeOfflineRustApi({
    this.available = true,
    bool? computeAvailable,
    bool? offlineStoreAvailable,
    this.onInit,
    this.onReplace,
  }) : isComputeAvailable = computeAvailable ?? available,
       isOfflineStoreAvailable = offlineStoreAvailable ?? available;

  final bool available;
  @override
  final bool isComputeAvailable;
  @override
  final bool isOfflineStoreAvailable;
  final Future<void> Function(String dbPath, String hexKey, String scope)?
  onInit;
  final Future<void> Function(String scope, String opId)? onReplace;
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
  Future<bool> ensureComputeAvailable() async => isComputeAvailable;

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
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    final scopeMap = records.putIfAbsent(scope, () => {});
    final list = scopeMap.putIfAbsent(collection, () => []);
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
    final list = records[scope]?[collection] ?? const [];
    final q = query.trim().toLowerCase();
    return list
        .where((item) {
          final text = (item['search_text'] ?? '').toString().toLowerCase();
          return q.isEmpty || text.contains(q);
        })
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
    final list = records[scope]?[collection] ?? const [];
    for (final item in list) {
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
    final handler = onReplace;
    if (handler != null) {
      await handler(scope, opId);
    }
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

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async => '';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Web WASM profile (compute true, offline store false) never initializes offline store', () async {
    final api = _FakeOfflineRustApi(
      available: false,
      computeAvailable: true,
      offlineStoreAvailable: false,
    );
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/web_wasm.db',
    );
    addTearDown(service.resetForTesting);

    expect(await service.ensureInitializedForScope('scope-web'), isFalse);
    expect(api.initCalls, 0);
    await service.wipeScope('scope-web');
    expect(api.wipedScopes, isEmpty);
  });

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

  test('isSupportedForScope, typed upsert/search, readExactSnapshot, and deleteSnapshotRecord are strictly scoped', () async {
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/typed_sync_test.db',
      clock: () => DateTime.fromMillisecondsSinceEpoch(1760000100000),
    );
    addTearDown(service.resetForTesting);

    expect(service.isSupportedForScope('scope-a'), isTrue);
    expect(service.isSupportedForScope('   '), isFalse);

    final unavailable = OfflineSyncService(
      bridge: _FakeOfflineRustApi(available: false),
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/typed_unavail.db',
    );
    addTearDown(unavailable.resetForTesting);
    expect(unavailable.isSupportedForScope('scope-a'), isFalse);

    final written = await service.upsertSnapshot(
      scope: 'scope-a',
      collection: 'student_read_cache',
      rows: const [
        (id: 'room', searchText: 'room', payload: {'room_no': '204'}),
      ],
    );
    expect(written, 1);
    await service.upsertSnapshot(
      scope: 'scope-b',
      collection: 'student_read_cache',
      rows: const [
        (id: 'room', searchText: 'room', payload: {'room_no': '305'}),
      ],
    );

    final hitA = await service.readExactSnapshot(
      scope: 'scope-a',
      collection: 'student_read_cache',
      id: 'room',
    );
    expect(hitA?.tryDecodePayload()?['room_no'], '204');
    expect(
      await service.readExactSnapshot(
        scope: 'scope-a',
        collection: 'other',
        id: 'room',
      ),
      isNull,
    );

    await service.deleteSnapshotRecord(
      scope: 'scope-a',
      collection: 'student_read_cache',
      id: 'room',
    );
    expect(
      await service.readExactSnapshot(
        scope: 'scope-a',
        collection: 'student_read_cache',
        id: 'room',
      ),
      isNull,
    );
    expect(
      await service.searchSnapshot(
        scope: 'scope-a',
        collection: 'student_read_cache',
        query: 'room',
      ),
      isEmpty,
    );
    final hitB = await service.readExactSnapshot(
      scope: 'scope-b',
      collection: 'student_read_cache',
      id: 'room',
    );
    expect(hitB?.tryDecodePayload()?['room_no'], '305');
  });

  test('cold-start wipeScope and wipeScopeIfInitialized open unopened store, wipe scope, and leave activeScope null', () async {
    final api = _FakeOfflineRustApi();
    // Simulate pre-populated store from a prior session.
    api.records['scope-a'] = {
      'student_read_cache': [
        {
          'id': 'room',
          'search_text': 'room',
          'payload_json': '{"room_no":"204"}',
          'updated_at_ms': 1,
        },
      ],
    };
    api.records['scope-b'] = {
      'student_read_cache': [
        {
          'id': 'room',
          'search_text': 'room',
          'payload_json': '{"room_no":"305"}',
          'updated_at_ms': 2,
        },
      ],
    };
    api.outbox['scope-a'] = {
      'op-1': {
        'op_id': 'op-1',
        'op_type': 'sync',
        'payload_json': '{}',
        'created_at_ms': 1,
        'attempts': 0,
      },
    };

    final storage = _InMemorySecureStorage();
    final coldService = OfflineSyncService(
      bridge: api,
      storage: storage,
      dbPathResolver: () async => '/tmp/cold_wipe.db',
    );
    addTearDown(coldService.resetForTesting);

    expect(coldService.isInitialized, isFalse);
    expect(coldService.activeScope, isNull);

    await coldService.wipeScopeIfInitialized('scope-a');

    expect(api.initCalls, 1);
    expect(api.wipedScopes, ['scope-a']);
    expect(coldService.isInitialized, isTrue);
    expect(coldService.activeScope, isNull);
    expect(api.records.containsKey('scope-a'), isFalse);
    expect(api.outbox.containsKey('scope-a'), isFalse);
    expect(api.records['scope-b']?['student_read_cache'], hasLength(1));

    // Fresh cold-start instance also works with direct wipeScope().
    final secondCold = OfflineSyncService(
      bridge: api,
      storage: storage,
      dbPathResolver: () async => '/tmp/cold_wipe.db',
    );
    addTearDown(secondCold.resetForTesting);
    await secondCold.wipeScope('scope-b');
    expect(secondCold.activeScope, isNull);
    expect(api.records.containsKey('scope-b'), isFalse);
  });

  test('enqueueMutation replace: true overwrites payload and resets attempts while replace: false preserves INSERT OR IGNORE', () async {
    var nowMs = 1000;
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/replace_outbox_test.db',
      clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
    );
    addTearDown(service.resetForTesting);

    expect(
      await service.enqueueMutation(
        scope: 'scope-a',
        opId: 'mess:2026-10-12:dinner',
        opType: 'mess_opt_in_set',
        payload: {'attending': true},
      ),
      isTrue,
    );
    api.outbox['scope-a']!['mess:2026-10-12:dinner']!['attempts'] = 3;

    nowMs = 1500;
    expect(
      await service.enqueueMutation(
        scope: 'scope-a',
        opId: 'mess:2026-10-12:dinner',
        opType: 'mess_opt_in_set_ignored',
        payload: {'attending': false},
        replace: false,
      ),
      isTrue,
    );
    final afterIgnore = api.outbox['scope-a']!['mess:2026-10-12:dinner']!;
    expect(afterIgnore['op_type'], 'mess_opt_in_set');
    expect(afterIgnore['payload_json'], '{"attending":true}');
    expect(afterIgnore['created_at_ms'], 1000);
    expect(afterIgnore['attempts'], 3);

    nowMs = 2000;
    expect(
      await service.enqueueMutation(
        scope: 'scope-a',
        opId: 'mess:2026-10-12:dinner',
        opType: 'mess_opt_in_set_v2',
        payload: {'attending': false},
        replace: true,
      ),
      isTrue,
    );
    final afterReplace = api.outbox['scope-a']!['mess:2026-10-12:dinner']!;
    expect(afterReplace['op_type'], 'mess_opt_in_set_v2');
    expect(afterReplace['payload_json'], '{"attending":false}');
    expect(afterReplace['created_at_ms'], 2000);
    expect(afterReplace['attempts'], 0);
  });

  test('in-flight replace: true supersedes draining mutation without acking stale row and drains replacement immediately', () async {
    final api = _FakeOfflineRustApi();
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/inflight_replace_test.db',
    );
    addTearDown(service.resetForTesting);

    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'mess:2026-10-12:dinner',
      opType: 'mess_opt_in_set',
      payload: {'attending': true},
      replace: true,
    );

    final firstSendStarted = Completer<void>();
    final allowFirstFinish = Completer<void>();
    final sentAttending = <bool>[];

    final drain = service.drainPendingMutations(
      scope: 'scope-a',
      sender: (mutation) async {
        final attending = mutation.tryDecodePayload()!['attending'] as bool;
        sentAttending.add(attending);
        if (sentAttending.length == 1) {
          firstSendStarted.complete();
          await allowFirstFinish.future;
        }
        return true;
      },
    );

    await firstSendStarted.future;
    expect(
      await service.enqueueMutation(
        scope: 'scope-a',
        opId: 'mess:2026-10-12:dinner',
        opType: 'mess_opt_in_set',
        payload: {'attending': false},
        replace: true,
      ),
      isTrue,
    );
    expect(api.ackedOps, isEmpty);

    allowFirstFinish.complete();
    expect(await drain, 1);
    expect(sentAttending, [true, false]);
    expect(api.ackedOps, ['scope-a:mess:2026-10-12:dinner']);
    expect(api.outbox['scope-a'], isEmpty);
  });

  test('back-to-back replace: true writes serialize in FIFO order and wait for slow bridge write before re-peek', () async {
    final firstReplaceStarted = Completer<void>();
    final allowFirstReplace = Completer<void>();
    var replaceCalls = 0;
    final api = _FakeOfflineRustApi(
      onReplace: (_, _) async {
        replaceCalls++;
        if (replaceCalls == 2) {
          firstReplaceStarted.complete();
          await allowFirstReplace.future;
        }
      },
    );
    final service = OfflineSyncService(
      bridge: api,
      storage: _InMemorySecureStorage(),
      dbPathResolver: () async => '/tmp/serialized_replace_test.db',
    );
    addTearDown(service.resetForTesting);

    await service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-1',
      opType: 'mess_opt_in_set',
      payload: {'step': 1},
      replace: true,
    );

    final firstSendStarted = Completer<void>();
    final allowFirstSend = Completer<void>();
    final sentSteps = <int>[];
    final drain = service.drainPendingMutations(
      scope: 'scope-a',
      sender: (mutation) async {
        final step = mutation.tryDecodePayload()!['step'] as int;
        sentSteps.add(step);
        if (sentSteps.length == 1) {
          firstSendStarted.complete();
          await allowFirstSend.future;
        }
        return true;
      },
    );

    await firstSendStarted.future;
    final writeTwo = service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-1',
      opType: 'mess_opt_in_set',
      payload: {'step': 2},
      replace: true,
    );
    final writeThree = service.enqueueMutation(
      scope: 'scope-a',
      opId: 'op-1',
      opType: 'mess_opt_in_set',
      payload: {'step': 3},
      replace: true,
    );
    await firstReplaceStarted.future;

    // Old send finishes BEFORE writeTwo / writeThree hit storage.
    allowFirstSend.complete();
    await Future<void>.delayed(Duration.zero);
    expect(api.ackedOps, isEmpty);
    expect(sentSteps, [1]);

    allowFirstReplace.complete();
    expect(await Future.wait([writeTwo, writeThree]), [true, true]);
    expect(await drain, 1);
    expect(sentSteps, [1, 3]);
    expect(api.ackedOps, ['scope-a:op-1']);
    expect(api.outbox['scope-a'], isEmpty);
  });
}
