import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/features/outpass/digital_id_token_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _makeSessionJwt({
  required String iss,
  required String sub,
  required String sessionId,
}) {
  String b64(Map<String, Object?> data) =>
      base64UrlEncode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'iss': iss, 'sub': sub, 'session_id': sessionId, 'exp': 4102444800})}.sig';
}

String _makeSn2Token({
  required String kind,
  required String sub,
  required int nbf,
  required int exp,
  String kid = 'k-test-1',
}) {
  final payload = base64UrlEncode(
    utf8.encode(
      jsonEncode({
        'v': 2,
        'kind': kind,
        'sub': sub,
        'kid': kid,
        'nbf': nbf,
        'exp': exp,
      }),
    ),
  ).replaceAll('=', '');
  return 'SN2.$payload.mocksignature';
}

class _InMemoryStorage extends FlutterSecureStorage {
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

class _FakeDigitalIdOfflineSync extends OfflineSyncService {
  _FakeDigitalIdOfflineSync() : super(storage: _InMemoryStorage());

  final Map<String, Map<String, String>> _store = {};
  bool supported = true;

  String _key(String scope, String collection, String id) =>
      '$scope\u0000$collection\u0000$id';

  @override
  bool isSupportedForScope(String scope) =>
      supported && scope.trim().isNotEmpty;

  @override
  Future<OfflineSearchHit?> readExactSnapshot({
    required String scope,
    required String collection,
    required String id,
  }) async {
    if (!isSupportedForScope(scope)) return null;
    final raw = _store[_key(scope, collection, id)];
    if (raw == null) return null;
    return OfflineSearchHit(
      id: id,
      payloadJson: raw['payload_json']!,
      updatedAtMs: int.parse(raw['updated_at_ms']!),
    );
  }

  @override
  Future<int> upsertSnapshot({
    required String scope,
    required String collection,
    required List<({String id, String searchText, Object? payload})> rows,
  }) async {
    if (!isSupportedForScope(scope)) return 0;
    for (final row in rows) {
      _store[_key(scope, collection, row.id)] = {
        'payload_json': jsonEncode(row.payload),
        'updated_at_ms': '1760000000000',
      };
    }
    return rows.length;
  }

