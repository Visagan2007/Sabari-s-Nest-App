import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/student_read_cache.dart';
import '../../core/services/time_service.dart';

/// Shared UI-consumable verifier for offline `SN2.` outpass and digital ID tokens.
///
/// Wraps [HostelRustApi.verifySignedQr] with an in-memory revocation list,
/// `public.signing_keys` syncing/offline caching, and safe handling of legacy
/// unsigned tokens and Web (`native_unavailable`).
class OutpassVerifierService {
  OutpassVerifierService({
    List<QrPublicKeyEntry> trustedKeys = const [],
    Iterable<String> initialRevokedIds = const [],
    HostelRustApi? api,
    DateTime Function()? clock,
  }) : _pinnedKeys = _normalizeKeys(trustedKeys),
       _trustedKeys = _normalizeKeys(trustedKeys),
       _revokedIds = initialRevokedIds
           .map((id) => id.trim())
           .where((id) => id.isNotEmpty)
           .toSet(),
       _apiOverride = api,
       _clock = clock ?? TimeService.nowUtc;

  static const signingKeysCollection = 'signing_keys';
  static const signingKeysRecordId = 'active_ed25519_keys';
  static const signingKeysSearchQuery = 'ed25519';
  static const requestTimeout = Duration(seconds: 8);

  final List<QrPublicKeyEntry> _pinnedKeys;
  List<QrPublicKeyEntry> _trustedKeys;
  final Set<String> _revokedIds;
  final HostelRustApi? _apiOverride;
  final DateTime Function() _clock;

  HostelRustApi get _api => _apiOverride ?? HostelRustBridge.instance;

  /// Snapshot of currently trusted Ed25519 public keys.
  List<QrPublicKeyEntry> get trustedKeys => _trustedKeys;

  /// Snapshot of currently revoked `pass_id` and resident `sub` identifiers.
  Set<String> get revokedIds => Set<String>.unmodifiable(_revokedIds);

  /// Replaces the active trusted key ring with normalized, deduplicated [keys].
  void replaceTrustedKeys(Iterable<QrPublicKeyEntry> keys) {
    _trustedKeys = _normalizeKeys(keys);
  }

  /// Hydrates cached Ed25519 keys from [offlineSync] for [scope] without network access.
  Future<void> loadCachedKeys({
    OfflineSyncService? offlineSync,
    required String? scope,
  }) async {
    final trimmedScope = scope?.trim();
    if (trimmedScope == null || trimmedScope.isEmpty) return;
    final store = offlineSync ?? OfflineSyncService.instance;
    final cached = await _readCachedKeys(store, trimmedScope);
    if (cached.isNotEmpty) {
      _trustedKeys = _mergeKeys(_pinnedKeys, cached);
    }
  }

  /// Restores cached keys for the current session scope (when signed in), fetches
  /// active Ed25519 keys from `public.signing_keys`, updates [trustedKeys], and
  /// refreshes the scoped offline cache.
  ///
  /// Results are discarded if the session scope changes across awaits.
  Future<List<QrPublicKeyEntry>> syncTrustedKeys({
    required SupabaseClient client,
    OfflineSyncService? offlineSync,
    Iterable<QrPublicKeyEntry>? pinnedKeys,
  }) async {
    final effectivePinned = pinnedKeys == null
        ? _pinnedKeys
        : _normalizeKeys(pinnedKeys);
    final scope = StudentReadCache.scopeFor(client.auth.currentSession);
    final store = offlineSync ?? OfflineSyncService.instance;

    if (scope != null) {
      final cached = await _readCachedKeys(store, scope);
      if (StudentReadCache.scopeFor(client.auth.currentSession) != scope) {
        return trustedKeys;
      }
      if (cached.isNotEmpty) {
        _trustedKeys = _mergeKeys(effectivePinned, cached);
      }
    }

    try {
      final response = await client
          .from('signing_keys')
          .select('kid, public_key_b64')
          .eq('algorithm', 'ed25519')
          .eq('is_active', true)
          .limit(100)
          .timeout(requestTimeout);
      if (StudentReadCache.scopeFor(client.auth.currentSession) != scope) {
        return trustedKeys;
      }

      final remoteKeys = _parseKeyRows(response);
      _trustedKeys = _mergeKeys(effectivePinned, remoteKeys);

      if (scope != null) {
        try {
          await store.upsertSnapshot(
            scope: scope,
            collection: signingKeysCollection,
            rows: [
              (
                id: signingKeysRecordId,
                searchText: '$signingKeysSearchQuery $signingKeysRecordId',
                payload: {
                  'keys': [
                    for (final key in remoteKeys)
                      {'kid': key.kid, 'public_key_b64': key.publicKeyB64},
                  ],
                },
              ),
            ],
          );
        } catch (error, stack) {
          reportAppError(
            error,
            source: 'Signing keys cache write',
            stackTrace: stack,
          );
        }
      }
    } catch (error, stack) {
      reportAppError(error, source: 'Signing keys sync', stackTrace: stack);
    }

    return trustedKeys;
  }

