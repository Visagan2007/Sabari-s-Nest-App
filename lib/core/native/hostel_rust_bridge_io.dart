import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'api.dart' as frb_api;
import 'api/bulk_pdf.dart' as bulk_pdf_api;
import 'api/csv_export.dart' as csv_export_api;
import 'api/imaging.dart' as imaging_api;
import 'api/offline_store.dart' as offline_store_api;
import 'api/qr_crypto.dart' as qr_crypto_api;
import 'api/receipt_pdf.dart' as receipt_pdf_api;
import 'api/scanner.dart' as scanner_api;
import 'frb_generated.dart';
import 'hostel_rust_bridge.dart';
import 'hostel_rust_bridge_validation.dart';

/// Creates the IO/native [HostelRustApi] backed by `hostel_core`.
HostelRustApi createPlatformHostelRustApi() => _IoHostelRustApi();

/// Whether the process is running inside `flutter test`.
bool get isPlatformFlutterTest =>
    Platform.environment.containsKey('FLUTTER_TEST');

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

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => isComputeAvailable;

  Future<void> _ensureInitialized() {
    if (HostelRustCore.instance.initialized) {
      return Future<void>.value();
    }
    return _initFuture ??= HostelRustCore.init().whenComplete(() {
      _initFuture = null;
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
    validateAvatarPngBytes(bytes);
    await _ensureInitialized();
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
    validateAvatarRgbaArgs(
      rgbaBytes: rgbaBytes,
      width: width,
      height: height,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    await _ensureInitialized();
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
    validateAvatarPngPairArgs(
      bytes,
      maxDimension: maxDimension,
      thumbDimension: thumbDimension,
    );
    await _ensureInitialized();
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
    validateDecodeLumaArgs(
      lumaBytes,
      width: width,
      height: height,
      rowStride: rowStride,
    );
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
    await _ensureInitialized();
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
    validateOfflineScopeAndCollection(scope: scope, collection: collection);
    if (rowsJson.length > maxOfflineBatchBytes) {
      throw ArgumentError.value(
        rowsJson.length,
        'rowsJson.length',
        'Batch JSON exceeds $maxOfflineBatchBytes bytes.',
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
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    validateOfflineRecordBatch(
      scope: scope,
      collection: collection,
      rows: rows,
    );
    await _ensureInitialized();
    return offline_store_api.upsertRecordsTyped(
      scope: scope,
      collection: collection,
      rows: [
        for (final row in rows)
          offline_store_api.OfflineRecordInput(
            id: row.id,
            searchText: row.searchText,
            payloadJson: row.payloadJson,
            updatedAtMs: row.updatedAtMs,
          ),
      ],
    );
  }

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    validateOfflineScopeAndCollection(scope: scope, collection: collection);
    await _ensureInitialized();
    return offline_store_api.searchRecords(
      scope: scope,
      collection: collection,
      query: query,
      limit: limit.clamp(1, 200),
    );
  }

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    validateOfflineScopeAndCollection(scope: scope, collection: collection);
    await _ensureInitialized();
    final hits = await offline_store_api.searchRecordsTyped(
      scope: scope,
      collection: collection,
      query: query,
      limit: limit.clamp(1, 200),
    );
    return [
      for (final hit in hits)
        OfflineRecordHit(
          id: hit.id,
          payloadJson: hit.payloadJson,
          updatedAtMs: hit.updatedAtMs,
        ),
    ];
  }

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    validateOfflineRecordKey(
      scope: scope,
      collection: collection,
      recordId: recordId,
    );
    await _ensureInitialized();
    final hit = await offline_store_api.getRecordExact(
      scope: scope,
      collection: collection,
      recordId: recordId,
    );
    if (hit == null) return null;
    return OfflineRecordHit(
      id: hit.id,
      payloadJson: hit.payloadJson,
      updatedAtMs: hit.updatedAtMs,
    );
  }

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    validateOfflineRecordKey(
      scope: scope,
      collection: collection,
      recordId: recordId,
    );
    await _ensureInitialized();
    await offline_store_api.deleteRecord(
      scope: scope,
      collection: collection,
      recordId: recordId,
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
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    await _ensureInitialized();
    await offline_store_api.replaceMutation(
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
    validateBulkRentLedgerPdfArgs(
      reportJson: reportJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
    await _ensureInitialized();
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
    validateReceiptPdfArgs(
      receiptJson: receiptJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
    await _ensureInitialized();
    return receipt_pdf_api.buildReceiptPdf(
      receiptJson: receiptJson,
      fontRegularBytes: fontRegularBytes,
      fontBoldBytes: fontBoldBytes,
    );
  }

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async {
    final mappedRows = validateAndMapRentLedgerCsvRows(rows);
    await _ensureInitialized();
    return csv_export_api.exportRentLedgerCsv(rows: mappedRows);
  }
}
