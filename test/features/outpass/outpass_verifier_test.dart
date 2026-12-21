import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/outpass_active_pass_view.dart';
import 'package:hostel_admin/features/outpass/outpass_painters.dart';
import 'package:hostel_admin/features/outpass/outpass_request_form.dart';
import 'package:hostel_admin/features/outpass/outpass_verifier_service.dart';
import 'package:hostel_admin/shared/widgets/barcode_painter.dart';
import 'package:hostel_admin/student/profile/profile_digital_id_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ephemeral_ed25519_signer.dart';

String _fakeJwt({
  required String iss,
  required String sub,
  required String sessionId,
}) {
  String b64Json(Map<String, Object?> value) =>
      base64UrlEncode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${b64Json({'alg': 'HS256', 'typ': 'JWT'})}.${b64Json({'iss': iss, 'sub': sub, 'session_id': sessionId, 'exp': 4102444800})}.sig';
}

class _FakeOfflineSyncService extends OfflineSyncService {
  final Map<String, Map<String, Object?>> _records = {};
  int upsertCalls = 0;
  int searchCalls = 0;

  String _key(String scope, String collection, String id) =>
      '$scope|$collection|$id';

  @override
  Future<int> upsertSnapshot({
    required String scope,
    required String collection,
    required List<({String id, String searchText, Object? payload})> rows,
  }) async {
    upsertCalls++;
    for (final row in rows) {
      _records[_key(scope, collection, row.id)] = {
        'id': row.id,
        'search_text': row.searchText,
        'payload_json': jsonEncode(row.payload),
      };
    }
    return rows.length;
  }

  @override
  Future<List<OfflineSearchHit>> searchSnapshot({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    searchCalls++;
    final needle = query.trim().toLowerCase();
    final hits = <OfflineSearchHit>[];
    final prefix = '$scope|$collection|';
    for (final entry in _records.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final value = entry.value;
      final text = (value['search_text'] as String).toLowerCase();
      if (needle.isNotEmpty && !text.contains(needle)) continue;
      hits.add(
        OfflineSearchHit(
          id: value['id'] as String,
          payloadJson: value['payload_json'] as String,
          updatedAtMs: 1760000000000,
        ),
      );
      if (hits.length >= limit) break;
    }
    return hits;
  }
}

class _FakeUnavailableRustApi implements HostelRustApi {
  _FakeUnavailableRustApi({
    this.isComputeAvailable = false,
    this.isOfflineStoreAvailable = false,
    this.onVerify,
  });

  @override
  bool get isNativeAvailable => false;

  @override
  final bool isComputeAvailable;

  @override
  final bool isOfflineStoreAvailable;

  final Future<QrVerificationOutcome> Function(String token)? onVerify;
  int verifyCalls = 0;

  @override
  Future<bool> ensureComputeAvailable() async => isComputeAvailable;

