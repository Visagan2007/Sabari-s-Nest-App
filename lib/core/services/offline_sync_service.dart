import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../native/hostel_rust_bridge.dart';
import '../network/app_error_handler.dart';
import '../state/refresh_coordinator.dart';

/// A single FTS5 search hit returned from the encrypted offline SQLite store.
final class OfflineSearchHit {
  const OfflineSearchHit({
    required this.id,
    required this.payloadJson,
    required this.updatedAtMs,
  });

  final String id;
  final String payloadJson;
  final int updatedAtMs;

  Map<String, dynamic>? tryDecodePayload() {
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// A queued offline mutation stored durably in the Rust sync outbox table.
final class PendingSyncMutation {
  const PendingSyncMutation({
    required this.opId,
    required this.opType,
    required this.payloadJson,
    required this.createdAtMs,
    required this.attempts,
  });

  final String opId;
  final String opType;
  final String payloadJson;
  final int createdAtMs;
  final int attempts;

  Map<String, dynamic>? tryDecodePayload() {
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// Attempts to deliver a queued mutation to the server.
///
/// Return `true` only after server confirmation so the op is acknowledged and
/// deleted. Return `false` or throw to keep the op queued for retry.
typedef OfflineMutationSender = Future<bool> Function(
  PendingSyncMutation mutation,
);

/// Coordinates the encrypted Rust SQLite cache, FTS5 search index, and
/// idempotent sync outbox queue while preserving strict per-session scoping.
class OfflineSyncService {
  OfflineSyncService({
    HostelRustApi? bridge,
    FlutterSecureStorage? storage,
    this._dbPathResolver,
    this._dbResetter,
    DateTime Function()? clock,
    Random? random,
  }) : _bridgeOverride = bridge,
       _storage = storage ?? defaultStorage,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  static final instance = OfflineSyncService();

  /// Isolated secure-storage slot holding the 256-bit (64-hex-char) SQLCipher key.
  static const encryptionKeySlot = 'hostel_admin-offline-db-key-v1';

  static const defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(storageNamespace: 'offline_store_keys'),
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static final _hexKeyPattern = RegExp(r'^[0-9a-fA-F]{64}$');

  final HostelRustApi? _bridgeOverride;
  final FlutterSecureStorage _storage;
  final Future<String> Function()? _dbPathResolver;
  final Future<void> Function(String dbPath)? _dbResetter;
  final DateTime Function() _clock;
  final Random _random;

  Future<bool>? _initFuture;
  bool _initialized = false;
  bool _pathProviderUnavailable = false;
  String? _activeScope;
  OfflineMutationSender? _outboxSender;
  Future<bool> Function()? _beforeOutboxDrain;
  bool _listeningToConnectivity = false;
  final Map<String, Future<int>> _inFlightDrains = {};
  final Map<String, Future<int>> _inFlightActiveDrains = {};
  final Map<String, int> _scopeGeneration = {};
  final Map<String, int> _opRevision = {};
  final Map<String, int> _scopeReplaceSeq = {};
  final Map<String, Future<void>> _inFlightOpWrites = {};

  HostelRustApi get _bridge => _bridgeOverride ?? HostelRustBridge.instance;

  bool get _isUnconfiguredTestHost =>
      _bridgeOverride == null &&
      _dbPathResolver == null &&
      !HostelRustBridge.hasTestOverride &&
      isPlatformFlutterTestHost;

  bool get isInitialized => _initialized;
  String? get activeScope => _activeScope;

  /// Whether native encrypted SQLCipher storage is supported for [scope].
  bool isSupportedForScope(String scope) =>
      !kIsWeb &&
      scope.trim().isNotEmpty &&
      !_isUnconfiguredTestHost &&
      !_pathProviderUnavailable &&
      _bridge.isOfflineStoreAvailable;

  int _generationFor(String scope) => _scopeGeneration[scope] ?? 0;

  void _bumpGeneration(String scope) {
    _scopeGeneration[scope] = _generationFor(scope) + 1;
  }

  String _opKey(String scope, String opId) => '$scope\u0000$opId';

  int _opRevisionFor(String scope, String opId) =>
      _opRevision[_opKey(scope, opId)] ?? 0;

  void _bumpOpRevision(String scope, String opId) {
    final key = _opKey(scope, opId);
    _opRevision[key] = (_opRevision[key] ?? 0) + 1;
    _scopeReplaceSeq[scope] = (_scopeReplaceSeq[scope] ?? 0) + 1;
  }

  /// Serializes write/ack operations per `(scope, opId)` so rapid user taps
  /// preserve exact FIFO order and never race with outbox acknowledgements.
  Future<T> _serializeOpAction<T>(
    String scope,
    String opId,
    Future<T> Function() action,
  ) {
    final key = _opKey(scope, opId);
    final previous = _inFlightOpWrites[key];
    late final Future<T> current;
    current = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          // Prior action failures must not block subsequent queued operations.
        }
      }
      return await action();
    }();
    final tracked = current.then<void>((_) {}, onError: (_, _) {});
    _inFlightOpWrites[key] = tracked;
    tracked.whenComplete(() {
      if (identical(_inFlightOpWrites[key], tracked)) {
        _inFlightOpWrites.remove(key);
      }
    });
    return current;
  }

  Future<void> _awaitInFlightOpWrite(String scope, String opId) async {
    final key = _opKey(scope, opId);
    while (true) {
      final pending = _inFlightOpWrites[key];
      if (pending == null) return;
      await pending;
    }
  }

  Future<void> _awaitInFlightScopeWrites(String scope) async {
    final prefix = '$scope\u0000';
    while (true) {
      final pending = [
        for (final entry in _inFlightOpWrites.entries)
          if (entry.key.startsWith(prefix)) entry.value,
      ];
      if (pending.isEmpty) return;
      await Future.wait(pending);
    }
  }

  /// Registers or clears the sender invoked automatically when connectivity
  /// recovers from offline to available via [RefreshCoordinator].
  ///
  /// When provided, [beforeDrain] runs before each [drainActiveScope] attempt
  /// and must return `true` before any pending mutations are dispatched.
  void configureOutboxSender(
    OfflineMutationSender? sender, {
    Future<bool> Function()? beforeDrain,
  }) {
    _outboxSender = sender;
    _beforeOutboxDrain = sender == null ? null : beforeDrain;
    if (sender != null && !_listeningToConnectivity) {
      _listeningToConnectivity = true;
      RefreshCoordinator.registerConnectivityRecoveryListener(
        _handleConnectivityRecovered,
      );
    } else if (sender == null && _listeningToConnectivity) {
      _listeningToConnectivity = false;
      RefreshCoordinator.unregisterConnectivityRecoveryListener(
        _handleConnectivityRecovered,
      );
    }
  }

  Future<void> _handleConnectivityRecovered() async {
    await drainActiveScope();
  }

  /// Drains pending mutations for the active scope when an outbox sender is configured.
  Future<int> drainActiveScope() {
    final scope = _activeScope;
    final sender = _outboxSender;
    if (scope == null || sender == null) return Future<int>.value(0);
    final existing = _inFlightActiveDrains[scope];
    if (existing != null) return existing;

    final generationAtStart = _generationFor(scope);
    final beforeDrain = _beforeOutboxDrain;
    final future = () async {
      if (beforeDrain != null) {
        final allowed = await beforeDrain();
        if (!allowed ||
            _generationFor(scope) != generationAtStart ||
            _activeScope != scope ||
            _outboxSender != sender) {
          return 0;
        }
      }
      return drainPendingMutations(scope: scope, sender: sender);
    }();
    _inFlightActiveDrains[scope] = future;
    return future.whenComplete(() {
      if (identical(_inFlightActiveDrains[scope], future)) {
        _inFlightActiveDrains.remove(scope);
      }
    });
  }

  /// Clears in-memory singleton state between tests.
  @visibleForTesting
  void resetForTesting() {
    configureOutboxSender(null);
    _initFuture = null;
    _initialized = false;
    _pathProviderUnavailable = false;
    _activeScope = null;
    _inFlightDrains.clear();
    _inFlightActiveDrains.clear();
    _scopeGeneration.clear();
    _opRevision.clear();
    _scopeReplaceSeq.clear();
    _inFlightOpWrites.clear();
  }

  /// Ensures the encrypted SQLite store is open and unlocked on native hosts.
  ///
  /// Returns `false` cleanly on Web or when native initialization fails.
  Future<bool> ensureInitializedForScope(
    String scope, {
    bool setActive = true,
  }) {
    final trimmedScope = scope.trim();
    if (trimmedScope.isEmpty) return Future<bool>.value(false);
    if (kIsWeb ||
        _isUnconfiguredTestHost ||
        _pathProviderUnavailable ||
        !_bridge.isOfflineStoreAvailable) {
      return Future<bool>.value(false);
    }
    final generationAtStart = _generationFor(trimmedScope);
    if (_initialized) {
      if (setActive && _generationFor(trimmedScope) == generationAtStart) {
        _activeScope = trimmedScope;
      }
      return Future<bool>.value(true);
    }
    final existing = _initFuture;
    if (existing != null) {
      return existing.then((ok) {
        if (ok &&
            setActive &&
            _generationFor(trimmedScope) == generationAtStart) {
          _activeScope = trimmedScope;
        }
        return ok;
      });
    }
    final future = _initialize(
      trimmedScope,
      generationAtStart,
      setActive: setActive,
    );
    _initFuture = future.whenComplete(() {
      _initFuture = null;
    });
    return _initFuture!;
  }

  static bool _isUnreadableDbError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('invalid_encryption_key_or_corrupt_db') ||
        message.contains('file is not a database') ||
        message.contains('sqlite_prepare_failed:26');
  }

