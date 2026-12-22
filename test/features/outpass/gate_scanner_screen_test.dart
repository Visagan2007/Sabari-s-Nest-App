import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/gate_scanner_screen.dart';
import 'package:hostel_admin/features/outpass/outpass_verifier_service.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ephemeral_ed25519_signer.dart';

class _FakeOfflineSyncService extends OfflineSyncService {
  final Map<String, Map<String, Object?>> _records = {};
  final List<({String scope, String opId, String opType, Object? payload})>
  enqueued = [];

  @override
  bool isSupportedForScope(String scope) => scope.trim().isNotEmpty;

  @override
  Future<bool> enqueueMutation({
    required String scope,
    required String opId,
    required String opType,
    required Object? payload,
    bool replace = false,
  }) async {
    enqueued.add((scope: scope, opId: opId, opType: opType, payload: payload));
    return true;
  }

  @override
  Future<int> upsertSnapshot({
    required String scope,
    required String collection,
    required List<({String id, String searchText, Object? payload})> rows,
  }) async {
    for (final row in rows) {
      _records['$scope|$collection|${row.id}'] = {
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
    final prefix = '$scope|$collection|';
    return [
      for (final entry in _records.entries)
        if (entry.key.startsWith(prefix))
          OfflineSearchHit(
            id: entry.value['id'] as String,
            payloadJson: entry.value['payload_json'] as String,
            updatedAtMs: 1760000000000,
          ),
    ];
  }
}

class _DecodeOverrideRealVerifyApi implements HostelRustApi {
  _DecodeOverrideRealVerifyApi(this._rawToken);

  final String _rawToken;
  int decodeCalls = 0;
  int verifyCalls = 0;
  QrVerificationOutcome? lastOutcome;
  final Completer<QrVerificationOutcome> verifyDone =
      Completer<QrVerificationOutcome>();

  @override
  bool get isOfflineStoreAvailable =>
      HostelRustBridge.instance.isOfflineStoreAvailable;

  @override
  Future<bool> ensureComputeAvailable() =>
      HostelRustBridge.instance.ensureComputeAvailable();

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) => HostelRustBridge.instance.optimizeAvatarRgba(
    rgbaBytes: rgbaBytes,
    width: width,
    height: height,
    maxDimension: maxDimension,
    thumbDimension: thumbDimension,
  );

  @override
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  }) => HostelRustBridge.instance.optimizeAvatarPngPair(
    bytes,
    maxDimension: maxDimension,
    thumbDimension: thumbDimension,
  );

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async {
    verifyCalls++;
    final outcome = await HostelRustBridge.instance.verifySignedQr(
      token: token,
      keys: keys,
      revokedIds: revokedIds,
      nowUnixS: nowUnixS,
      maxSkewS: maxSkewS,
    );
    lastOutcome = outcome;
    if (!verifyDone.isCompleted) {
      verifyDone.complete(outcome);
    }
    return outcome;
  }

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async {
    decodeCalls++;
    return DecodedBarcodeFrame(format: 'qr', rawText: _rawToken);
  }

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
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async => 0;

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

class _FakeRustApi implements HostelRustApi {
  _FakeRustApi({this.onDecode, this.onDecodeBgra, this.onVerify});

  final Future<DecodedBarcodeFrame?> Function(
    Uint8List lumaBytes,
    int width,
    int height,
    int rowStride,
  )?
  onDecode;
  final Future<DecodedBarcodeFrame?> Function(
    Uint8List bgraBytes,
    int width,
    int height,
    int rowStride,
  )?
  onDecodeBgra;
  final Future<QrVerificationOutcome> Function(String token)? onVerify;

  int decodeCalls = 0;
  int decodeBgraCalls = 0;
  int? lastCropLeft;
  int? lastCropTop;
  int? lastCropWidth;
  int? lastCropHeight;

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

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
    final handler = onVerify;
    if (handler != null) {
      return handler(token);
    }
    return const QrVerificationOutcome(valid: false, reason: 'malformed');
  }

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async {
    decodeCalls++;
    final handler = onDecode;
    if (handler != null) {
      return handler(lumaBytes, width, height, rowStride);
    }
    return null;
  }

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
  }) async {
    decodeBgraCalls++;
    lastCropLeft = cropLeft;
    lastCropTop = cropTop;
    lastCropWidth = cropWidth;
    lastCropHeight = cropHeight;
    final handler = onDecodeBgra;
    if (handler != null) {
      return handler(bgraBytes, width, height, rowStride);
    }
    return null;
  }

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async => 0;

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