  @override
  Future<String> ping() async => 'hostel_core:web-unavailable';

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
  }) async {
    verifyCalls++;
    final callback = onVerify;
    if (callback != null) {
      return callback(token);
    }
    return const QrVerificationOutcome(
      valid: false,
      reason: 'native_unavailable',
    );
  }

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
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async => 0;

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => '[]';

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
  }) async => null;

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {}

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
  Future<void> wipeOfflineScope({required String scope}) async {}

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
  tearDown(() {
    HostelRustBridge.overrideForTesting(null);
    TimeService.resetForTesting();
  });

  group('OutpassVerifierService (native Rust Ed25519 bridge)', () {
    test('verifies valid outpass & digital ID tokens and enforces tamper, skew, revocation, unknown key, legacy, and malformed rules', () async {
      final key = EphemeralEd25519KeyPair('k-dart-1');
      final otherKey = EphemeralEd25519KeyPair('k-dart-other');
      const nbf = 1760000000;
      const exp = nbf + 3600;
      final now = DateTime.fromMillisecondsSinceEpoch(
        (nbf + 600) * 1000,
        isUtc: true,
      );

      final service = OutpassVerifierService(
        trustedKeys: [key.publicKeyEntry],
        clock: () => now,
      );

      final outpassToken = key.signToken({
        'v': 2,
        'kind': 'outpass',
        'sub': '11111111-1111-4111-8111-111111111111',
        'pass_id': '22222222-2222-4222-8222-222222222222',
        'kid': 'k-dart-1',
        'nbf': nbf,
        'exp': exp,
        'name': 'Ananya Rao',
        'room': '204',
      });

      final validOut = await service.verifyToken(outpassToken, maxSkewS: 60);
      expect(validOut.valid, isTrue);
      expect(validOut.reason, 'ok');
      expect(validOut.kind, 'outpass');
      expect(validOut.subjectId, '11111111-1111-4111-8111-111111111111');
      expect(validOut.passId, '22222222-2222-4222-8222-222222222222');
      expect(validOut.expiresAtUnix, exp);

      // Valid digital ID without pass_id.
      final idToken = key.signToken({
        'v': 2,
        'kind': 'id',
        'sub': '33333333-3333-4333-8333-333333333333',
        'kid': 'k-dart-1',
        'nbf': nbf,
        'exp': exp,
        'name': 'Bala',
        'room': '101',
      });
      final idOut = await service.verifyToken(idToken);
      expect(idOut.valid, isTrue);
      expect(idOut.reason, 'ok');
      expect(idOut.kind, 'id');
      expect(idOut.passId, isNull);

      // Tamper 1 payload char (keeping valid JSON and original signature).
      final parts = outpassToken.split('.');
      final forgedPayload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
      forgedPayload['name'] = 'Tampered Name';
      final forgedB64 = base64UrlEncode(utf8.encode(jsonEncode(forgedPayload)))
          .replaceAll('=', '');
      final tampered = 'SN2.$forgedB64.${parts[2]}';
      final tamperOut = await service.verifyToken(tampered);
      expect(tamperOut.valid, isFalse);
      expect(tamperOut.reason, 'invalid_signature');

      // Expired past skew.
      final expiredOut = await service.verifyToken(
        outpassToken,
        now: DateTime.fromMillisecondsSinceEpoch(
          (exp + 61) * 1000,
          isUtc: true,
        ),
        maxSkewS: 60,
      );
      expect(expiredOut.valid, isFalse);
      expect(expiredOut.reason, 'expired');

      // Unknown kid.
      final unknownToken = otherKey.signToken({
        'v': 2,
        'kind': 'id',
        'sub': '44444444-4444-4444-8444-444444444444',
        'kid': 'k-dart-other',
        'nbf': nbf,
        'exp': exp,
        'name': 'Other',
        'room': '102',
      });
      final unknownOut = await service.verifyToken(unknownToken);
      expect(unknownOut.valid, isFalse);
      expect(unknownOut.reason, 'unknown_key');

      // Revoked pass_id, then revoked sub.
      service.revokeId('22222222-2222-4222-8222-222222222222');
      final revPassOut = await service.verifyToken(outpassToken);
      expect(revPassOut.valid, isFalse);
      expect(revPassOut.reason, 'revoked');

      service.replaceRevokedIds(['11111111-1111-4111-8111-111111111111']);
      final revSubOut = await service.verifyToken(outpassToken);
      expect(revSubOut.valid, isFalse);
      expect(revSubOut.reason, 'revoked');

      // Legacy unsigned and malformed tokens.
      final legacyRes = await service.verifyToken('SN-RES:abc-123');
      expect(legacyRes.valid, isFalse);
      expect(legacyRes.reason, 'legacy_unsigned');

      final legacyJson = await service.verifyToken('{"student_id":"abc"}');
      expect(legacyJson.valid, isFalse);
      expect(legacyJson.reason, 'legacy_unsigned');

      final malformed = await service.verifyToken('SN2.truncated');
      expect(malformed.valid, isFalse);
      expect(malformed.reason, 'malformed');
    });

    test('handles web-unavailable bridge gracefully for legacy, blank, and SN2 tokens', () async {
      final unavailableApi = _FakeUnavailableRustApi();
      final service = OutpassVerifierService(api: unavailableApi);

      final legacy = await service.verifyToken('SN-RES:resident-1');
      expect(legacy.valid, isFalse);
      expect(legacy.reason, 'legacy_unsigned');

      final blank = await service.verifyToken('   ');
      expect(blank.valid, isFalse);
      expect(blank.reason, 'malformed');

      final signed = await service.verifyToken('SN2.payload.sig');
      expect(signed.valid, isFalse);
      expect(signed.reason, 'native_unavailable');
      expect(unavailableApi.verifyCalls, 0);
    });

    test('delegates verifyToken on Web WASM profile (compute true, offline store false)', () async {
      final wasmApi = _FakeUnavailableRustApi(
        isComputeAvailable: true,
        isOfflineStoreAvailable: false,
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: 'student-1',
          passId: 'pass-1',
          expiresAtUnix: 1760003600,
        ),
      );
      final service = OutpassVerifierService(api: wasmApi);

      final outcome = await service.verifyToken('SN2.payload.sig');
      expect(outcome.valid, isTrue);
      expect(outcome.reason, 'ok');
      expect(wasmApi.verifyCalls, 1);
    });

    test(
      'returns safe fallback when verifySignedQr throws at runtime',
      () async {
        final throwingApi = _FakeUnavailableRustApi(
          isComputeAvailable: true,
          isOfflineStoreAvailable: false,
          onVerify: (_) async => throw StateError('Simulated WASM failure'),
        );
        final service = OutpassVerifierService(api: throwingApi);

        final signed = await service.verifyToken('SN2.payload.sig');
        expect(signed.valid, isFalse);
        expect(signed.reason, 'native_unavailable');

        final legacy = await service.verifyToken('SN-RES:resident-1');
        expect(legacy.valid, isFalse);
        expect(legacy.reason, 'legacy_unsigned');

        final blank = await service.verifyToken('   ');
        expect(blank.valid, isFalse);
        expect(blank.reason, 'malformed');
        expect(throwingApi.verifyCalls, 3);
      },
    );

    test('syncTrustedKeys fetches public.signing_keys, caches offline, and fresh verifier validates SN2 offline with zero network calls', () async {
      final remoteKey = EphemeralEd25519KeyPair('k-sync-1');
      final pinnedKey = EphemeralEd25519KeyPair('k-pin-1');
      final fakeStore = _FakeOfflineSyncService();
      const nbf = 1760000000;
      const exp = nbf + 3600;
      final now = DateTime.fromMillisecondsSinceEpoch(
        (nbf + 300) * 1000,
        isUtc: true,
      );

      var httpCalls = 0;
      final transport = MockClient((request) async {
        httpCalls++;
        expect(request.url.path, endsWith('/signing_keys'));
        expect(request.url.queryParameters['algorithm'], 'eq.ed25519');
        expect(request.url.queryParameters['is_active'], 'eq.true');
        return http.Response(
          jsonEncode([
            {
              'kid': remoteKey.kid,
              'public_key_b64': remoteKey.publicKeyEntry.publicKeyB64,
            },
            {
              'kid': pinnedKey.kid,
              'public_key_b64': 'INVALID_DUPLICATE_SHOULD_NOT_OVERRIDE_PIN',
            },
            {'kid': '  ', 'public_key_b64': 'ignored'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });

      final client = SupabaseClient(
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

      try {
        await client.auth.setInitialSession(
          jsonEncode({
            'access_token': _fakeJwt(
              iss: 'https://example.supabase.co/auth/v1',
              sub: 'staff-1',
              sessionId: 'sess-1',
            ),
            'token_type': 'bearer',
            'user': {'id': 'staff-1'},
          }),
        );
        final scope = StudentReadCache.scopeFor(client.auth.currentSession);
        expect(scope, isNotNull);

        final onlineVerifier = OutpassVerifierService(
          trustedKeys: [pinnedKey.publicKeyEntry],
          clock: () => now,
        );
        final synced = await onlineVerifier.syncTrustedKeys(
          client: client,
          offlineSync: fakeStore,
          pinnedKeys: [pinnedKey.publicKeyEntry],
        );

        expect(httpCalls, 1);
        expect(fakeStore.upsertCalls, 1);
        expect(
          synced.map((k) => k.kid),
          containsAll([pinnedKey.kid, remoteKey.kid]),
        );
        final pinnedAfter = synced.firstWhere((k) => k.kid == pinnedKey.kid);
        expect(pinnedAfter.publicKeyB64, pinnedKey.publicKeyEntry.publicKeyB64);
        expect(onlineVerifier.trustedKeys, equals(synced));

        // Fresh offline verifier restores from cache with zero network calls.
        final token = remoteKey.signToken({
          'v': 2,
          'kind': 'outpass',
          'sub': '11111111-1111-4111-8111-111111111111',
          'pass_id': '22222222-2222-4222-8222-222222222222',
          'kid': remoteKey.kid,
          'nbf': nbf,
          'exp': exp,
          'name': 'Offline Verify',
          'room': '204',
        });
        final offlineVerifier = OutpassVerifierService(clock: () => now);
        await offlineVerifier.loadCachedKeys(
          offlineSync: fakeStore,
          scope: scope,
        );
        expect(httpCalls, 1);

        final outcome = await offlineVerifier.verifyToken(token);
        expect(outcome.valid, isTrue);
        expect(outcome.reason, 'ok');
        expect(outcome.passId, '22222222-2222-4222-8222-222222222222');

        // Direct replaceTrustedKeys deduplicates and drops invalid entries.
        offlineVerifier.replaceTrustedKeys([
          pinnedKey.publicKeyEntry,
          pinnedKey.publicKeyEntry,
          const QrPublicKeyEntry(kid: '  ', publicKeyB64: 'abc'),
        ]);
        expect(offlineVerifier.trustedKeys.length, 1);
        expect(offlineVerifier.trustedKeys.first.kid, pinnedKey.kid);
      } finally {
        await client.dispose();
        transport.close();
      }
    });

    test('syncTrustedKeys discards fetched keys when session scope changes across await', () async {
      final key = EphemeralEd25519KeyPair('k-leak-1');
      final fakeStore = _FakeOfflineSyncService();
      final requestStarted = Completer<void>();
      final responseReady = Completer<http.Response>();
      http.BaseRequest? capturedRequest;

      final transport = MockClient((request) {
        if (request.url.path.endsWith('/signing_keys')) {
          capturedRequest = request;
          if (!requestStarted.isCompleted) requestStarted.complete();
          return responseReady.future;
        }
        return Future.value(
          http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          ),
        );
      });
      final client = SupabaseClient(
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

      try {
        await client.auth.setInitialSession(
          jsonEncode({
            'access_token': _fakeJwt(
              iss: 'https://example.supabase.co/auth/v1',
              sub: 'staff-a',
              sessionId: 'sess-a',
            ),
            'token_type': 'bearer',
            'user': {'id': 'staff-a'},
          }),
        );

        final verifier = OutpassVerifierService();
        final syncFuture = verifier.syncTrustedKeys(
          client: client,
          offlineSync: fakeStore,
        );
        await requestStarted.future;

        // Simulate sign-out / session switch before HTTP completes.
        await client.auth.signOut(scope: SignOutScope.local);

        responseReady.complete(
          http.Response(
            jsonEncode([
              {
                'kid': key.kid,
                'public_key_b64': key.publicKeyEntry.publicKeyB64,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: capturedRequest,
          ),
        );

        final result = await syncFuture;
        expect(result, isEmpty);
        expect(verifier.trustedKeys, isEmpty);
        expect(fakeStore.upsertCalls, 0);
      } finally {
        await client.dispose();
        transport.close();
      }
    });
  });

  group('QR token UI backward compatibility', () {
    testWidgets(
      'ProfileDigitalIdCard uses signedToken when provided, falls back to SN-RES:<uid>, and expands realistic SN2 QR to >=260x260',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final key = EphemeralEd25519KeyPair('k-ui-id-1');
        final signed = key.signToken({
          'v': 2,
          'kind': 'id',
          'sub': '33333333-3333-4333-8333-333333333333',
          'kid': 'k-ui-id-1',
          'nbf': 1760000000,
          'exp': 1760086400,
          'name': 'Bala Subramanian',
          'room': '102',
        });
        expect(signed.length, greaterThanOrEqualTo(280));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const ProfileDigitalIdCard(
                      name: 'Asha',
                      userId: 'resident-1',
                      roomNo: '101',
                      bedNo: '1',
                    ),
                    ProfileDigitalIdCard(
                      name: 'Bala Subramanian',
                      userId: 'resident-2',
                      roomNo: '102',
                      bedNo: '2',
                      signedToken: signed,
                    ),
                    const ProfileDigitalIdCard(
                      name: 'Legacy Token',
                      userId: 'resident-3',
                      roomNo: '103',
                      bedNo: '3',
                      signedToken: 'LEGACY-NOT-SN2',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final qrFinder = find.byKey(const ValueKey('digital-id-qr-code'));
        final paints = tester.widgetList<CustomPaint>(qrFinder).toList();
        expect(paints, hasLength(3));
        expect(
          (paints[0].painter! as EncodedBarcodePainter).data,
          'SN-RES:resident-1',
        );
        expect((paints[1].painter! as EncodedBarcodePainter).data, signed);
        expect(
          (paints[2].painter! as EncodedBarcodePainter).data,
          'SN-RES:resident-3',
        );
        expect(tester.getSize(qrFinder.at(0)).width, 56);
        expect(tester.getSize(qrFinder.at(1)).width, greaterThanOrEqualTo(72));
        expect(tester.getSize(qrFinder.at(2)).width, 56);
        expect(find.text('Tap to enlarge'), findsOneWidget);

        // Tap signed digital ID QR to open fullscreen scannable dialog.
        await tester.tap(qrFinder.at(1));
        await tester.pumpAndSettle();

        final expandedFinder = find.byKey(const ValueKey('expanded-qr-code'));
        expect(expandedFinder, findsOneWidget);
        final expandedPainter =
            tester.widget<CustomPaint>(expandedFinder).painter!
                as EncodedBarcodePainter;
        expect(expandedPainter.data, signed);
        expect(expandedPainter.barcode.name, Barcode.qrCode().name);
        expect(expandedPainter.color, Colors.black);
        final expandedSize = tester.getSize(expandedFinder);
        expect(expandedSize.width, greaterThanOrEqualTo(260));
        expect(expandedSize.height, greaterThanOrEqualTo(260));

        await tester.tap(find.byTooltip('Close QR code'));
        await tester.pumpAndSettle();
        expect(expandedFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'OutpassActivePassView renders enlarged >=180x180 QR for realistic SN2 token, expands to >=260x260, and keeps Code 128 fallback',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        TimeService.configureForTesting(
          clock: () => DateTime.utc(2026, 10, 12, 4, 30),
        );
        final key = EphemeralEd25519KeyPair('k-ui-out-1');
        final signed = key.signToken({
          'v': 2,
          'kind': 'outpass',
          'sub': '11111111-1111-4111-8111-111111111111',
          'pass_id': '22222222-2222-4222-8222-222222222222',
          'kid': 'k-ui-out-1',
          'nbf': 1760000000,
          'exp': 1760003600,
          'name': 'Ananya Rao',
          'room': '204',
        });
        expect(signed.length, greaterThanOrEqualTo(320));
        String? copied;

        Widget buildPass(Map<String, dynamic> pass, {String? signedToken}) =>
            MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: OutpassActivePassView(
                    activePass: pass,
                    profile: const {
                      'name': 'Ananya',
                      'room_no': '204',
                      'bed_no': 'a',
                    },
                    actionsBlocked: false,
                    signedToken: signedToken,
                    onCopyToken: (t) => copied = t,
                    onWithdraw: (_) {},
                    onShowHelp: () {},
                  ),
                ),
              ),
            );

        // Legacy pass without SN2 keeps BarcodeCustomPainter.
        await tester.pumpWidget(
          buildPass(const {
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'Mall',
            'qr_code_data': '{"student_id":"1"}',
          }),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .where((w) => w.painter is BarcodeCustomPainter),
          isNotEmpty,
        );

        // Pass carrying realistic SN2 token in qr_code_data renders >=180x180
        // QR with tap-to-expand dialog while Copy Token stays '#OUT-ABCDEF12'.
        await tester.pumpWidget(
          buildPass({
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'Mall',
            'qr_code_data': signed,
          }),
        );
        await tester.pumpAndSettle();
        final qrFinder = find.byKey(const ValueKey('outpass-signed-qr-code'));
        final qrPainter =
            tester.widget<CustomPaint>(qrFinder).painter!
                as EncodedBarcodePainter;
        expect(qrPainter.data, signed);
        expect(qrPainter.barcode.name, Barcode.qrCode().name);
        expect(qrPainter.color, Colors.black);
        final inlineSize = tester.getSize(qrFinder);
        expect(inlineSize.width, greaterThanOrEqualTo(180));
        expect(inlineSize.height, greaterThanOrEqualTo(180));

        await tester.ensureVisible(qrFinder);
        await tester.tap(qrFinder);
        await tester.pumpAndSettle();

        final expandedFinder = find.byKey(const ValueKey('expanded-qr-code'));
        expect(expandedFinder, findsOneWidget);
        final expandedSize = tester.getSize(expandedFinder);
        expect(expandedSize.width, greaterThanOrEqualTo(260));
        expect(expandedSize.height, greaterThanOrEqualTo(260));
        expect(
          (tester.widget<CustomPaint>(expandedFinder).painter!
                  as EncodedBarcodePainter)
              .data,
          signed,
        );

        await tester.tap(find.byTooltip('Close QR code'));
        await tester.pumpAndSettle();
        expect(expandedFinder, findsNothing);

        await tester.ensureVisible(find.text('Copy Token'));
        await tester.tap(find.text('Copy Token'));
        expect(copied, '#OUT-ABCDEF12');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('NewOutpassRequestForm embeds signedQrToken when supplied', (
      tester,
    ) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 8, 35, 45),
      );
      SharedPreferences.setMockInitialValues({});
      Map<String, dynamic>? insertedBody;
      final transport = MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/outpasses')) {
          insertedBody = jsonDecode(request.body) as Map<String, dynamic>;
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });

      await tester.runAsync(() async {
        await Supabase.initialize(
          url: 'https://example.supabase.co',
          publishableKey: 'sb_publishable_test',
          httpClient: transport,
          postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
          authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            persistSession: false,
            detectSessionInUri: false,
          ),
          realtimeClientOptions: RealtimeClientOptions(
            transport: (_, _) => throw StateError('Realtime disabled in test'),
            disconnectOnEmptyChannelsAfter: Duration.zero,
          ),
        );
        await Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'test-token',
            'token_type': 'bearer',
            'user': {'id': 'resident-signed-1'},
          }),
        );
      });

      try {
        const signed = 'SN2.eyJ2IjoyLCJraW5kIjoib3V0cGFzcyJ9.c2ln';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  signedQrToken: signed,
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        await tester.enterText(find.byType(TextField).first, 'Station');
        await tester.pump();
        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.tap(find.text('Submit Outpass Request'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(insertedBody?['qr_code_data'], signed);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    });
  });
}