  @override
  Future<void> deleteSnapshotRecord({
    required String scope,
    required String collection,
    required String id,
  }) async {
    _store.remove(_key(scope, collection, id));
  }
}

void main() {
  const userId = '11111111-1111-1111-1111-111111111111';
  const sessionId = 'sess-1';
  final nowUtc = DateTime.fromMillisecondsSinceEpoch(
    1760000000 * 1000,
    isUtc: true,
  );
  const nowUnix = 1760000000;

  Future<SupabaseClient> createSignedInClient({
    String uid = userId,
    String? accessToken,
  }) async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      httpClient: MockClient((req) async => http.Response('{}', 200)),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token':
            accessToken ??
            _makeSessionJwt(
              iss: 'https://example.supabase.co/auth/v1',
              sub: uid,
              sessionId: sessionId,
            ),
        'token_type': 'bearer',
        'user': {'id': uid},
      }),
    );
    return client;
  }

  tearDown(() => HostelRustBridge.overrideForTesting(null));

  test('returns null safely without HTTP when HOSTEL_WORKER_URL is unset or no session', () async {
    var httpCalls = 0;
    final mockHttp = MockClient((req) async {
      httpCalls++;
      return http.Response('{}', 500);
    });
    final offlineSync = _FakeDigitalIdOfflineSync();
    final client = await createSignedInClient();
    addTearDown(() async {
      await client.dispose();
      mockHttp.close();
    });

    final serviceUnset = DigitalIdTokenService(
      client: client,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: '',
      clock: () => nowUtc,
    );
    expect(await serviceUnset.getTokenForCurrentResident(), isNull);
    expect(httpCalls, 0);

    final serviceInsecureRemote = DigitalIdTokenService(
      client: client,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: 'http://worker.example.com',
      clock: () => nowUtc,
    );
    expect(await serviceInsecureRemote.getTokenForCurrentResident(), isNull);
    expect(httpCalls, 0);

    final signedOutClient = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      httpClient: MockClient((req) async => http.Response('{}', 200)),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(signedOutClient.dispose);
    final serviceNoSession = DigitalIdTokenService(
      client: signedOutClient,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: 'https://worker.example.com',
      clock: () => nowUtc,
    );
    expect(await serviceNoSession.getTokenForCurrentResident(), isNull);
    expect(httpCalls, 0);
  });

  test('fetches SN2 id token when configured, caches it, and reuses unexpired cache without HTTP', () async {
    final freshToken = _makeSn2Token(
      kind: 'id',
      sub: userId,
      nbf: nowUnix - 10,
      exp: nowUnix + 86400,
    );
    final requests = <http.Request>[];
    final mockHttp = MockClient((req) async {
      requests.add(req);
      return http.Response(
        jsonEncode({
          'token': freshToken,
          'kid': 'k-test-1',
          'expires_at_unix': nowUnix + 86400,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final offlineSync = _FakeDigitalIdOfflineSync();
    final client = await createSignedInClient();
    addTearDown(() async {
      await client.dispose();
      mockHttp.close();
    });

    final service = DigitalIdTokenService(
      client: client,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: 'https://worker.example.com/',
      clock: () => nowUtc,
    );

    final first = await service.getTokenForCurrentResident();
    expect(first, freshToken);
    expect(requests, hasLength(1));
    expect(
      requests.single.url.toString(),
      'https://worker.example.com/v1/resident/id-token',
    );
    expect(
      requests.single.headers['Authorization'],
      'Bearer ${client.auth.currentSession!.accessToken}',
    );

    // Second call uses cached token without hitting HTTP.
    final second = await service.getTokenForCurrentResident();
    expect(second, freshToken);
    expect(requests, hasLength(1));

    // forceRefresh hits HTTP again.
    final third = await service.getTokenForCurrentResident(forceRefresh: true);
    expect(third, freshToken);
    expect(requests, hasLength(2));
  });

  test('ignores expired or wrong-sub cached token and falls back to unexpired offline token on 503', () async {
    final offlineSync = _FakeDigitalIdOfflineSync();
    final client = await createSignedInClient();
    final scope = StudentReadCache.scopeFor(client.auth.currentSession)!;

    // 1) Wrong-sub cached token must be ignored and refreshed via HTTP.
    final wrongSubToken = _makeSn2Token(
      kind: 'id',
      sub: '22222222-2222-2222-2222-222222222222',
      nbf: nowUnix - 10,
      exp: nowUnix + 86400,
    );
    await offlineSync.upsertSnapshot(
      scope: scope,
      collection: DigitalIdTokenService.cacheCollection,
      rows: [
        (
          id: DigitalIdTokenService.cacheRecordId,
          searchText: 'resident digital id',
          payload: {'token': wrongSubToken},
        ),
      ],
    );

    final validToken = _makeSn2Token(
      kind: 'id',
      sub: userId,
      nbf: nowUnix - 10,
      exp: nowUnix + 45, // Within 60s refresh margin, still unexpired offline
    );
    var return503 = false;
    var return403 = false;
    var httpCalls = 0;
    final mockHttp = MockClient((req) async {
      httpCalls++;
      if (return403) {
        return http.Response('{"error":"resident_not_approved"}', 403);
      }
      if (return503) {
        return http.Response('{"error":"unavailable"}', 503);
      }
      return http.Response(
        jsonEncode({'token': validToken, 'kid': 'k-test-1'}),
        200,
      );
    });
    addTearDown(() async {
      await client.dispose();
      mockHttp.close();
    });

    final service = DigitalIdTokenService(
      client: client,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: 'http://127.0.0.1:8080',
      clock: () => nowUtc,
    );

    expect(await service.getTokenForCurrentResident(), validToken);
    expect(httpCalls, 1);

    // 2) Since cached token has 45s left (<60s refresh margin), service tries HTTP;
    // on 503 it degrades gracefully to the still-unexpired cached token!
    return503 = true;
    expect(await service.getTokenForCurrentResident(), validToken);
    expect(httpCalls, 2);

    // 3) On explicit 403 (revoked/unapproved), cached token is cleared and null returned.
    return503 = false;
    return403 = true;
    expect(await service.getTokenForCurrentResident(), isNull);
    expect(httpCalls, 3);
    expect(
      await offlineSync.readExactSnapshot(
        scope: scope,
        collection: DigitalIdTokenService.cacheCollection,
        id: DigitalIdTokenService.cacheRecordId,
      ),
      isNull,
    );

    // 4) Expired cached token is never returned even if worker URL is unset.
    final expiredToken = _makeSn2Token(
      kind: 'id',
      sub: userId,
      nbf: nowUnix - 200,
      exp: nowUnix - 1,
    );
    await offlineSync.upsertSnapshot(
      scope: scope,
      collection: DigitalIdTokenService.cacheCollection,
      rows: [
        (
          id: DigitalIdTokenService.cacheRecordId,
          searchText: 'resident digital id',
          payload: {'token': expiredToken},
        ),
      ],
    );
    final unsetService = DigitalIdTokenService(
      client: client,
      offlineSync: offlineSync,
      httpClient: mockHttp,
      workerBaseUrl: '',
      clock: () => nowUtc,
    );
    expect(await unsetService.getTokenForCurrentResident(), isNull);
  });
}
