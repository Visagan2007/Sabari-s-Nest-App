import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/app_error_handler.dart';
import 'offline_sync_service.dart';

/// Best-effort snapshots of successful resident reads. Each feature uses the
/// encrypted SQLCipher store on native platforms when available, falling back
/// to secure storage on unavailable hosts or an in-memory slot on the web.
class StudentReadCache {
  StudentReadCache({
    DateTime Function()? clock,
    FlutterSecureStorage? storage,
    this.storageTimeout = const Duration(seconds: 2),
    Future<void> Function(String scope)? onClearScope,
    @visibleForTesting OfflineSyncService? offlineSync,
  }) : _clock = clock ?? DateTime.now,
       _storage = storage ?? defaultStorage,
       _offlineSync = offlineSync ?? OfflineSyncService.instance,
       _onClearScope =
           onClearScope ??
           (offlineSync ?? OfflineSyncService.instance).wipeScopeIfInitialized;

  static final instance = StudentReadCache();
  static const requestTimeout = Duration(seconds: 8);
  static const _maxBytes = 64 * 1024;
  static const _offlineCollection = 'student_read_cache';
  static const _keys = [
    'account-route',
    'home.meals',
    'room',
    'tickets',
    'payments',
  ];
  static const defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(storageNamespace: 'student_read_cache'),
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  final DateTime Function() _clock;
  final FlutterSecureStorage _storage;
  final Duration storageTimeout;
  final OfflineSyncService _offlineSync;
  final Future<void> Function(String scope) _onClearScope;
  final _memory = <String, String>{};
  final _writes = <String, Future<void>>{};

  /// Partitions local data by project, account, and sign-in. Token rotation
  /// keeps the same partition. This value confers no server authorization.
  static String? scopeFor(Session? session) {
    if (session == null) return null;
    try {
      final claims = decodeJwt(session.accessToken).payload;
      final iss = claims.iss;
      final sub = claims.sub;
      final sessionId = claims.claims['session_id'];
      if (iss == null ||
          iss.trim().isEmpty ||
          sub == null ||
          sub.trim().isEmpty ||
          sub != session.user.id ||
          sessionId is! String ||
          sessionId.trim().isEmpty) {
        return null;
      }
      return jsonEncode([iss, sub, sessionId]);
    } on AuthException {
      return null;
    }
  }

  Future<bool> _useOfflineStore(String scope, {bool setActive = true}) async {
    if (kIsWeb || !_offlineSync.isSupportedForScope(scope)) {
      return false;
    }
    return _offlineSync.ensureInitializedForScope(scope, setActive: setActive);
  }

