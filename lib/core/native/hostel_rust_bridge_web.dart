import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    if (dart.library.js_interop) 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_web.dart'
    show PlatformInt64Util;

import 'api.dart' as frb_api;
import 'api/bulk_pdf.dart' as bulk_pdf_api;
import 'api/csv_export.dart' as csv_export_api;
import 'api/imaging.dart' as imaging_api;
import 'api/qr_crypto.dart' as qr_crypto_api;
import 'api/receipt_pdf.dart' as receipt_pdf_api;
import 'api/scanner.dart' as scanner_api;
import 'frb_generated.dart';
import 'hostel_rust_bridge.dart';
import 'hostel_rust_bridge_validation.dart';

/// Creates the Web [HostelRustApi] backed lazily by pure-Rust WebAssembly for
/// compute modules while keeping SQLCipher offline storage disabled.
HostelRustApi createPlatformHostelRustApi() => _WebHostelRustApi();

/// Web does not execute inside the IO `flutter test` VM harness.
bool get isPlatformFlutterTest => false;

/// Creates an isolated Web [HostelRustApi] instance for unit testing.
HostelRustApi createWebHostelRustApiForTesting({
  Future<void> Function()? initCore,
  Duration initTimeout = const Duration(seconds: 10),
}) => _WebHostelRustApi(initCore: initCore, initTimeout: initTimeout);

/// Web has no local SQLite file store to delete.
Future<void> deletePlatformOfflineStoreFiles(String dbPath) async {}

final class _WebHostelRustApi implements HostelRustApi {
  _WebHostelRustApi({
    Future<void> Function()? initCore,
    this.initTimeout = const Duration(seconds: 10),
  }) : _initCore = initCore ?? HostelRustCore.init;

  final Future<void> Function() _initCore;
  final Duration initTimeout;

  bool _wasmReady = false;
  bool _initAttempted = false;
  Future<bool>? _initFuture;

  @override
  bool get isNativeAvailable => false;

  @override
  bool get isComputeAvailable => _wasmReady;

  @override
  bool get isOfflineStoreAvailable => false;

  @override
  Future<bool> ensureComputeAvailable() {
    if (_wasmReady) {
      return Future<bool>.value(true);
    }
    if (!_initAttempted && HostelRustCore.instance.initialized) {
      _wasmReady = true;
      return Future<bool>.value(true);
    }
    return _initFuture ??= _initWasm();
  }

  Future<bool> _initWasm() async {
    _initAttempted = true;
    var timedOut = false;
    try {
      final initTask = _initCore();
      unawaited(
        initTask.then((_) {
          if (timedOut && HostelRustCore.instance.initialized) {
            HostelRustCore.dispose();
          }
        }, onError: (_, _) {}),
      );
      // Bound wait time because FRB's web loader awaits script.onLoad without
      // listening to script.onError if pkg/hostel_core.js fails to load (404).
      await initTask.timeout(
        initTimeout,
        onTimeout: () {
          timedOut = true;
          throw TimeoutException('WASM initialization timed out.', initTimeout);
        },
      );
      _wasmReady = true;
    } catch (_) {
      _wasmReady = false;
      if (HostelRustCore.instance.initialized) {
        HostelRustCore.dispose();
      }
    }
    return _wasmReady;
  }

