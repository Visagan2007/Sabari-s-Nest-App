import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Session session(String id, String sessionId, {int exp = 100}) {
    String encode(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value)));
    return Session(
      accessToken:
          '${encode({'alg': 'HS256'})}.'
          '${encode({'iss': 'https://test.supabase.co/auth/v1', 'sub': id, 'session_id': sessionId, 'exp': exp})}.AA',
      tokenType: 'bearer',
      user: User(
        id: id,
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
      ),
    );
  }

  test(
    'a saved read survives a restart and a token refresh for its session',
    () async {
      final original = StudentReadCache.scopeFor(session('resident', 'first'))!;
      final refreshed = StudentReadCache.scopeFor(
        session('resident', 'first', exp: 200),
      );
      final newSignIn = StudentReadCache.scopeFor(
        session('resident', 'second'),
      )!;
      final otherResident = StudentReadCache.scopeFor(
        session('other', 'first'),
      )!;
      expect(refreshed, original);
      final cache = StudentReadCache();
      await cache.write(original, 'room', 'Room 10');

      final restarted = StudentReadCache();
      Future<String?> read(String scope) =>
          restarted.read(scope, 'room', (json) => json as String);
      expect(await read(original), 'Room 10');
      expect(await read(newSignIn), isNull);
      expect(await read(otherResident), isNull);
    },
  );

  test(
    'clearing a session waits for writes and preserves newer scopes',
    () async {
      final cache = StudentReadCache();
      final pending = cache.write('first', 'tickets', ['ticket']);
      final clear = cache.clearScope('first');
      final newer = cache.write('second', 'tickets', ['new']);
      await Future.wait([pending, clear, newer]);

      expect(await cache.read('first', 'tickets', (json) => json), isNull);
      expect(await cache.read('second', 'tickets', (json) => json), ['new']);
      await cache.clearScope('second');
      expect(await cache.read('second', 'tickets', (json) => json), isNull);
    },
  );

  test(
    'age, size, and malformed payloads limit what a screen can restore',
    () async {
      var now = DateTime.utc(2026, 11, 6);
      final cache = StudentReadCache(clock: () => now);
      await cache.write('first', 'room', 'Room 10');
      await cache.write('first', 'room', 'x' * (64 * 1024));
      expect(
        await cache.read('first', 'room', (json) => json as String),
        'Room 10',
      );
      expect(await cache.read('first', 'room', (json) => json as int), isNull);

      now = now.add(const Duration(hours: 24));
      expect(
        await cache.read(
          'first',
          'room',
          (json) => json,
          maxAge: const Duration(hours: 24),
        ),
        isNull,
      );
      expect(await cache.read('first', 'room', (json) => json), 'Room 10');
      now = now.add(const Duration(days: 6));
      expect(await cache.read('first', 'room', (json) => json), isNull);
    },
  );

  test('Android storage uses an isolated namespace', () {
    expect(
      StudentReadCache.defaultStorage.aOptions.storageNamespace,
      'student_read_cache',
    );
  });

  test('scopeFor rejects empty iss, sub, or session_id claims', () {
    Session jwtSession({
      required String userId,
      String? iss,
      String? sub,
      Object? sessionId,
    }) {
      String encode(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value)));
      return Session(
        accessToken:
            '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': ?iss, 'sub': ?sub, 'session_id': ?sessionId, 'exp': 100})}.AA',
        tokenType: 'bearer',
        user: User(
          id: userId,
          appMetadata: {},
          userMetadata: {},
          aud: 'authenticated',
          createdAt: '',
        ),
      );
    }

    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: '',
          sub: 'resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: '',
          iss: 'https://test.supabase.co/auth/v1',
          sub: '',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: '   ',
          sub: 'resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: null,
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: '',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: '   ',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: 123,
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'other-resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        Session(
          accessToken: 'not-a-jwt',
          tokenType: 'bearer',
          user: const User(
            id: 'resident',
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '',
          ),
        ),
      ),
      isNull,
    );
  });

  test(
    'remove deletes corrupt entries while preserving other scopes',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'hostel_admin-resident-read-v1-room': '{corrupt-json',
      });
      final cache = StudentReadCache();
      await cache.remove('first', 'room');
      expect(
        await StudentReadCache.defaultStorage.read(
          key: 'hostel_admin-resident-read-v1-room',
        ),
        isNull,
      );

      await cache.write('second', 'room', 'Room 20');
      await cache.remove('first', 'room');
      expect(await cache.read('second', 'room', (json) => json), 'Room 20');
    },
  );

  test(
    'write timeout unwedges slot and serializes concurrent reads cleanly',
    () async {
      final storage = _FakeSecureStorage();
      final hangGate = Completer<void>();
      storage.writeBlocker = hangGate;
      final cache = StudentReadCache(
        storage: storage,
        storageTimeout: const Duration(milliseconds: 30),
      );

      final hungWrite = cache.write('first', 'room', 'Stalled');
      // Read during hung write times out safely without crashing.
      expect(await cache.read('first', 'room', (json) => json), isNull);
      await hungWrite;

      // Subsequent writes/reads succeed once timeout unwedged the slot.
      storage.writeBlocker = null;
      await cache.write('first', 'room', 'Room A');
      final readA = cache.read('first', 'room', (json) => json);
      final writeB = cache.write('first', 'room', 'Room B');
      expect(await readA, 'Room A');
      await writeB;
      expect(await cache.read('first', 'room', (json) => json), 'Room B');

      hangGate.complete();
    },
  );

  test('async readLimit timeout returns null, reports telemetry, and leaves slot unwedged', () async {
    final previousTelemetry = appErrorTelemetry;
    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    addTearDown(() => appErrorTelemetry = previousTelemetry);

    final storage = _FakeSecureStorage();
    final readGate = Completer<void>();
    storage.readBlocker = readGate;
    final cache = StudentReadCache(
      storage: storage,
      storageTimeout: const Duration(milliseconds: 25),
    );

    expect(await cache.read('first', 'room', (json) => json), isNull);
    expect(diagnostics.map((d) => d.source), ['Saved resident data read']);
    expect(diagnostics.single.errorType, TimeoutException);

    readGate.complete();
    storage.readBlocker = null;
    await cache.write('first', 'room', 'Room 204');
    expect(await cache.read('first', 'room', (json) => json), 'Room 204');
  });

  test('SQLCipher-backed StudentReadCache stores >64 KiB payloads, enforces maxAge, and wipes SQLCipher + legacy storage on clearScope', () async {
    var now = DateTime.utc(2026, 12, 20);
    final legacyStorage = _FakeSecureStorage();
    final keyStorage = _FakeSecureStorage();
    final fakeApi = _CacheOfflineRustApi();
    final offlineSync = OfflineSyncService(
      bridge: fakeApi,
      storage: keyStorage,
      dbPathResolver: () async => '/tmp/student_read_cache_test.db',
      clock: () => now,
    );
    addTearDown(offlineSync.resetForTesting);

    // Seed legacy storage slots for both scopes to verify clearScope wipes legacy too.
    legacyStorage.data['hostel_admin-resident-read-v1-room'] = jsonEncode({
      'scope': 'scope-a',
      'savedAt': now.millisecondsSinceEpoch,
      'data': 'Legacy Room A',
    });
    legacyStorage.data['hostel_admin-resident-read-v1-tickets'] = jsonEncode({
      'scope': 'scope-b',
      'savedAt': now.millisecondsSinceEpoch,
      'data': ['Legacy B'],
    });

    final cache = StudentReadCache(
      clock: () => now,
      storage: legacyStorage,
      offlineSync: offlineSync,
    );

    final bigPayload = 'A' * (80 * 1024);
    await cache.write('scope-a', 'room', bigPayload);
    await cache.write('scope-b', 'room', 'Room B');

    // Written to SQLCipher collection 'student_read_cache', NOT dropped by 64 KiB cap.
    expect(
      fakeApi.records['scope-a']?['student_read_cache']?['room']?.payloadJson,
      isNotNull,
    );
    expect(
      await cache.read('scope-a', 'room', (json) => json as String),
      bigPayload,
    );
    expect(
      await cache.read('scope-b', 'room', (json) => json as String),
      'Room B',
    );

    // Enforces maxAge identically using savedAt timestamp.
    now = now.add(const Duration(hours: 24));
    expect(
      await cache.read(
        'scope-a',
        'room',
        (json) => json as String,
        maxAge: const Duration(hours: 24),
      ),
      isNull,
    );
    expect(
      await cache.read('scope-a', 'room', (json) => json as String),
      bigPayload,
    );

    // remove deletes only target scope from SQLCipher.
    await cache.remove('scope-a', 'room');
    expect(
      await cache.read('scope-a', 'room', (json) => json as String),
      isNull,
    );
    expect(
      await cache.read('scope-b', 'room', (json) => json as String),
      'Room B',
    );

    // clearScope wipes both SQLCipher and legacy slots for scope-a while preserving scope-b.
    await cache.write('scope-a', 'payments', {'due': 100});
    await cache.clearScope('scope-a');
    expect(fakeApi.wipedScopes, ['scope-a']);
    expect(fakeApi.records.containsKey('scope-a'), isFalse);
    expect(
      legacyStorage.data.containsKey('hostel_admin-resident-read-v1-room'),
      isFalse,
    );
    expect(
      legacyStorage.data.containsKey('hostel_admin-resident-read-v1-tickets'),
      isTrue,
    );
    expect(
      await cache.read('scope-b', 'room', (json) => json as String),
      'Room B',
    );
  });

  test('cold-start clearScope wipes unopened SQLCipher scope and blocks concurrent write until onClearScope completes', () async {
    final legacyStorage = _FakeSecureStorage();
    final keyStorage = _FakeSecureStorage();
    final fakeApi = _CacheOfflineRustApi();
    // Pre-populate SQLCipher store before any read/write on this instance.
    fakeApi.records['scope-a'] = {
      'student_read_cache': {
        'room': const OfflineRecordHit(
          id: 'room',
          payloadJson: '{"scope":"scope-a","savedAt":1,"data":"Old"}',
          updatedAtMs: 1,
        ),
      },
    };
    fakeApi.records['scope-b'] = {
      'student_read_cache': {
        'room': const OfflineRecordHit(
          id: 'room',
          payloadJson: '{"scope":"scope-b","savedAt":1,"data":"Keep B"}',
          updatedAtMs: 1,
        ),
      },
    };

    final coldOfflineSync = OfflineSyncService(
      bridge: fakeApi,
      storage: keyStorage,
      dbPathResolver: () async => '/tmp/cold_cache_clear.db',
    );
    addTearDown(coldOfflineSync.resetForTesting);

    final coldCache = StudentReadCache(
      storage: legacyStorage,
      offlineSync: coldOfflineSync,
    );
    expect(coldOfflineSync.isInitialized, isFalse);
    await coldCache.clearScope('scope-a');
    expect(coldOfflineSync.isInitialized, isTrue);
    expect(coldOfflineSync.activeScope, isNull);
    expect(fakeApi.wipedScopes, ['scope-a']);
    expect(fakeApi.records.containsKey('scope-a'), isFalse);
    expect(fakeApi.records['scope-b']?['student_read_cache'], hasLength(1));

    // Verify concurrent write initiated right after clearScope cannot overtake onClearScope.
    final clearHookStarted = Completer<void>();
    final allowClearHookFinish = Completer<void>();
    final events = <String>[];
    final barrierCache = StudentReadCache(
      storage: legacyStorage,
      offlineSync: coldOfflineSync,
      onClearScope: (scope) async {
        events.add('onClearScope:start:$scope');
        if (!clearHookStarted.isCompleted) clearHookStarted.complete();
        await allowClearHookFinish.future;
        await coldOfflineSync.wipeScope(scope);
        events.add('onClearScope:end:$scope');
      },
    );

    final clearFuture = barrierCache.clearScope('scope-a');
    await clearHookStarted.future;

    final concurrentWrite = barrierCache
        .write('scope-a', 'room', 'Fresh After Wipe')
        .then((_) => events.add('write:done'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // Write must still be blocked behind clearScope's onClearScope hook.
    expect(events, ['onClearScope:start:scope-a']);

    allowClearHookFinish.complete();
    await Future.wait([clearFuture, concurrentWrite]);
    expect(events, [
      'onClearScope:start:scope-a',
      'onClearScope:end:scope-a',
      'write:done',
    ]);
    expect(
      await barrierCache.read('scope-a', 'room', (json) => json as String),
      'Fresh After Wipe',
    );
  });
}

class _CacheOfflineRustApi implements HostelRustApi {
  final Map<String, Map<String, Map<String, OfflineRecordHit>>> records = {};
  final List<String> wipedScopes = [];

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
  }) async => 0;

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => '[]';

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    final map = records
        .putIfAbsent(scope, () => {})
        .putIfAbsent(collection, () => {});
    for (final row in rows) {
      map[row.id] = OfflineRecordHit(
        id: row.id,
        payloadJson: row.payloadJson,
        updatedAtMs: row.updatedAtMs,
      );
    }
    return rows.length;
  }

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => const [];

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async => records[scope]?[collection]?[recordId];

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    records[scope]?[collection]?.remove(recordId);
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
    wipedScopes.add(scope);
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

class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> data = {};
  Completer<void>? writeBlocker;
  Completer<void>? readBlocker;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (readGateOrNull case final blocker?) await blocker.future;
    return data[key];
  }

  Completer<void>? get readGateOrNull => readBlocker;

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
    if (writeBlocker != null) await writeBlocker!.future;
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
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
  }) async => data.remove(key);
}
