import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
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
  String? _activeScope;
  OfflineMutationSender? _outboxSender;
  bool _listeningToConnectivity = false;
  final Map<String, Future<int>> _inFlightDrains = {};
  final Map<String, int> _scopeGeneration = {};

  HostelRustApi get _bridge => _bridgeOverride ?? HostelRustBridge.instance;

  bool get isInitialized => _initialized;
  String? get activeScope => _activeScope;

  int _generationFor(String scope) => _scopeGeneration[scope] ?? 0;

  void _bumpGeneration(String scope) {
    _scopeGeneration[scope] = _generationFor(scope) + 1;
  }

  /// Registers or clears the sender invoked automatically when connectivity
  /// recovers from offline to available via [RefreshCoordinator].
  void configureOutboxSender(OfflineMutationSender? sender) {
    _outboxSender = sender;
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
    return drainPendingMutations(scope: scope, sender: sender);
  }

  /// Clears in-memory singleton state between tests.
  @visibleForTesting
  void resetForTesting() {
    configureOutboxSender(null);
    _initFuture = null;
    _initialized = false;
    _activeScope = null;
    _inFlightDrains.clear();
    _scopeGeneration.clear();
  }

  /// Ensures the encrypted SQLite store is open and unlocked on native hosts.
  ///
  /// Returns `false` cleanly on Web or when native initialization fails.
  Future<bool> ensureInitializedForScope(String scope) {
    final trimmedScope = scope.trim();
    if (trimmedScope.isEmpty) return Future<bool>.value(false);
    if (kIsWeb || !_bridge.isNativeAvailable) {
      return Future<bool>.value(false);
    }
    final generationAtStart = _generationFor(trimmedScope);
    if (_initialized) {
      if (_generationFor(trimmedScope) == generationAtStart) {
        _activeScope = trimmedScope;
      }
      return Future<bool>.value(true);
    }
    final existing = _initFuture;
    if (existing != null) {
      return existing.then((ok) {
        if (ok && _generationFor(trimmedScope) == generationAtStart) {
          _activeScope = trimmedScope;
        }
        return ok;
      });
    }
    final future = _initialize(trimmedScope, generationAtStart);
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

  Future<bool> _initialize(String scope, int generationAtStart) async {
    try {
      final hexKey = await _loadOrCreateHexKey();
      final dbPath = await _resolveDbPath();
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
      if (_generationFor(scope) == generationAtStart) {
        _activeScope = scope;
      }
      return true;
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
    final encodedRows = jsonEncode([
      for (final row in rows)
        {
          'id': row.id,
          'search_text': row.searchText,
          'payload_json': jsonEncode(row.payload),
          'updated_at_ms': nowMs,
        },
    ]);
    try {
      return await _bridge.upsertOfflineRecords(
        scope: scope,
        collection: collection,
        rowsJson: encodedRows,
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
      final raw = await _bridge.searchOfflineRecords(
        scope: scope,
        collection: collection,
        query: query,
        limit: limit,
      );
      if (_generationFor(scope) != generationAtStart) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final hits = <OfflineSearchHit>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = item['id'];
        final payloadJson = item['payload_json'];
        final updatedAtMs = item['updated_at_ms'];
        if (id is String && payloadJson is String && updatedAtMs is int) {
          hits.add(
            OfflineSearchHit(
              id: id,
              payloadJson: payloadJson,
              updatedAtMs: updatedAtMs,
            ),
          );
        }
      }
      return hits;
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline snapshot search',
        stackTrace: stack,
      );
      return const [];
    }
  }

  /// Enqueues an idempotent offline mutation keyed by `(scope, opId)`.
  Future<bool> enqueueMutation({
    required String scope,
    required String opId,
    required String opType,
    required Object? payload,
  }) async {
    final generationAtStart = _generationFor(scope);
    final ready = await ensureInitializedForScope(scope);
    if (!ready || _generationFor(scope) != generationAtStart) return false;

    try {
      await _bridge.enqueueOfflineMutation(
        scope: scope,
        opId: opId,
        opType: opType,
        payloadJson: jsonEncode(payload),
        createdAtMs: _clock().millisecondsSinceEpoch,
      );
      return true;
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Offline mutation enqueue',
        stackTrace: stack,
      );
      return false;
    }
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

    final attempted = <String>{};
    var ackedCount = 0;

    while (_generationFor(scope) == generationAtStart) {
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
          .where((item) => !attempted.contains(item.opId))
          .toList(growable: false);
      if (pending.isEmpty) break;

      var progressed = false;
      for (final mutation in pending) {
        if ((_scopeGeneration[scope] ?? 0) != generationAtStart) break;
        attempted.add(mutation.opId);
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

        try {
          await _bridge.ackOfflineMutation(scope: scope, opId: mutation.opId);
          ackedCount++;
          progressed = true;
        } catch (error, stack) {
          reportAppError(
            error,
            source: 'Offline mutation ack',
            stackTrace: stack,
          );
        }
      }

      if (!progressed || batch.length < batchSize) break;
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
    if (_activeScope == trimmedScope) {
      _activeScope = null;
    }
    final pendingInit = _initFuture;
    if (pendingInit != null) {
      await pendingInit;
    }
    if (kIsWeb || !_initialized || !_bridge.isNativeAvailable) return;
    try {
      await _bridge.wipeOfflineScope(scope: trimmedScope);
    } catch (error, stack) {
      reportAppError(error, source: 'Offline scope wipe', stackTrace: stack);
    }
  }

  /// Best-effort wipe hook for sign-out cleanup that never boots an unopened DB,
  /// while still invalidating in-flight operations and awaiting an active init.
  Future<void> wipeScopeIfInitialized(String scope) => wipeScope(scope);
}