class _FakeScannerController implements GateScannerController {
  _FakeScannerController({
    this.initError,
    this.streamError,
    this.disposeError,
    this.initFuture,
    this.supportsFrameStream = true,
  });

  final Object? initError;
  final Object? streamError;
  final Object? disposeError;
  final Future<void>? initFuture;
  @override
  final bool supportsFrameStream;
  int initCalls = 0;

  @override
  bool get hasTorch => true;

  @override
  bool isInitialized = false;
  @override
  bool isTorchOn = false;
  bool disposed = false;
  void Function(GateScannerFrame frame)? _onFrame;

  void emitFrame([GateScannerFrame? frame]) {
    _onFrame?.call(
      frame ??
          GateScannerFrame(
            lumaBytes: Uint8List(4 * 4),
            width: 4,
            height: 4,
            rowStride: 4,
          ),
    );
  }

  @override
  Future<void> initialize() async {
    initCalls++;
    final pending = initFuture;
    if (pending != null) {
      await pending;
    }
    final error = initError;
    if (error != null) throw error;
    isInitialized = true;
  }

  @override
  Future<void> startFrameStream(
    void Function(GateScannerFrame frame) onFrame,
  ) async {
    final error = streamError;
    if (error != null) throw error;
    _onFrame = onFrame;
  }

  @override
  Future<void> stopFrameStream() async {
    _onFrame = null;
  }

  @override
  Future<void> setTorch(bool enabled) async {
    isTorchOn = enabled;
  }

  @override
  Widget buildPreview() => const ColoredBox(
    key: ValueKey('fake-camera-preview'),
    color: Color(0xFF101814),
  );

  @override
  Future<void> dispose() async {
    disposed = true;
    final error = disposeError;
    if (error != null) throw error;
  }
}

