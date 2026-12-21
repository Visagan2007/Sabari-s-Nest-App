import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/dashboard/admin_profile_screen.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const adminId = 'admin-1';

  tearDown(() => HostelRustBridge.overrideForTesting(null));

  Future<MockClient> initializeSupabase(
    WidgetTester tester, {
    required Future<http.Response> Function(http.Request) handler,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(handler);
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
          'access_token': 'test-admin-token',
          'token_type': 'bearer',
          'user': {'id': adminId, 'email': 'warden@example.com'},
        }),
      );
    });
    return transport;
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  http.Response jsonResponse(
    http.Request request,
    Object body, {
    int status = 200,
  }) {
    return http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Future<void> waitForFinder(WidgetTester tester, Finder finder) async {
    final watch = Stopwatch()..start();
    while (finder.evaluate().isEmpty &&
        watch.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(finder, findsWidgets);
  }

  testWidgets(
    'AdminProfileScreen optimizes avatar pair via Rust bridge, uploads thumb in parallel, and handles fallbacks',
    (tester) async {
      final rawBytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        9,
        8,
        7,
        6,
      ]);
      final optimizedFullMarker = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        1,
        2,
        3,
        4,
      ]);
      final optimizedThumbMarker = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        5,
        6,
      ]);
      final uploads = <String, Uint8List>{};
      final uploadedHeaders = <String, String>{};
      final patchedAvatarUrls = <String>[];
      var bridgeCalls = 0;
      var shouldThrow = false;
      var failThumbUpload = false;

      HostelRustBridge.overrideForTesting(
        _FakeAvatarBridge(
          onOptimizePair: (bytes, maxDim, thumbDim) async {
            bridgeCalls++;
            expect(bytes, rawBytes);
            expect(maxDim, 512);
            expect(thumbDim, 128);
            if (shouldThrow) throw StateError('corrupt image');
            return AvatarAssetPair(
              fullPng: optimizedFullMarker,
              thumbPng: optimizedThumbMarker,
            );
          },
        ),
      );

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.contains('/storage/v1/object/avatars/') &&
              request.method == 'POST') {
            final name = request.url.pathSegments.last;
            if (failThumbUpload && name.endsWith('_avatar_thumb.png')) {
              return jsonResponse(request, {'error': 'Forbidden'}, status: 403);
            }
            final part = _extractMultipartFile(request);
            uploadedHeaders[name] = part.header;
            uploads[name] = part.bytes;
            return jsonResponse(request, {'Key': 'avatars/$name'});
          }
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchedAvatarUrls.add(body['avatar_url'] as String);
            return jsonResponse(request, {'id': adminId});
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'name': 'Warden Meera',
              'phone': '9876543210',
              'role': 'admin',
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );

      Future<void> uploadOnce(int expectedPatches) async {
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change Photo'));
        final watch = Stopwatch()..start();
        while (patchedAvatarUrls.length < expectedPatches &&
            watch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 25));
        }
        await waitForFinder(tester, find.text('Profile photo saved.'));
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AdminProfileScreen(
              client: Supabase.instance.client,
              pickAvatarBytes: () async => rawBytes,
            ),
          ),
        );
        await waitForFinder(tester, find.text('Warden Meera'));

        // 1) Bridge succeeds -> uploads full & thumb in parallel and sets has_thumb=1.
        await uploadOnce(1);
        expect(bridgeCalls, 1);
        expect(uploads.keys, {
          '${adminId}_avatar.png',
          '${adminId}_avatar_thumb.png',
        });
        expect(uploads['${adminId}_avatar.png'], optimizedFullMarker);
        expect(uploads['${adminId}_avatar_thumb.png'], optimizedThumbMarker);
        expect(
          uploadedHeaders['${adminId}_avatar.png']!.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(
          uploadedHeaders['${adminId}_avatar_thumb.png']!.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters['has_thumb'],
          '1',
        );

        uploads.clear();
        ScaffoldMessenger.of(tester.element(find.byType(AdminProfileScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // 2) Thumb upload fails on older backend RLS -> saves URL without has_thumb.
        failThumbUpload = true;
        await uploadOnce(2);
        expect(bridgeCalls, 2);
        expect(uploads.keys, {'${adminId}_avatar.png'});
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters,
          isNot(contains('has_thumb')),
        );

        uploads.clear();
        failThumbUpload = false;
        ScaffoldMessenger.of(tester.element(find.byType(AdminProfileScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // 3) Bridge throws -> falls back cleanly to original picked bytes without has_thumb.
        shouldThrow = true;
        await uploadOnce(3);
        expect(bridgeCalls, 3);
        expect(uploads.keys, {'${adminId}_avatar.png'});
        expect(uploads['${adminId}_avatar.png'], rawBytes);
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters,
          isNot(contains('has_thumb')),
        );
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'AdminProfileScreen removeAvatar clears DB avatar_url and removes full and thumb files from Storage',
    (tester) async {
      final storageDeletes = <http.Request>[];
      var avatarUrl = 'https://example.com/${adminId}_avatar.png?has_thumb=1';
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            avatarUrl = '';
            return jsonResponse(request, {'id': adminId});
          }
          if (request.url.path.endsWith('/storage/v1/object/avatars') &&
              request.method == 'DELETE') {
            storageDeletes.add(request);
            return jsonResponse(request, [
              {'name': '${adminId}_avatar.png'},
              {'name': '${adminId}_avatar_thumb.png'},
            ]);
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'name': 'Warden Meera',
              'phone': '9876543210',
              'role': 'admin',
              'avatar_url': avatarUrl.isEmpty ? null : avatarUrl,
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AdminProfileScreen(client: Supabase.instance.client),
          ),
        );
        await waitForFinder(tester, find.text('Warden Meera'));

        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove Photo'));
        await tester.pumpAndSettle();

        expect(storageDeletes, hasLength(1));
        final body =
            jsonDecode(storageDeletes.single.body) as Map<String, dynamic>;
        expect(body['prefixes'], [
          '${adminId}_avatar.png',
          '${adminId}_avatar_thumb.png',
        ]);
        expect(find.text('Profile photo removed.'), findsOneWidget);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );
}

class _FakeAvatarBridge implements HostelRustApi {
  _FakeAvatarBridge({required this.onOptimizePair});

  final Future<AvatarAssetPair> Function(
    Uint8List bytes,
    int maxDimension,
    int thumbDimension,
  )
  onOptimizePair;

  @override
  bool get isNativeAvailable => false;

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => false;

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
  }) => onOptimizePair(bytes, maxDimension, thumbDimension);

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

({String header, Uint8List bytes}) _extractMultipartFile(http.Request request) {
  final contentType = request.headers['content-type'] ?? '';
  final boundaryMatch = RegExp(r'boundary=([^;\s]+)').firstMatch(contentType);
  expect(boundaryMatch, isNotNull);
  final delimiter = latin1.encode('--${boundaryMatch!.group(1)}');
  final body = request.bodyBytes;
  var cursor = 0;
  while (true) {
    final start = _indexOfBytes(body, delimiter, start: cursor);
    if (start < 0) break;
    final afterDelim = start + delimiter.length;
    if (afterDelim + 1 < body.length &&
        body[afterDelim] == 45 &&
        body[afterDelim + 1] == 45) {
      break;
    }
    final partStart = afterDelim + 2;
    final nextStart = _indexOfBytes(body, delimiter, start: partStart);
    if (nextStart < 0) break;
    final headerEnd = _indexOfBytes(body, [13, 10, 13, 10], start: partStart);
    if (headerEnd > partStart && headerEnd < nextStart) {
      final header = latin1.decode(body.sublist(partStart, headerEnd));
      if (header.contains('filename=')) {
        return (
          header: header,
          bytes: Uint8List.fromList(body.sublist(headerEnd + 4, nextStart - 2)),
        );
      }
    }
    cursor = nextStart;
  }
  fail('No file part found in multipart upload request');
}

int _indexOfBytes(List<int> haystack, List<int> needle, {int start = 0}) {
  outer:
  for (var i = start; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}