  Future<List<QrPublicKeyEntry>> _readCachedKeys(
    OfflineSyncService store,
    String scope,
  ) async {
    try {
      final hits = await store.searchSnapshot(
        scope: scope,
        collection: signingKeysCollection,
        query: signingKeysSearchQuery,
        limit: 1,
      );
      for (final hit in hits) {
        if (hit.id != signingKeysRecordId) continue;
        final decoded = jsonDecode(hit.payloadJson);
        if (decoded is Map) {
          return _parseKeyRows(decoded['keys']);
        }
      }
      return const [];
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Signing keys cache read',
        stackTrace: stack,
      );
      return const [];
    }
  }

  static List<QrPublicKeyEntry> _parseKeyRows(Object? raw) {
    if (raw is! List) return const [];
    final parsed = <QrPublicKeyEntry>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final kid = item['kid'];
      final pub = item['public_key_b64'];
      if (kid is String && pub is String) {
        parsed.add(QrPublicKeyEntry(kid: kid, publicKeyB64: pub));
      }
    }
    return _normalizeKeys(parsed);
  }

  static List<QrPublicKeyEntry> _normalizeKeys(
    Iterable<QrPublicKeyEntry> keys,
  ) {
    final byKid = <String, QrPublicKeyEntry>{};
    for (final key in keys) {
      final kid = key.kid.trim();
      final pub = key.publicKeyB64.trim();
      if (kid.isEmpty || pub.isEmpty) continue;
      byKid.putIfAbsent(
        kid,
        () => QrPublicKeyEntry(kid: kid, publicKeyB64: pub),
      );
    }
    return List<QrPublicKeyEntry>.unmodifiable(byKid.values);
  }

  static List<QrPublicKeyEntry> _mergeKeys(
    Iterable<QrPublicKeyEntry> pinned,
    Iterable<QrPublicKeyEntry> other,
  ) {
    return _normalizeKeys([...pinned, ...other]);
  }

  /// Replaces the local revocation list with [ids].
  void replaceRevokedIds(Iterable<String> ids) {
    _revokedIds
      ..clear()
      ..addAll(ids.map((id) => id.trim()).where((id) => id.isNotEmpty));
  }

  /// Adds a single `pass_id` or resident `sub` identifier to the revocation list.
  void revokeId(String id) {
    final trimmed = id.trim();
    if (trimmed.isNotEmpty) {
      _revokedIds.add(trimmed);
    }
  }

  static int _unixSeconds(DateTime timestamp) {
    final ms = timestamp.toUtc().millisecondsSinceEpoch;
    return ms >= 0 ? ms ~/ 1000 : (ms - 999) ~/ 1000;
  }

  /// Verifies [token] offline against [_trustedKeys] and [_revokedIds].
  Future<QrVerificationOutcome> verifyToken(
    String token, {
    int maxSkewS = 60,
    DateTime? now,
  }) async {
    QrVerificationOutcome unavailableFallback() {
      if (token.trim().isEmpty || token.length > maxSignedQrTokenBytes) {
        return const QrVerificationOutcome(valid: false, reason: 'malformed');
      }
      if (!token.startsWith('SN2.')) {
        return const QrVerificationOutcome(
          valid: false,
          reason: 'legacy_unsigned',
        );
      }
      return const QrVerificationOutcome(
        valid: false,
        reason: 'native_unavailable',
      );
    }

    if (!await _api.ensureComputeAvailable()) {
      return unavailableFallback();
    }

    final QrVerificationOutcome outcome;
    try {
      outcome = await _api.verifySignedQr(
        token: token,
        keys: _trustedKeys,
        revokedIds: _revokedIds.toList(growable: false),
        nowUnixS: _unixSeconds(now ?? _clock()),
        maxSkewS: maxSkewS,
      );
    } catch (error, stack) {
      reportAppError(
        error,
        source: 'Outpass QR verification',
        stackTrace: stack,
      );
      return unavailableFallback();
    }

    if (!outcome.valid && outcome.reason == 'native_unavailable') {
      return unavailableFallback();
    }

    return outcome;
  }
}