CameraImage _buildCameraImage({
  required TargetPlatform platform,
  required int rawFormat,
  required int width,
  required int height,
  required List<Map<String, dynamic>> planes,
}) {
  debugDefaultTargetPlatformOverride = platform;
  try {
    // ignore: deprecated_member_use
    return CameraImage.fromPlatformData({
      'format': rawFormat,
      'width': width,
      'height': height,
      'planes': planes,
    });
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'displays Verified Offline badge and enforces >= 48x48 torch/close controls',
    (tester) async {
      final controller = _FakeScannerController();
      final api = _FakeRustApi(
        onDecode: (_, _, _, _) async =>
            const DecodedBarcodeFrame(format: 'qr', rawText: 'SN2.valid.sig'),
        onVerify: (token) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
          expiresAtUnix: 1760003600,
        ),
      );
      final verifier = OutpassVerifierService(api: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: verifier,
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final closeBtn = find.byTooltip('Close scanner');
      final torchBtn = find.byTooltip('Toggle torch');
      expect(closeBtn, findsOneWidget);
      expect(torchBtn, findsOneWidget);
      expect(tester.getSize(closeBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(closeBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(torchBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(torchBtn).height, greaterThanOrEqualTo(48));

      await tester.tap(torchBtn);
      await tester.pump();
      expect(controller.isTorchOn, isTrue);

      controller.emitFrame();
      await tester.pumpAndSettle();

      expect(find.text('Verified Offline'), findsOneWidget);
      expect(
        find.textContaining('22222222-2222-4222-8222-222222222222'),
        findsOneWidget,
      );
      expect(controller.disposed, isFalse);
    },
  );

  testWidgets(
    'routes BGRA8888 GateScannerFrame directly to decodeBgraFrame zero-copy',
    (tester) async {
      final controller = _FakeScannerController();
      final rawBgra = Uint8List.fromList([
        0,
        100,
        200,
        255,
        255,
        255,
        255,
        255,
      ]);
      Uint8List? seenBytes;
      int? seenWidth;
      int? seenHeight;
      int? seenRowStride;
      final api = _FakeRustApi(
        onDecodeBgra: (bytes, width, height, rowStride) async {
          seenBytes = bytes;
          seenWidth = width;
          seenHeight = height;
          seenRowStride = rowStride;
          return const DecodedBarcodeFrame(
            format: 'qr',
            rawText: 'SN2.bgra.ok',
          );
        },
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.emitFrame(
        GateScannerFrame.bgra(
          bgraBytes: rawBgra,
          width: 2,
          height: 1,
          rowStride: 8,
        ),
      );
      await tester.pumpAndSettle();

      expect(api.decodeCalls, 0);
      expect(api.decodeBgraCalls, 1);
      expect(identical(seenBytes, rawBgra), isTrue);
      expect(seenWidth, 2);
      expect(seenHeight, 1);
      expect(seenRowStride, 8);
      expect(api.lastCropLeft, isNull);
      expect(api.lastCropTop, isNull);
      expect(api.lastCropWidth, isNull);
      expect(api.lastCropHeight, isNull);
      expect(find.text('Verified Offline'), findsOneWidget);
    },
  );

  testWidgets(
    'passes centered ScanCropRect to decodeBgraFrame for standard BGRA camera frames',
    (tester) async {
      final controller = _FakeScannerController();
      const width = 640;
      const height = 480;
      const rowStride = width * 4;
      final bgra = Uint8List(height * rowStride);
      final api = _FakeRustApi(
        onDecodeBgra: (_, _, _, _) async => const DecodedBarcodeFrame(
          format: 'qr',
          rawText: 'SN2.bgra.cropped',
        ),
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.emitFrame(
        GateScannerFrame.bgra(
          bgraBytes: bgra,
          width: width,
          height: height,
          rowStride: rowStride,
        ),
      );
      await tester.pumpAndSettle();

      expect(api.decodeBgraCalls, 1);
      expect(api.lastCropLeft, isNotNull);
      expect(api.lastCropTop, isNotNull);
      expect(api.lastCropWidth, isNotNull);
      expect(api.lastCropHeight, isNotNull);
      final expectedCropWidth = (width * 0.92).round();
      final expectedCropHeight = (height * 0.92).round();
      expect(api.lastCropWidth, expectedCropWidth);
      expect(api.lastCropHeight, expectedCropHeight);
      expect(api.lastCropLeft, (width - expectedCropWidth) ~/ 2);
      expect(api.lastCropTop, (height - expectedCropHeight) ~/ 2);
      expect(api.lastCropLeft!, greaterThan(0));
      expect(api.lastCropTop!, greaterThan(0));
      expect(api.lastCropWidth!, lessThan(width));
      expect(api.lastCropHeight!, lessThan(height));
      expect(api.lastCropLeft! + api.lastCropWidth!, lessThanOrEqualTo(width));
      expect(api.lastCropTop! + api.lastCropHeight!, lessThanOrEqualTo(height));
      expect(find.text('Verified Offline'), findsOneWidget);
    },
  );

  testWidgets(
    'throttles concurrent frames while decodeLumaFrame is in flight',
    (tester) async {
      final completer = Completer<DecodedBarcodeFrame?>();
      final controller = _FakeScannerController();
      final api = _FakeRustApi(onDecode: (_, _, _, _) => completer.future);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.emitFrame();
      controller.emitFrame();
      controller.emitFrame();
      await tester.pump();

      expect(api.decodeCalls, 1);

      completer.complete(null);
      await tester.pumpAndSettle();

      controller.emitFrame();
      await tester.pump();
      expect(api.decodeCalls, 2);
    },
  );

  for (final testCase in [
    (reason: 'expired', expectedTitle: 'Expired', token: 'SN2.expired.sig'),
    (reason: 'revoked', expectedTitle: 'Revoked', token: 'SN2.revoked.sig'),
    (
      reason: 'invalid_signature',
      expectedTitle: 'Invalid Signature',
      token: 'SN2.tampered.sig',
    ),
    (
      reason: 'legacy_unsigned',
      expectedTitle: 'Legacy / Unverified',
      token: '#OUT-12345678',
    ),
  ]) {
    testWidgets(
      'shows distinct ${testCase.expectedTitle} state without Verified Offline badge',
      (tester) async {
        final controller = _FakeScannerController();
        final api = _FakeRustApi(
          onDecode: (_, _, _, _) async => DecodedBarcodeFrame(
            format: testCase.reason == 'legacy_unsigned' ? 'code_128' : 'qr',
            rawText: testCase.token,
          ),
          onVerify: (_) async =>
              QrVerificationOutcome(valid: false, reason: testCase.reason),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
            ),
          ),
        );
        await tester.pumpAndSettle();

        controller.emitFrame();
        await tester.pumpAndSettle();

        expect(find.text(testCase.expectedTitle), findsOneWidget);
        expect(find.text('Verified Offline'), findsNothing);
      },
    );
  }

  testWidgets(
    'maps CameraAccessDenied / WithoutPrompt / Restricted to FailureKind.devicePermission with manual entry fallback',
    (tester) async {
      for (final code in [
        'CameraAccessDenied',
        'CameraAccessDeniedWithoutPrompt',
        'CameraAccessRestricted',
      ]) {
        final mapped = mapCameraError(CameraException(code, 'Camera blocked'));
        expect(mapped, isA<PlatformException>());
        final failure = AppFailure.from(mapped);
        expect(failure.kind, FailureKind.devicePermission);
      }

      final controller = _FakeScannerController(
        initError: CameraException(
          'CameraAccessDeniedWithoutPrompt',
          'Blocked',
        ),
      );
      final api = _FakeRustApi(
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: 'sub-1',
          passId: 'pass-1',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppFailureView), findsOneWidget);
      expect(find.text('Permission needed'), findsOneWidget);

      // Manual token fallback stays usable even when camera permission is denied.
      await tester.enterText(
        find.byKey(const ValueKey('manual-token-input')),
        'SN2.manual.sig',
      );
      await tester.tap(find.text('Verify Code'));
      await tester.pumpAndSettle();
      expect(find.text('Verified Offline'), findsOneWidget);
    },
  );

  Future<SupabaseClient> createTestClient(
    WidgetTester tester,
    MockClient transport,
  ) async {
    late SupabaseClient client;
    await tester.runAsync(() async {
      client = SupabaseClient(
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
    });
    return client;
  }

  testWidgets(
    'handles unsupported frame stream UnimplementedError with manual fallback and online lookup',
    (tester) async {
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/outpasses')) {
          return http.Response(
            jsonEncode({
              'id': '22222222-2222-4222-8222-222222222222',
              'status': 'approved',
              'destination': 'Central Station',
              'profiles': {'name': 'Ananya Rao', 'room_no': '204'},
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);

      final controller = _FakeScannerController(
        streamError: UnimplementedError(
          'startImageStream not supported on Windows',
        ),
      );
      final api = _FakeRustApi(
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Live camera scanning is not available'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.online.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();
        expect(find.text('Verified Offline'), findsOneWidget);

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Ananya Rao'), findsOneWidget);
        expect(find.textContaining('Approved'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'overrides Verified Offline when online status changed to rejected',
    (tester) async {
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/outpasses')) {
          return http.Response(
            jsonEncode({
              'id': '22222222-2222-4222-8222-222222222222',
              'status': 'rejected',
              'destination': 'Central Station',
              'profiles': {'name': 'Ananya Rao', 'room_no': '204'},
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);

      final controller = _FakeScannerController();
      final api = _FakeRustApi(
        onDecode: (_, _, _, _) async =>
            const DecodedBarcodeFrame(format: 'qr', rawText: 'SN2.stale.sig'),
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        controller.emitFrame();
        await tester.pumpAndSettle();
        expect(find.text('Verified Offline'), findsOneWidget);

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();
        expect(find.text('Status Changed Online'), findsOneWidget);
        expect(find.text('Verified Offline'), findsNothing);
        expect(find.text('Mark Completed'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  test('extractScannerFrameFromCameraImage handles YUV420, BGRA8888, and rejects invalid formats', () {
    // Empty planes -> null
    expect(
      extractScannerFrameFromCameraImage(
        _buildCameraImage(
          platform: TargetPlatform.android,
          rawFormat: 35,
          width: 4,
          height: 2,
          planes: const [],
        ),
      ),
      isNull,
    );

    // Android YUV_420_888 (35) with row stride padding and bytesPerPixel == 1 -> zero copy
    final yuvBytes = Uint8List.fromList(List<int>.generate(2 * 8, (i) => i));
    final yuvFrame = extractScannerFrameFromCameraImage(
      _buildCameraImage(
        platform: TargetPlatform.android,
        rawFormat: 35,
        width: 4,
        height: 2,
        planes: [
          {'bytes': yuvBytes, 'bytesPerPixel': 1, 'bytesPerRow': 8},
        ],
      ),
    );
    expect(yuvFrame, isNotNull);
    expect(yuvFrame!.pixelFormat, GateFramePixelFormat.luma8);
    expect(identical(yuvFrame.lumaBytes, yuvBytes), isTrue);
    expect(yuvFrame.rowStride, 8);

    // YUV_420_888 with null bytesPerPixel also accepted
    final yuvNullBpp = extractScannerFrameFromCameraImage(
      _buildCameraImage(
        platform: TargetPlatform.android,
        rawFormat: 35,
        width: 4,
        height: 2,
        planes: [
          {'bytes': yuvBytes, 'bytesPerPixel': null, 'bytesPerRow': 8},
        ],
      ),
    );
    expect(yuvNullBpp, isNotNull);

    // YUV_420_888 with bytesPerPixel == 2 rejected
    expect(
      extractScannerFrameFromCameraImage(
        _buildCameraImage(
          platform: TargetPlatform.android,
          rawFormat: 35,
          width: 4,
          height: 2,
          planes: [
            {'bytes': yuvBytes, 'bytesPerPixel': 2, 'bytesPerRow': 8},
          ],
        ),
      ),
      isNull,
    );

    // Short YUV buffer rejected
    expect(
      extractScannerFrameFromCameraImage(
        _buildCameraImage(
          platform: TargetPlatform.android,
          rawFormat: 35,
          width: 4,
          height: 2,
          planes: [
            {'bytes': Uint8List(8 + 3), 'bytesPerPixel': 1, 'bytesPerRow': 8},
          ],
        ),
      ),
      isNull,
    );

    // iOS BGRA8888 (1111970369) passes plane bytes zero-copy to Rust.
    final bgra = Uint8List.fromList([0, 100, 200, 255, 255, 255, 255, 255]);
    final bgraFrame = extractScannerFrameFromCameraImage(
      _buildCameraImage(
        platform: TargetPlatform.iOS,
        rawFormat: 1111970369,
        width: 2,
        height: 1,
        planes: [
          {'bytes': bgra, 'bytesPerPixel': null, 'bytesPerRow': 8},
        ],
      ),
    );
    expect(bgraFrame, isNotNull);
    expect(bgraFrame!.pixelFormat, GateFramePixelFormat.bgra8888);
    expect(bgraFrame.rowStride, 8);
    expect(identical(bgraFrame.bgraBytes, bgra), isTrue);

    // Unknown single-plane format with wide stride (>= width * 4) MUST be rejected
    expect(
      extractScannerFrameFromCameraImage(
        _buildCameraImage(
          platform: TargetPlatform.android,
          rawFormat: 99999,
          width: 2,
          height: 1,
          planes: [
            {'bytes': Uint8List(16), 'bytesPerPixel': 4, 'bytesPerRow': 16},
          ],
        ),
      ),
      isNull,
    );
  });

  testWidgets(
    'skips controller.initialize() when supportsFrameStream is false',
    (tester) async {
      final controller = _FakeScannerController(supportsFrameStream: false);
      final api = _FakeRustApi();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.initCalls, 0);
      expect(
        find.textContaining('Live camera scanning is not available'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Mark Completed updates approved pass, hides CTA after completion, and handles PGRST116 conflict',
    (tester) async {
      var patchStatus = 200;
      final transport = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/outpasses')) {
          return http.Response(
            jsonEncode({
              'id': '22222222-2222-4222-8222-222222222222',
              'status': 'approved',
              'destination': 'Central Station',
              'profiles': {'name': 'Ananya Rao', 'room_no': '204'},
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/outpasses')) {
          if (patchStatus != 200) {
            return http.Response(
              jsonEncode({
                'code': 'PGRST116',
                'message': 'The result contains 0 rows',
              }),
              patchStatus,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return http.Response(
            jsonEncode({'id': '22222222-2222-4222-8222-222222222222'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);
      final controller = _FakeScannerController();
      final api = _FakeRustApi(
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '22222222-2222-4222-8222-222222222222',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.complete.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();
        expect(find.text('Mark Completed'), findsOneWidget);

        // First trigger a 0-row PGRST116 conflict.
        patchStatus = 406;
        await tester.ensureVisible(find.text('Mark Completed'));
        await tester.tap(find.text('Mark Completed'));
        await tester.pumpAndSettle();
        expect(find.text('Online Status: Approved'), findsOneWidget);
        expect(find.text('Mark Completed'), findsOneWidget);

        // Retry with HTTP 200 success -> shows positive Checked In confirmation and hides CTA.
        patchStatus = 200;
        await tester.ensureVisible(find.text('Mark Completed'));
        await tester.tap(find.text('Mark Completed'));
        await tester.pumpAndSettle();
        expect(find.text('Checked In / Completed'), findsOneWidget);
        expect(
          find.text('Resident admitted and outpass completed.'),
          findsOneWidget,
        );
        expect(find.textContaining('Do not admit'), findsNothing);
        expect(find.text('Online Status: Completed'), findsOneWidget);
        expect(find.text('Pass marked completed.'), findsOneWidget);
        expect(find.text('Mark Completed'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'rejects short #OUT-... code before sending any Supabase lookup request',
    (tester) async {
      var httpCalls = 0;
      final transport = MockClient((request) async {
        httpCalls++;
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);
      final controller = _FakeScannerController();
      final api = _FakeRustApi(
        onVerify: (_) async => const QrVerificationOutcome(
          valid: false,
          reason: 'legacy_unsigned',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          '#OUT-12345678',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();
        expect(find.text('Legacy / Unverified'), findsOneWidget);

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();

        expect(httpCalls, 0);
        expect(
          find.textContaining('requires a full outpass UUID'),
          findsOneWidget,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'ignores stale Pass A online lookup when Pass B is scanned while in flight',
    (tester) async {
      final passALookup = Completer<http.Response>();
      var requestIndex = 0;
      final transport = MockClient((request) async {
        requestIndex++;
        if (requestIndex == 1) {
          return passALookup.future;
        }
        return http.Response('null', 200, request: request);
      });
      final client = await createTestClient(tester, transport);
      final controller = _FakeScannerController();
      var nextToken = 'SN2.passA.sig';
      final api = _FakeRustApi(
        onDecode: (_, _, _, _) async =>
            DecodedBarcodeFrame(format: 'qr', rawText: nextToken),
        onVerify: (token) async => token == 'SN2.passA.sig'
            ? const QrVerificationOutcome(
                valid: true,
                reason: 'ok',
                kind: 'outpass',
                subjectId: 'sub-a',
                passId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
              )
            : const QrVerificationOutcome(
                valid: true,
                reason: 'ok',
                kind: 'outpass',
                subjectId: 'sub-b',
                passId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
              ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scan Pass A and trigger online lookup (kept pending).
        controller.emitFrame();
        await tester.pumpAndSettle();
        expect(
          find.textContaining('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pump();

        // Scan Pass B before Pass A's lookup completes.
        nextToken = 'SN2.passB.sig';
        controller.emitFrame();
        await tester.pumpAndSettle();
        expect(
          find.textContaining('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
          findsOneWidget,
        );

        // Complete Pass A's lookup with approved row -> must NOT leak onto Pass B.
        passALookup.complete(
          http.Response(
            jsonEncode({
              'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
              'status': 'approved',
              'destination': 'Airport',
              'profiles': {'name': 'Pass A Student', 'room_no': '101'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Pass A Student'), findsNothing);
        expect(find.text('Mark Completed'), findsNothing);
        expect(
          find.textContaining('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
          findsOneWidget,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'disposes cleanly while camera init, decode, and online lookup are pending and dispose throws',
    (tester) async {
      final initCompleter = Completer<void>();
      final controller = _FakeScannerController(
        initFuture: initCompleter.future,
        disposeError: StateError('camera teardown boom'),
      );
      final api = _FakeRustApi();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: GateScannerScreen(
            api: api,
            verifier: OutpassVerifierService(api: api),
            controller: controller,
          ),
        ),
      );
      await tester.pump();

      // Unmount while camera initialization is still pending; controller.dispose throws.
      await tester.pumpWidget(const SizedBox.shrink());
      initCompleter.complete();
      await tester.pumpAndSettle();

      expect(controller.disposed, isTrue);
      expect(tester.takeException(), isNull);

      // Unmount while frame decode and online lookup are both pending.
      final decodeCompleter = Completer<DecodedBarcodeFrame?>();
      final lookupCompleter = Completer<http.Response>();
      final transport = MockClient((_) => lookupCompleter.future);
      final client = await createTestClient(tester, transport);
      final liveController = _FakeScannerController();
      final pendingApi = _FakeRustApi(
        onDecode: (_, _, _, _) => decodeCompleter.future,
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: 'sub-pending',
          passId: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: pendingApi,
              verifier: OutpassVerifierService(api: pendingApi),
              controller: liveController,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.pending.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        liveController.emitFrame();
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        decodeCompleter.complete(
          const DecodedBarcodeFrame(format: 'qr', rawText: 'SN2.late.sig'),
        );
        lookupCompleter.complete(
          http.Response(
            jsonEncode({
              'id': 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
              'status': 'approved',
              'destination': 'Late',
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
        await tester.pumpAndSettle();

        expect(liveController.disposed, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'shows Status Changed Online for pre-completed pass and uses palette.statusWarning in dark mode',
    (tester) async {
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/outpasses')) {
          return http.Response(
            jsonEncode({
              'id': '22222222-2222-4222-8222-222222222222',
              'status': 'completed',
              'destination': 'Station',
              'profiles': {'name': 'Ananya Rao', 'room_no': '204'},
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);
      final controller = _FakeScannerController();
      var reason = 'legacy_unsigned';
      final api = _FakeRustApi(
        onVerify: (_) async => reason == 'ok'
            ? const QrVerificationOutcome(
                valid: true,
                reason: 'ok',
                kind: 'outpass',
                subjectId: '11111111-1111-4111-8111-111111111111',
                passId: '22222222-2222-4222-8222-222222222222',
              )
            : QrVerificationOutcome(valid: false, reason: reason),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Dark-mode warning title uses palette.statusWarning rather than hardcoded #B45309.
        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          '#OUT-12345678',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        final warningText = tester.widget<Text>(
          find.text('Legacy / Unverified'),
        );
        expect(warningText.style?.color, AppPalette.dark.statusWarning);

        // Pass already marked completed online before this scan still warns Do not admit.
        reason = 'ok';
        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.already-completed.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();

        expect(find.text('Status Changed Online'), findsOneWidget);
        expect(find.textContaining('Do not admit.'), findsOneWidget);
        expect(find.text('Checked In / Completed'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'syncs public.signing_keys automatically when constructed without verifier or trustedKeys and verifies real SN2 token',
    (tester) async {
      final key = EphemeralEd25519KeyPair('k-gate-sync-1');
      final now = DateTime.utc(2026, 12, 20, 6, 0);
      final nbf = (now.millisecondsSinceEpoch ~/ 1000) - 60;
      final exp = nbf + 3600;
      TimeService.configureForTesting(clock: () => now);
      addTearDown(TimeService.resetForTesting);

      final signedToken = key.signToken({
        'v': 2,
        'kind': 'outpass',
        'sub': '11111111-1111-4111-8111-111111111111',
        'pass_id': '22222222-2222-4222-8222-222222222222',
        'kid': key.kid,
        'nbf': nbf,
        'exp': exp,
        'name': 'Gate Sync Resident',
        'room': '301',
      });

      final fakeStore = _FakeOfflineSyncService();
      var signingKeyFetches = 0;
      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/signing_keys')) {
          signingKeyFetches++;
          return http.Response(
            jsonEncode([
              {
                'kid': key.kid,
                'public_key_b64': key.publicKeyEntry.publicKeyB64,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response('[]', 200, request: request);
      });
      final client = await createTestClient(tester, transport);
      final controller = _FakeScannerController();
      final api = _DecodeOverrideRealVerifyApi(signedToken);
      await tester.runAsync(
        () => HostelRustBridge.instance.verifySignedQr(
          token: 'legacy-warmup',
          keys: const [],
          nowUnixS: 0,
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              client: client,
              controller: controller,
              offlineSyncService: fakeStore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(signingKeyFetches, 1);

        controller.emitFrame();
        // FRB replies via a native RawReceivePort into FakeAsync's microtask queue;
        // interleave short real waits with pump() until verification completes.
        for (var i = 0; i < 100 && !api.verifyDone.isCompleted; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        await tester.pumpAndSettle();
        expect(
          api.lastOutcome?.valid,
          isTrue,
          reason:
              'decodeCalls=${api.decodeCalls} verifyCalls=${api.verifyCalls} reason=${api.lastOutcome?.reason}',
        );

        expect(find.text('Verified Offline'), findsOneWidget);
        expect(
          find.textContaining('22222222-2222-4222-8222-222222222222'),
          findsOneWidget,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  Future<SupabaseClient> createSignedInTestClient(
    WidgetTester tester,
    MockClient transport, {
    String userId = 'warden-1',
    String sessionId = 'sess-gate-1',
  }) async {
    final client = await createTestClient(tester, transport);
    String encode(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value)));
    final token =
        '${encode({'alg': 'HS256'})}.'
        '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 4102444800})}.AA';
    await tester.runAsync(
      () => client.auth.setInitialSession(
        jsonEncode({
          'access_token': token,
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      ),
    );
    return client;
  }

  testWidgets(
    'allows warden offline check-in for valid SN2 outpass when AppConnectivityScope is offline and rejects Digital ID',
    (tester) async {
      final transport = MockClient(
        (request) async => http.Response('[]', 200, request: request),
      );
      final client = await createSignedInTestClient(tester, transport);
      final fakeStore = _FakeOfflineSyncService();
      final controller = _FakeScannerController();
      var kind = 'id';
      String? passId;
      final api = _FakeRustApi(
        onVerify: (_) async => QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: kind,
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: passId,
        ),
      );
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.none],
        changes: const Stream.empty(),
      );
      connectivity.start();
      await tester.pump();
      final expectedScope = StudentReadCache.scopeFor(
        client.auth.currentSession,
      )!;

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: AppConnectivityScope(
              connectivity: connectivity,
              child: GateScannerScreen(
                api: api,
                verifier: OutpassVerifierService(api: api),
                controller: controller,
                client: client,
                offlineSyncService: fakeStore,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Digital ID (`kind == 'id'`) cannot be marked completed.
        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.id.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();
        expect(find.text('Verified Offline'), findsOneWidget);
        expect(find.text('Mark Completed'), findsNothing);

        // Valid SN2 outpass while offline exposes Mark Completed even with _onlinePass == null.
        kind = 'outpass';
        passId = '22222222-2222-4222-8222-222222222222';
        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.outpass.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();
        expect(find.text('Verified Offline'), findsOneWidget);
        expect(find.text('Mark Completed'), findsOneWidget);

        await tester.ensureVisible(find.text('Mark Completed'));
        await tester.tap(find.text('Mark Completed'));
        await tester.pumpAndSettle();

        expect(fakeStore.enqueued, hasLength(1));
        expect(fakeStore.enqueued.single.scope, expectedScope);
        expect(
          fakeStore.enqueued.single.opId,
          'gate_complete:22222222-2222-4222-8222-222222222222',
        );
        expect(fakeStore.enqueued.single.opType, 'gate_pass_complete');
        expect(fakeStore.enqueued.single.payload, {
          'pass_id': '22222222-2222-4222-8222-222222222222',
        });
        expect(
          find.text('Saved offline — will sync when online'),
          findsAtLeastNWidgets(1),
        );
        expect(find.text('Mark Completed'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        connectivity.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'queues gate_pass_complete when Look Up Online or Mark Completed hits transport failure',
    (tester) async {
      final transport = MockClient((request) async {
        throw http.ClientException('socket closed');
      });
      final client = await createSignedInTestClient(tester, transport);
      final fakeStore = _FakeOfflineSyncService();
      final controller = _FakeScannerController();
      final api = _FakeRustApi(
        onVerify: (_) async => const QrVerificationOutcome(
          valid: true,
          reason: 'ok',
          kind: 'outpass',
          subjectId: '11111111-1111-4111-8111-111111111111',
          passId: '33333333-3333-4333-8333-333333333333',
        ),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: GateScannerScreen(
              api: api,
              verifier: OutpassVerifierService(api: api),
              controller: controller,
              client: client,
              offlineSyncService: fakeStore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('manual-token-input')),
          'SN2.timeout.sig',
        );
        await tester.ensureVisible(find.text('Verify Code'));
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        expect(find.text('Mark Completed'), findsNothing);

        await tester.ensureVisible(find.text('Look Up Online'));
        await tester.tap(find.text('Look Up Online'));
        await tester.pumpAndSettle();

        // Lookup failed with transport error -> offline check-in CTA is unlocked.
        expect(find.text('Mark Completed'), findsOneWidget);

        await tester.ensureVisible(find.text('Mark Completed'));
        await tester.tap(find.text('Mark Completed'));
        await tester.pumpAndSettle();

        expect(fakeStore.enqueued, hasLength(1));
        expect(
          fakeStore.enqueued.single.opId,
          'gate_complete:33333333-3333-4333-8333-333333333333',
        );
        expect(fakeStore.enqueued.single.opType, 'gate_pass_complete');
        expect(
          find.text('Saved offline — will sync when online'),
          findsAtLeastNWidgets(1),
        );
        expect(find.text('Mark Completed'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );
}
