import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'api.dart' as frb_api;
import 'api/bulk_pdf.dart' as bulk_pdf_api;
import 'api/imaging.dart' as imaging_api;
import 'api/offline_store.dart' as offline_store_api;
import 'api/qr_crypto.dart' as qr_crypto_api;
import 'api/scanner.dart' as scanner_api;
import 'frb_generated.dart';
import 'hostel_rust_bridge.dart';

/// Creates the IO/native [HostelRustApi] backed by `hostel_core`.
HostelRustApi createPlatformHostelRustApi() => _IoHostelRustApi();

/// Deletes the offline SQLite cache file and any WAL/SHM sidecars if present.
Future<void> deletePlatformOfflineStoreFiles(String dbPath) async {
  for (final suffix in const ['', '-wal', '-shm']) {
    final file = File('$dbPath$suffix');
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on PathNotFoundException {
      // Already absent.
    }
  }
}

final class _IoHostelRustApi implements HostelRustApi {
  static final _hexKeyPattern = RegExp(r'^[0-9a-fA-F]{64}$');
  Future<void>? _initFuture;

  @override
  bool get isNativeAvailable => true;

  Future<void> _ensureInitialized() {
    if (HostelRustCore.instance.initialized) {
      return Future<void>.value();
    }
    return _initFuture ??= HostelRustCore.init().catchError((Object error) {
      _initFuture = null;
      throw error;
    });
  }

  @override
  Future<String> ping() async {
    await _ensureInitialized();
    return frb_api.coreHealthPing();
  }

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async {
    if (bytes.length > maxAvatarInputBytes) {
      throw ArgumentError.value(
        bytes.length,
        'bytes.length',
        'Avatar input exceeds $maxAvatarInputBytes bytes.',
      );
    }
    await _ensureInitialized();
    return imaging_api.optimizeAvatarPng(
      rawBytes: bytes,
      maxDimension: maxDimension,
    );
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
    await _ensureInitialized();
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
      nowUnixS: nowUnixS,
      maxSkewS: maxSkewS,
    );
    return QrVerificationOutcome(
      valid: outcome.valid,
      reason: outcome.reason,
      kind: outcome.kind,
      subjectId: outcome.subjectId,
      passId: outcome.passId,
      expiresAtUnix: outcome.expiresAtUnix,
    );
  }

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async {
    if (width <= 0 || width > maxBarcodeFrameDimension) {
      throw ArgumentError.value(
        width,
        'width',
        'Frame width must be in 1..$maxBarcodeFrameDimension.',
      );
    }
    if (height <= 0 || height > maxBarcodeFrameDimension) {
      throw ArgumentError.value(
        height,
        'height',
        'Frame height must be in 1..$maxBarcodeFrameDimension.',
      );
    }
    if (rowStride < width || rowStride > maxBarcodeFrameBytes) {
      throw ArgumentError.value(
        rowStride,
        'rowStride',
        'Row stride must be >= width and <= $maxBarcodeFrameBytes.',
      );
    }
    if (lumaBytes.length > maxBarcodeFrameBytes) {
      throw ArgumentError.value(
        lumaBytes.length,
        'lumaBytes.length',
        'Frame buffer exceeds $maxBarcodeFrameBytes bytes.',
      );
    }
    final minRequired = (height - 1) * rowStride + width;
    if (lumaBytes.length < minRequired) {
      throw ArgumentError.value(
        lumaBytes.length,
        'lumaBytes.length',
        'Frame buffer is shorter than required $minRequired bytes.',
      );
    }
    await _ensureInitialized();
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
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {
    if (dbPath.trim().isEmpty) {
      throw ArgumentError.value(dbPath, 'dbPath', 'DB path must be non-empty.');
    }
    if (!_hexKeyPattern.hasMatch(hexKey)) {
      throw ArgumentError('Encryption key must be 64 hexadecimal characters.');
    }
    if (accountScope.trim().isEmpty) {
      throw ArgumentError.value(
        accountScope,
        'accountScope',
        'Account scope must be non-empty.',
      );
    }
    await _ensureInitialized();
    await offline_store_api.initStore(
      dbPath: dbPath,
      hexKey: hexKey,
      accountScope: accountScope,
    );
  }

  @override
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  }) async {
    if (rowsJson.length > maxAvatarInputBytes) {
      throw ArgumentError.value(
        rowsJson.length,
        'rowsJson.length',
        'Batch JSON exceeds $maxAvatarInputBytes bytes.',
      );
    }
    await _ensureInitialized();
    return offline_store_api.upsertRecords(
      scope: scope,
      collection: collection,
      rowsJson: rowsJson,
    );
  }

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    await _ensureInitialized();
    return offline_store_api.searchRecords(
      scope: scope,
      collection: collection,
      query: query,
      limit: limit.clamp(1, 200),
    );
  }

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    await _ensureInitialized();
    await offline_store_api.enqueueMutation(
      scope: scope,
      opId: opId,
      opType: opType,
      payloadJson: payloadJson,
      createdAtMs: createdAtMs,
    );
  }

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async {
    await _ensureInitialized();
    return offline_store_api.peekPendingMutations(
      scope: scope,
      limit: limit.clamp(1, 200),
    );
  }

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {
    await _ensureInitialized();
    await offline_store_api.ackMutation(scope: scope, opId: opId);
  }

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    await _ensureInitialized();
    await offline_store_api.wipeScope(scope: scope);
  }

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async {
    if (reportJson.trim().isEmpty) {
      throw ArgumentError.value(
        reportJson.length,
        'reportJson',
        'Bulk PDF report JSON cannot be empty.',
      );
    }
    if (reportJson.length > maxBulkPdfJsonBytes ||
        (reportJson.length > maxBulkPdfJsonBytes ~/ 3 &&
            utf8.encode(reportJson).length > maxBulkPdfJsonBytes)) {
      throw ArgumentError.value(
        reportJson.length,
        'reportJson.length',
        'Bulk PDF report JSON exceeds $maxBulkPdfJsonBytes bytes.',
      );
    }
    if (fontRegularBytes.isEmpty ||
        fontRegularBytes.length > maxBulkPdfFontBytes) {
      throw ArgumentError.value(
        fontRegularBytes.length,
        'fontRegularBytes.length',
        'Regular font buffer must be in 1..$maxBulkPdfFontBytes bytes.',
      );
    }
    if (fontBoldBytes.isEmpty || fontBoldBytes.length > maxBulkPdfFontBytes) {
      throw ArgumentError.value(
        fontBoldBytes.length,
        'fontBoldBytes.length',
        'Bold font buffer must be in 1..$maxBulkPdfFontBytes bytes.',
      );
    }
    await _ensureInitialized();
    return bulk_pdf_api.buildBulkRentLedgerPdf(
      reportJson: reportJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
  }
}