  Future<T?> read<T>(
    String scope,
    String key,
    T Function(Object?) decode, {
    Duration maxAge = const Duration(days: 7),
  }) async {
    final slot = _slot(key);
    final readLimit = storageTimeout < const Duration(seconds: 1)
        ? storageTimeout
        : const Duration(seconds: 1);
    var timedOut = false;
    try {
      final previous = _writes[slot] ?? Future<void>.value();
      late final Future<Object?> queued;
      queued = previous.then((_) async {
        if (timedOut) return null;
        if (await _useOfflineStore(scope).timeout(readLimit)) {
          final hit = await _offlineSync
              .readExactSnapshot(
                scope: scope,
                collection: _offlineCollection,
                id: key,
              )
              .timeout(readLimit);
          return hit?.tryDecodePayload();
        }
        final raw = await _readSlot(slot).timeout(readLimit);
        return raw == null ? null : jsonDecode(raw);
      });
      final marker = queued.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      );
      _writes[slot] = marker;
      unawaited(
        marker.whenComplete(() {
          if (identical(_writes[slot], marker)) _writes.remove(slot);
        }),
      );
      final entry = await queued.timeout(
        readLimit,
        onTimeout: () {
          timedOut = true;
          throw TimeoutException(
            'Saved resident data read timed out',
            readLimit,
          );
        },
      );
      if (entry is! Map || entry['scope'] != scope) return null;
      final saved = entry['savedAt'];
      if (saved is! int) return null;
      final age = _clock().millisecondsSinceEpoch - saved;
      if (age < 0 || age >= maxAge.inMilliseconds) return null;
      return decode(entry['data']);
    } catch (error) {
      timedOut = true;
      reportAppError(error, source: 'Saved resident data read');
      return null;
    }
  }

  Future<void> write(String scope, String key, Object? json) {
    final slot = _slot(key);
    return _mutate(slot, () async {
      final payloadMap = {
        'scope': scope,
        'savedAt': _clock().millisecondsSinceEpoch,
        'data': json,
      };
      if (await _useOfflineStore(scope)) {
        await _offlineSync.upsertSnapshot(
          scope: scope,
          collection: _offlineCollection,
          rows: [(id: key, searchText: key, payload: payloadMap)],
        );
        return;
      }
      final entry = jsonEncode(payloadMap);
      if (utf8.encode(entry).length > _maxBytes) {
        // Keep the previous bounded snapshot for this scope.
        return;
      }
      if (kIsWeb) {
        _memory[slot] = entry;
      } else {
        await _storage.write(key: slot, value: entry);
      }
    });
  }

  Future<void> remove(String scope, String key) {
    final slot = _slot(key);
    return _mutate(slot, () async {
      final useOffline = await _useOfflineStore(scope);
      if (useOffline) {
        await _offlineSync.deleteSnapshotRecord(
          scope: scope,
          collection: _offlineCollection,
          id: key,
        );
      }
      await _removeLegacySlot(scope, slot, ignoreMissingPlugin: useOffline);
    });
  }

  Future<void> clearScope(String scope) async {
    final slots = [for (final key in _keys) _slot(key)];
    final priorFutures = [
      for (final slot in slots) _writes[slot] ?? Future<void>.value(),
    ];
    final gate = Completer<void>();
    for (final slot in slots) {
      _writes[slot] = gate.future;
    }
    try {
      await Future.wait(priorFutures);
      final useOffline = await _useOfflineStore(
        scope,
        setActive: false,
      ).timeout(storageTimeout);
      await Future.wait([
        for (final key in _keys)
          () async {
            try {
              if (useOffline) {
                await _offlineSync.deleteSnapshotRecord(
                  scope: scope,
                  collection: _offlineCollection,
                  id: key,
                );
              }
              await _removeLegacySlot(
                scope,
                _slot(key),
                ignoreMissingPlugin: useOffline,
              );
            } catch (error) {
              reportAppError(error, source: 'Saved resident data update');
            }
          }().timeout(
            storageTimeout,
            onTimeout: () {
              reportAppError(
                TimeoutException(
                  'Saved resident data clear timed out',
                  storageTimeout,
                ),
                source: 'Saved resident data update',
              );
            },
          ),
      ]);
      try {
        await _onClearScope(scope);
      } catch (error) {
        reportAppError(error, source: 'Offline cache scope wipe');
      }
    } catch (error) {
      reportAppError(error, source: 'Saved resident data update');
    } finally {
      for (final slot in slots) {
        if (identical(_writes[slot], gate.future)) {
          unawaited(_writes.remove(slot));
        }
      }
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }

  Future<void> _removeLegacySlot(
    String scope,
    String slot, {
    required bool ignoreMissingPlugin,
  }) async {
    final String? raw;
    try {
      raw = await _readSlot(slot);
    } on MissingPluginException {
      if (ignoreMissingPlugin) return;
      rethrow;
    }
    if (raw == null) return;
    var shouldDelete = false;
    try {
      final entry = jsonDecode(raw);
      if (entry is! Map || entry['scope'] is! String) {
        shouldDelete = true;
      } else if (entry['scope'] == scope) {
        shouldDelete = true;
      }
    } on FormatException {
      shouldDelete = true;
    }
    if (!shouldDelete) return;
    if (kIsWeb) {
      _memory.remove(slot);
    } else {
      try {
        await _storage.delete(key: slot);
      } on MissingPluginException {
        if (!ignoreMissingPlugin) rethrow;
      }
    }
  }

  static String _slot(String key) {
    if (!_keys.contains(key)) throw ArgumentError.value(key, 'key');
    return 'hostel_admin-resident-read-v1-$key';
  }

  Future<String?> _readSlot(String slot) async =>
      kIsWeb ? _memory[slot] : _storage.read(key: slot);

  Future<void> _mutate(String slot, Future<void> Function() operation) {
    final previous = _writes[slot] ?? Future<void>.value();
    final next = previous.then((_) async {
      try {
        await operation().timeout(storageTimeout);
      } catch (error) {
        reportAppError(error, source: 'Saved resident data update');
      }
    });
    _writes[slot] = next;
    return next.whenComplete(() {
      if (identical(_writes[slot], next)) _writes.remove(slot);
    });
  }
}