  @override
  Future<String> ping() async {
    if (!await ensureComputeAvailable()) {
      return 'hostel_core:web-unavailable';
    }
    return frb_api.coreHealthPing();
  }

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async {
    validateAvatarPngBytes(bytes);
    if (!await ensureComputeAvailable()) return bytes;
    return imaging_api.optimizeAvatarPng(
      rawBytes: bytes,
      maxDimension: maxDimension,
    );
  }

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async {
    if (!await ensureComputeAvailable()) {
      throw UnsupportedError('RGBA avatar optimization is unavailable on Web.');
    }
    validateAvatarRgbaArgs(
      rgbaBytes: rgbaBytes,
      width: width,
      height: height,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    final pair = await imaging_api.optimizeAvatarRgba(
      rgbaBytes: rgbaBytes,
      width: width,
      height: height,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    return AvatarAssetPair(fullPng: pair.fullPng, thumbPng: pair.thumbPng);
  }

  @override
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async {
    if (!await ensureComputeAvailable()) {
      throw UnsupportedError(
        'Avatar thumbnail optimization is unavailable on Web.',
      );
    }
    validateAvatarPngPairArgs(
      bytes,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    final pair = await imaging_api.optimizeAvatarPngPair(
      rawBytes: bytes,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    return AvatarAssetPair(fullPng: pair.fullPng, thumbPng: pair.thumbPng);
  }

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async {
    if (token.length > maxSignedQrTokenBytes) {
      return const QrVerificationOutcome(valid: false, reason: 'malformed');
    }
    if (!await ensureComputeAvailable()) {
      return const QrVerificationOutcome(
        valid: false,
        reason: 'native_unavailable',
      );
    }
    final outcome = await qr_crypto_api.verifySignedQr(
      token: token,
      keys: [
        for (final key in keys)
          qr_crypto_api.PublicKeyEntry(
            kid: key.kid,
            publicKeyB64: key.publicKeyB64,
          ),
      ],
      revokedIds: revokedIds,
      nowUnixS: PlatformInt64Util.from(nowUnixS),
      maxSkewS: PlatformInt64Util.from(maxSkewS),
    );
    return QrVerificationOutcome(
      valid: outcome.valid,
      reason: outcome.reason,
      kind: outcome.kind,
      subjectId: outcome.subjectId,
      passId: outcome.passId,
      expiresAtUnix: outcome.expiresAtUnix?.toInt(),
    );
  }

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async {
    if (!await ensureComputeAvailable()) return null;
    validateDecodeLumaArgs(
      lumaBytes,
      width: width,
      height: height,
      rowStride: rowStride,
    );
    final decoded = await scanner_api.decodeLumaFrame(
      lumaBytes: lumaBytes,
      width: width,
      height: height,
      rowStride: rowStride,
    );
    if (decoded == null) return null;
    return DecodedBarcodeFrame(
      format: decoded.format,
      rawText: decoded.rawText,
    );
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
    if (!await ensureComputeAvailable()) return null;
    final crop = validateDecodeBgraArgs(
      bgraBytes,
      width: width,
      height: height,
      rowStride: rowStride,
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropWidth: cropWidth,
      cropHeight: cropHeight,
    );
    final decoded = await scanner_api.decodeBgraFrame(
      bgraBytes: bgraBytes,
      width: width,
      height: height,
      rowStride: rowStride,
      crop: crop,
    );
    if (decoded == null) return null;
    return DecodedBarcodeFrame(
      format: decoded.format,
      rawText: decoded.rawText,
    );
  }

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
  }) async {
    if (!await ensureComputeAvailable()) {
      throw UnsupportedError('Bulk Rust PDF export is unavailable on Web.');
    }
    validateBulkRentLedgerPdfArgs(
      reportJson: reportJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
    return bulk_pdf_api.buildBulkRentLedgerPdf(
      reportJson: reportJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
  }

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async {
    if (!await ensureComputeAvailable()) {
      throw UnsupportedError('Receipt Rust PDF export is unavailable on Web.');
    }
    validateReceiptPdfArgs(
      receiptJson: receiptJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
    return receipt_pdf_api.buildReceiptPdf(
      receiptJson: receiptJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
  }

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async {
    final mappedRows = validateAndMapRentLedgerCsvRows(rows);
    if (!await ensureComputeAvailable()) {
      throw UnsupportedError('Rent ledger CSV export is unavailable on Web.');
    }
    return csv_export_api.exportRentLedgerCsv(rows: mappedRows);
  }
}
