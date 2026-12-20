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
    'AdminProfileScreen optimizes avatar via Rust bridge and falls back cleanly on error',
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
      final optimizedMarker = Uint8List.fromList([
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
      final uploadedBodies = <Uint8List>[];
      final uploadedHeaders = <String>[];
      final uploadedPaths = <String>[];
      var bridgeCalls = 0;
      var shouldThrow = false;

      HostelRustBridge.overrideForTesting(
        _FakeAvatarBridge(
          onOptimize: (bytes, maxDim) async {
            bridgeCalls++;
            expect(bytes, rawBytes);
            expect(maxDim, 512);
            if (shouldThrow) throw StateError('corrupt image');
            return optimizedMarker;
          },
        ),
      );

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.contains('/storage/v1/object/avatars/') &&
              request.method == 'POST') {
            uploadedPaths.add(request.url.path);
            final part = _extractMultipartFile(request);
            uploadedHeaders.add(part.header);
            uploadedBodies.add(part.bytes);
            return jsonResponse(request, {
              'Key': 'avatars/${adminId}_avatar.png',
            });
          }
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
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

      Future<void> uploadOnce(int expectedUploads) async {
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change Photo'));
        final watch = Stopwatch()..start();
        while (uploadedBodies.length < expectedUploads &&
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

        // 1) Bridge succeeds -> uploads optimized bytes to *_avatar.png.
        await uploadOnce(1);
        expect(bridgeCalls, 1);
        expect(uploadedPaths.single, endsWith('/${adminId}_avatar.png'));
        expect(
          uploadedHeaders.single.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(uploadedBodies.single, optimizedMarker);

        ScaffoldMessenger.of(tester.element(find.byType(AdminProfileScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // 2) Bridge throws -> falls back cleanly to original picked bytes.
        shouldThrow = true;
        await uploadOnce(2);
        expect(bridgeCalls, 2);
        expect(uploadedPaths.last, endsWith('/${adminId}_avatar.png'));
        expect(
          uploadedHeaders.last.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(uploadedBodies.last, rawBytes);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );
}

class _FakeAvatarBridge implements HostelRustApi {
  _FakeAvatarBridge({required this.onOptimize});

  final Future<Uint8List> Function(Uint8List bytes, int maxDimension)
  onOptimize;

  @override
  bool get isNativeAvailable => false;

  @override
  Future<String> ping() async => 'hostel_core:fake:0.1.0';

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) => onOptimize(bytes, maxDimension);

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
  Future<void> enqueueOfflineMutation({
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