  Future<bool> _initialize(
    String scope,
    int generationAtStart, {
    bool setActive = true,
  }) async {
    try {
      final dbPath = await _resolveDbPath();
      final hexKey = await _loadOrCreateHexKey();
      try {
        await _bridge.initOfflineStore(
          dbPath: dbPath,
          hexKey: hexKey,
          accountScope: scope,
        );
      } catch (openError) {
        if (!_isUnreadableDbError(openError)) rethrow;
        // Keystore loss/corruption left an unreadable cache DB behind; delete
        // the cache DB + WAL/SHM sidecars, rotate the key, and re-init once.
        final resetter = _dbResetter ?? deleteOfflineStoreFiles;
        await resetter(dbPath);
        final freshKey = await _generateAndStoreHexKey();
        await _bridge.initOfflineStore(
          dbPath: dbPath,
          hexKey: freshKey,
          accountScope: scope,
        );
      }
      _initialized = true;
      if (setActive && _generationFor(scope) == generationAtStart) {
        _activeScope = scope;
      }
      return true;
    } on MissingPluginException {
      if (_dbPathResolver == null) {
        _pathProviderUnavailable = true;
      }
      return false;
    } catch (error, stack) {
      reportAppError(error, source: 'Offline store init', stackTrace: stack);
      return false;
    }
  }

