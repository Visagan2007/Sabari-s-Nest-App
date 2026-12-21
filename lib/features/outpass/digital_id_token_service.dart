import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/student_read_cache.dart';
import '../../core/services/time_service.dart';

/// Optional backend base URL for fetching signed resident `SN2.` digital IDs.
const hostelWorkerUrl = String.fromEnvironment('HOSTEL_WORKER_URL');

typedef _ParsedIdToken = ({String token, String kid, int exp});

/// Fetches and caches short-lived `SN2.` digital ID tokens for approved
/// residents from `GET /v1/resident/id-token` on `hostel_worker`.
///
/// Degrades gracefully to `null` when `HOSTEL_WORKER_URL` is unset or when no
/// signed-in resident session exists, and falls back to still-unexpired tokens
/// cached in [OfflineSyncService] on transient network errors.
class DigitalIdTokenService {
  DigitalIdTokenService({
    SupabaseClient? client,
    OfflineSyncService? offlineSync,
    http.Client? httpClient,
    String? workerBaseUrl,
    DateTime Function()? clock,
    Duration? timeout,
  }) : _clientOverride = client,
       _offlineSyncOverride = offlineSync,
       _httpClientOverride = httpClient,
       _workerBaseUrl = workerBaseUrl ?? hostelWorkerUrl,
       _clock = clock ?? TimeService.nowUtc,
       _timeout = timeout ?? const Duration(seconds: 8);

  static const cacheCollection = 'resident_digital_id';
  static const cacheRecordId = 'current';
  static const refreshMarginSeconds = 60;

  final SupabaseClient? _clientOverride;
  final OfflineSyncService? _offlineSyncOverride;
  final http.Client? _httpClientOverride;
  final String _workerBaseUrl;
  final DateTime Function() _clock;
  final Duration _timeout;

  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      _offlineSyncOverride ?? OfflineSyncService.instance;

  int _nowUnixS() {
    final ms = _clock().toUtc().millisecondsSinceEpoch;
    return ms >= 0 ? ms ~/ 1000 : (ms - 999) ~/ 1000;
  }

  /// Returns a valid `SN2.` digital ID token for the currently signed-in
  /// resident, or `null` if unavailable, unconfigured, or unauthorized.
  Future<String?> getTokenForCurrentResident({
    bool forceRefresh = false,
  }) async {
    final session = _client.auth.currentSession;
    final user = _client.auth.currentUser;
    if (session == null || user == null) return null;
    final accessToken = session.accessToken.trim();
    if (accessToken.isEmpty) return null;

    final scope = StudentReadCache.scopeFor(session);
    final canUseCache =
        scope != null && _offlineSync.isSupportedForScope(scope);

    _ParsedIdToken? cachedValid;
    if (canUseCache) {
      final hit = await _offlineSync.readExactSnapshot(
        scope: scope,
        collection: cacheCollection,
        id: cacheRecordId,
      );
      if (_client.auth.currentUser?.id != user.id) return null;
      final rawCached = hit?.tryDecodePayload()?['token']?.toString();
      final nowUnixS = _nowUnixS();
      cachedValid = _parseValidIdToken(
        rawCached,
        expectedSub: user.id,
        minExpExclusive: nowUnixS,
      );
      if (!forceRefresh &&
          cachedValid != null &&
          cachedValid.exp > nowUnixS + refreshMarginSeconds) {
        return cachedValid.token;
      }
    }

    final endpointUri = _resolveEndpointUri(_workerBaseUrl);
    if (endpointUri == null) {
      return cachedValid?.token;
    }

    final ownedClient = _httpClientOverride == null ? http.Client() : null;
    final httpClient = _httpClientOverride ?? ownedClient!;
    try {
      final response = await httpClient
          .get(
            endpointUri,
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Accept': 'application/json',
            },
          )
          .timeout(_timeout);

      if (_client.auth.currentUser?.id != user.id) return null;

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final parsed = _parseValidIdToken(
            decoded['token']?.toString(),
            expectedSub: user.id,
            minExpExclusive: _nowUnixS(),
          );
          if (parsed != null) {
            if (canUseCache) {
              await _offlineSync.upsertSnapshot(
                scope: scope,
                collection: cacheCollection,
                rows: [
                  (
                    id: cacheRecordId,
                    searchText: 'resident digital id',
                    payload: {
                      'token': parsed.token,
                      'kid': parsed.kid,
                      'expires_at_unix': parsed.exp,
                    },
                  ),
                ],
              );
              if (_client.auth.currentUser?.id != user.id) return null;
            }
            return parsed.token;
          }
        }
        reportAppError(
          const FormatException('Invalid resident digital ID response'),
          source: 'resident.digital_id_token',
        );
        return cachedValid?.token;
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        if (canUseCache) {
          await _offlineSync.deleteSnapshotRecord(
            scope: scope,
            collection: cacheCollection,
            id: cacheRecordId,
          );
        }
        return null;
      }

      reportAppError(
        StateError('digital_id_http_${response.statusCode}'),
        source: 'resident.digital_id_token',
      );
      return cachedValid?.token;
    } catch (error, stackTrace) {
      reportAppError(
        error,
        source: 'resident.digital_id_token',
        stackTrace: stackTrace,
      );
      if (_client.auth.currentUser?.id != user.id) return null;
      return cachedValid?.token;
    } finally {
      ownedClient?.close();
    }
  }

  static Uri? _resolveEndpointUri(String rawBaseUrl) {
    final trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasAuthority || parsed.host.trim().isEmpty) {
      return null;
    }
    final scheme = parsed.scheme.toLowerCase();
    final isLocalhost = const {
      'localhost',
      '127.0.0.1',
      '::1',
    }.contains(parsed.host.toLowerCase());
    if (scheme != 'https' && !(scheme == 'http' && isLocalhost)) {
      return null;
    }
    final normalizedPath = parsed.path.endsWith('/')
        ? '${parsed.path}v1/resident/id-token'
        : '${parsed.path}/v1/resident/id-token';
    return parsed.replace(path: normalizedPath, query: null, fragment: null);
  }

  static _ParsedIdToken? _parseValidIdToken(
    String? rawToken, {
    required String expectedSub,
    required int minExpExclusive,
  }) {
    final token = rawToken?.trim() ?? '';
    if (token.isEmpty ||
        token.length > maxSignedQrTokenBytes ||
        !token.startsWith('SN2.')) {
      return null;
    }
    final segments = token.substring(4).split('.');
    if (segments.length != 2 || segments[0].isEmpty || segments[1].isEmpty) {
      return null;
    }
    try {
      final payloadBytes = base64Url.decode(base64Url.normalize(segments[0]));
      final payload = jsonDecode(utf8.decode(payloadBytes));
      if (payload is! Map) return null;
      if (payload['v'] != 2 || payload['kind'] != 'id') return null;
      if (payload['sub']?.toString() != expectedSub) return null;

      final kid = payload['kid']?.toString().trim() ?? '';
      if (kid.isEmpty) return null;

      final rawExp = payload['exp'];
      if (rawExp is! int && rawExp is! num) return null;
      final exp = (rawExp as num).toInt();
      if (exp <= minExpExclusive) return null;

      final rawNbf = payload['nbf'];
      if (rawNbf is num && exp < rawNbf.toInt()) return null;

      return (token: token, kid: kid, exp: exp);
    } catch (_) {
      return null;
    }
  }
}