  Future<String> _loadOrCreateHexKey() async {
    final existing = await _storage.read(key: encryptionKeySlot);
    if (existing != null && _hexKeyPattern.hasMatch(existing)) {
      return existing.toLowerCase();
    }
    return _generateAndStoreHexKey();
  }

  Future<String> _generateAndStoreHexKey() async {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final generated = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    await _storage.write(key: encryptionKeySlot, value: generated);
    return generated;
  }

  Future<String> _resolveDbPath() async {
    final resolver = _dbPathResolver;
    if (resolver != null) return resolver();
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/hostel_offline_store_v1.db';
  }

  /// Atomically upserts searchable snapshot records scoped strictly to [scope].
  Future<int> upsertSnapshot({
    required String scope,
    required String collection,
    required List<({String id, String searchText, Object? payload})> rows,
  }) async {
    if (rows.isEmpty) return 0;
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return 0;

    final nowMs = _clock().millisecondsSinceEpoch;
    final typedRows = [
      for (final row in rows)
        OfflineRecordInput(
          id: row.id,
          searchText: row.searchText,
          payloadJson: jsonEncode(row.payload),
          updatedAtMs: nowMs,
        ),
    ];
    try {
      return await _bridge.upsertOfflineRecordsTyped(
        scope: scope,
        collection: collection,
        rows: typedRows,
      );
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline snapshot upsert',
        stackTrace: stack,
      );
      return 0;
    }
  }

  /// Searches cached snapshot records via FTS5 prefix match within [scope].
  Future<List<OfflineSearchHit>> searchSnapshot({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return const [];

    try {
      final rawHits = await _bridge.searchOfflineRecordsTyped(
        scope: scope,
        collection: collection,
        query: query,
        limit: limit,
      );
      if (_generationFor(scope) != generationAtStart) return const [];
      return [
        for (final hit in rawHits)
          OfflineSearchHit(
            id: hit.id,
            payloadJson: hit.payloadJson,
            updatedAtMs: hit.updatedAtMs,
          ),
      ];
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline snapshot search',
        stackTrace: stack,
      );
      return const [];
    }
  }

  /// Reads a single cached snapshot record by exact `(scope, collection, id)` key.
  Future<OfflineSearchHit?> readExactSnapshot({
    required String scope,
    required String collection,
    required String id,
  }) async {
    if (id.trim().isEmpty || collection.trim().isEmpty) return null;
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return null;

    try {
      final hit = await _bridge.getOfflineRecordExact(
        scope: scope,
        collection: collection,
        recordId: id,
      );
      if (_generationFor(scope) != generationAtStart || hit == null) {
        return null;
      }
      return OfflineSearchHit(
        id: hit.id,
        payloadJson: hit.payloadJson,
        updatedAtMs: hit.updatedAtMs,
      );
    } catch (error, stack) {
      reportAppError(error, source: 'Offline snapshot read', stackTrace: stack);
      return null;
    }
  }

  /// Deletes a single cached snapshot record scoped strictly to `(scope, collection, id)`.
  Future<void> deleteSnapshotRecord({
    required String scope,
    required String collection,
    required String id,
  }) async {
    if (id.trim().isEmpty || collection.trim().isEmpty) return;
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return;

    try {
      await _bridge.deleteOfflineRecord(
        scope: scope,
        collection: collection,
        recordId: id,
      );
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline snapshot delete',
        stackTrace: stack,
      );
    }
  }

  /// Enqueues an idempotent offline mutation keyed by `(scope, opId)`.
  ///
  /// When [replace] is `true`, any existing pending mutation with the same
  /// `(scope, opId)` is atomically overwritten with `attempts` reset to `0`,
  /// and an in-flight drain of the prior payload will not acknowledge away the
  /// replacement.
  Future<bool> enqueueMutation({
    required String scope,
    required String opId,
    required String opType,
    required Object? payload,
    bool replace = false,
  }) async {
    final generationAtStart = _generationFor(scope);
    final String payloadJson;
    try {
      payloadJson = jsonEncode(payload);
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline mutation enqueue',
        stackTrace: stack,
      );
      return false;
    }
    if (replace) {
      _bumpOpRevision(scope, opId);
    }
    final createdAtMs = _clock().millisecondsSinceEpoch;
    return _serializeOpAction(scope, opId, () async {
      if (_generationFor(scope) != generationAtStart) return false;
      final ready = await ensureInitializedForScope(scope);
      if (!ready || _generationFor(scope) != generationAtStart) return false;

      try {
        if (replace) {
          await _bridge.replaceOfflineMutation(
            scope: scope,
            opId: opId,
            opType: opType,
            payloadJson: payloadJson,
            createdAtMs: createdAtMs,
          );
        } else {
          await _bridge.enqueueOfflineMutation(
            scope: scope,
            opId: opId,
            opType: opType,
            payloadJson: payloadJson,
            createdAtMs: createdAtMs,
          );
        }
        return true;
      } catch (error, stack) {
        reportAppError(
          error,
          source: 'Offline mutation enqueue',
          stackTrace: stack,
        );
        return false;
      }
    });
  }

  /// Drains pending FIFO mutations for [scope], deduplicating concurrent drains.
  ///
  /// Only operations confirmed with `true` by [sender] are acknowledged.
  Future<int> drainPendingMutations({
    required String scope,
    required OfflineMutationSender sender,
    int batchSize = 50,
  }) {
    final existing = _inFlightDrains[scope];
    if (existing != null) return existing;

    final future = _drainScope(
      scope: scope,
      sender: sender,
      batchSize: batchSize.clamp(1, 200),
    );
    _inFlightDrains[scope] = future;
    return future.whenComplete(() {
      if (identical(_inFlightDrains[scope], future)) {
        _inFlightDrains.remove(scope);
      }
    });
  }

  Future<int> _drainScope({
    required String scope,
    required OfflineMutationSender sender,
    required int batchSize,
  }) async {
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return 0;

    final attemptedRevisions = <String, int>{};
    var ackedCount = 0;

    while (_generationFor(scope) == generationAtStart) {
      final replaceSeqAtStart = _scopeReplaceSeq[scope] ?? 0;
      List<PendingSyncMutation> batch;
      try {
        final raw = await _bridge.peekOfflineMutations(
          scope: scope,
          limit: batchSize,
        );
        batch = _parsePendingMutations(raw);
      } catch (error, stack) {
        reportAppError(
          error,
          source: 'Offline mutation peek',
          stackTrace: stack,
        );
        break;
      }

      if ((_scopeGeneration[scope] ?? 0) != generationAtStart) break;
      final pending = batch
          .where(
            (item) =>
                attemptedRevisions[item.opId] !=
                _opRevisionFor(scope, item.opId),
          )
          .toList(growable: false);
      if (pending.isEmpty) break;

      var progressed = false;
      var superseded = false;
      for (final mutation in pending) {
        if ((_scopeGeneration[scope] ?? 0) != generationAtStart) break;
        final revAtStart = _opRevisionFor(scope, mutation.opId);
        attemptedRevisions[mutation.opId] = revAtStart;
        bool succeeded = false;
        try {
          succeeded = await sender(mutation);
        } catch (error, stack) {
          reportAppError(
            error,
            source: 'Offline mutation send',
            stackTrace: stack,
          );
          succeeded = false;
        }
        if (!succeeded) continue;
        if ((_scopeGeneration[scope] ?? 0) != generationAtStart) break;

        if (_opRevisionFor(scope, mutation.opId) != revAtStart) {
          await _awaitInFlightOpWrite(scope, mutation.opId);
          attemptedRevisions.remove(mutation.opId);
          progressed = true;
          superseded = true;
          continue;
        }

        try {
          final acked = await _serializeOpAction(
            scope,
            mutation.opId,
            () async {
              if ((_scopeGeneration[scope] ?? 0) != generationAtStart) {
                return false;
              }
              if (_opRevisionFor(scope, mutation.opId) != revAtStart) {
                return false;
              }
              await _bridge.ackOfflineMutation(
                scope: scope,
                opId: mutation.opId,
              );
              return true;
            },
          );
          if ((_scopeGeneration[scope] ?? 0) != generationAtStart) break;
          if (acked) {
            attemptedRevisions.remove(mutation.opId);
            ackedCount++;
            progressed = true;
          }
          if (_opRevisionFor(scope, mutation.opId) != revAtStart) {
            await _awaitInFlightOpWrite(scope, mutation.opId);
            attemptedRevisions.remove(mutation.opId);
            progressed = true;
            superseded = true;
          }
        } catch (error, stack) {
          reportAppError(
            error,
            source: 'Offline mutation ack',
            stackTrace: stack,
          );
        }
      }

      if (progressed && (_scopeReplaceSeq[scope] ?? 0) != replaceSeqAtStart) {
        await _awaitInFlightScopeWrites(scope);
        superseded = true;
      }

      if (!progressed || (batch.length < batchSize && !superseded)) break;
    }

    return ackedCount;
  }

  List<PendingSyncMutation> _parsePendingMutations(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final items = <PendingSyncMutation>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final opId = entry['op_id'];
      final opType = entry['op_type'];
      final payloadJson = entry['payload_json'];
      final createdAtMs = entry['created_at_ms'];
      final attempts = entry['attempts'];
      if (opId is String &&
          opType is String &&
          payloadJson is String &&
          createdAtMs is int &&
          attempts is int) {
        items.add(
          PendingSyncMutation(
            opId: opId,
            opType: opType,
            payloadJson: payloadJson,
            createdAtMs: createdAtMs,
            attempts: attempts,
          ),
        );
      }
    }
    return items;
  }

  /// Wipes all cached rows, FTS5 entries, and queued mutations for [scope].
  Future<void> wipeScope(String scope) async {
    final trimmedScope = scope.trim();
    if (trimmedScope.isEmpty) return;
    _bumpGeneration(trimmedScope);
    final generationAtStart = _generationFor(trimmedScope);
    if (_activeScope == trimmedScope) {
      _activeScope = null;
    }
    final pendingInit = _initFuture;
    if (pendingInit != null) {
      await pendingInit;
    }
    if (kIsWeb || !isSupportedForScope(trimmedScope)) return;
    if (!_initialized) {
      final existing = _initFuture;
      final initTask =
          existing ??
          (_initFuture =
              _initialize(
                trimmedScope,
                generationAtStart,
                setActive: false,
              ).whenComplete(() {
                _initFuture = null;
              }));
      final ready = await initTask;
      if (!ready || !_initialized) return;
    }
    try {
      await _bridge.wipeOfflineScope(scope: trimmedScope);
    } catch (error, stack) {
      reportAppError(error, source: 'Offline scope wipe', stackTrace: stack);
    }
  }

  /// Best-effort wipe hook for sign-out cleanup that ensures persisted
  /// SQLCipher scope data is wiped without activating the target scope.
  Future<void> wipeScopeIfInitialized(String scope) => wipeScope(scope);
}
