import 'dart:typed_data';

import 'hostel_rust_bridge_web.dart'
    if (dart.library.io) 'hostel_rust_bridge_io.dart';

/// Maximum encoded avatar payload forwarded over the native FFI bridge (16 MiB).
const int maxAvatarInputBytes = 16 * 1024 * 1024;

/// Maximum raw RGBA8888 avatar width/height forwarded over the native FFI bridge.
const int maxAvatarDimension = 4096;

/// Maximum raw RGBA8888 avatar buffer size forwarded over the native FFI bridge (64 MiB).
const int maxAvatarRgbaBytes = maxAvatarDimension * maxAvatarDimension * 4;

/// Maximum signed `SN2.` QR token length forwarded over the native FFI bridge.
const int maxSignedQrTokenBytes = 8192;

/// Maximum barcode camera frame width/height forwarded over the native FFI bridge.
const int maxBarcodeFrameDimension = 4096;

/// Maximum barcode camera frame buffer size forwarded over the native FFI bridge (16 MiB).
const int maxBarcodeFrameBytes = 16 * 1024 * 1024;

/// Maximum BGRA8888 camera frame buffer size forwarded over the native FFI bridge (64 MiB).
const int maxBgraFrameBytes = 64 * 1024 * 1024;

/// Maximum serialized bulk PDF report JSON forwarded over the native FFI bridge (16 MiB).
const int maxBulkPdfJsonBytes = 16 * 1024 * 1024;

/// Maximum serialized receipt PDF JSON forwarded over the native FFI bridge (256 KiB).
const int maxReceiptPdfJsonBytes = 256 * 1024;

/// Maximum embedded font buffer size forwarded over the native FFI bridge (16 MiB).
const int maxBulkPdfFontBytes = 16 * 1024 * 1024;

/// Maximum offline cache rows forwarded in a single typed batch upsert.
const int maxOfflineBatchRows = 10000;

/// Maximum aggregate offline cache batch payload bytes forwarded over FFI (16 MiB).
const int maxOfflineBatchBytes = 16 * 1024 * 1024;

/// Maximum rent ledger rows forwarded to CSV export over FFI/WASM.
const int maxCsvExportRows = 10000;

/// Maximum aggregate CSV row payload bytes forwarded over FFI/WASM (16 MiB).
const int maxCsvExportBytes = 16 * 1024 * 1024;

/// Input row for formula-safe RFC 4180 rent ledger CSV export.
final class LedgerCsvRowInput {
  const LedgerCsvRowInput({
    required this.roomNo,
    required this.bedNo,
    required this.residentId,
    required this.residentName,
    required this.monthYear,
    required this.status,
    required this.amountDue,
    required this.amountPaid,
    required this.dueDate,
    required this.paymentMethod,
    required this.upiReference,
  });

  final String roomNo;
  final String bedNo;
  final String residentId;
  final String residentName;
  final String monthYear;
  final String status;
  final String amountDue;
  final String amountPaid;
  final String dueDate;
  final String paymentMethod;
  final String upiReference;

  @override
  int get hashCode => Object.hash(
    roomNo,
    bedNo,
    residentId,
    residentName,
    monthYear,
    status,
    amountDue,
    amountPaid,
    dueDate,
    paymentMethod,
    upiReference,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LedgerCsvRowInput &&
          runtimeType == other.runtimeType &&
          roomNo == other.roomNo &&
          bedNo == other.bedNo &&
          residentId == other.residentId &&
          residentName == other.residentName &&
          monthYear == other.monthYear &&
          status == other.status &&
          amountDue == other.amountDue &&
          amountPaid == other.amountPaid &&
          dueDate == other.dueDate &&
          paymentMethod == other.paymentMethod &&
          upiReference == other.upiReference;
}

/// Input record for typed encrypted offline cache batch upserts.
final class OfflineRecordInput {
  const OfflineRecordInput({
    required this.id,
    required this.searchText,
    required this.payloadJson,
    required this.updatedAtMs,
  });

  final String id;
  final String searchText;
  final String payloadJson;
  final int updatedAtMs;
}

/// Cached record hit returned from typed FTS5 search or exact lookup.
final class OfflineRecordHit {
  const OfflineRecordHit({
    required this.id,
    required this.payloadJson,
    required this.updatedAtMs,
  });

  final String id;
  final String payloadJson;
  final int updatedAtMs;
}

/// Optimized full-resolution and list-thumbnail avatar PNG assets.
final class AvatarAssetPair {
  const AvatarAssetPair({required this.fullPng, required this.thumbPng});

  final Uint8List fullPng;
  final Uint8List thumbPng;
}

/// Barcode payload decoded offline from an 8-bit grayscale camera frame.
final class DecodedBarcodeFrame {
  const DecodedBarcodeFrame({required this.format, required this.rawText});

  /// Strictly `"qr"` or `"code_128"`.
  final String format;
  final String rawText;
}

/// Public Ed25519 verification key entry bundled or synced to the client.
final class QrPublicKeyEntry {
  const QrPublicKeyEntry({required this.kid, required this.publicKeyB64});

  final String kid;

  /// Standard Base64 (RFC 4648) encoded 32-byte Ed25519 verifying key.
  final String publicKeyB64;
}

/// Result of verifying an offline Ed25519-signed `SN2.` outpass or digital ID token.
final class QrVerificationOutcome {
  const QrVerificationOutcome({
    required this.valid,
    required this.reason,
    this.kind,
    this.subjectId,
    this.passId,
    this.expiresAtUnix,
  });

  final bool valid;
  final String reason;
  final String? kind;
  final String? subjectId;
  final String? passId;
  final int? expiresAtUnix;
}

/// Contract for the Sabari's Nest Rust native core (`hostel_core`).
///
/// Implementations live strictly under `lib/core/native/` so `lib/core/`
/// retains zero upward imports and Web builds compile without `dart:ffi`.
abstract interface class HostelRustApi {
  /// Whether the native Rust library is available on the current platform.
  ///
  /// Remains `true` on native IO and `false` on Web for backwards compatibility.
  bool get isNativeAvailable;

  /// Whether pure-Rust compute modules (`imaging`, `qr_crypto`, `scanner`,
  /// `bulk_pdf`, `receipt_pdf`) are currently ready on this platform.
  ///
  /// Always `true` on native IO. On Web this becomes `true` once
  /// [ensureComputeAvailable] initializes the WASM module, or `false` if WASM
  /// failed to load or is unsupported.
  bool get isComputeAvailable;

  /// Whether the encrypted native SQLCipher offline store is available.
  ///
  /// Always `true` on native IO and strictly `false` on Web.
  bool get isOfflineStoreAvailable;

  /// Lazily initializes the Rust compute runtime if needed and reports whether
  /// pure-Rust compute calls can proceed.
  ///
  /// Returns [isComputeAvailable] immediately on native IO and test fakes; on
  /// Web it invokes `HostelRustCore.init()` at most once and caches the result
  /// with a safe `false` fallback on failure.
  Future<bool> ensureComputeAvailable();

  /// Returns `"hostel_core:ok:<semver>"` on native hosts.
  Future<String> ping();

  /// Downscales and optimizes an avatar image into a valid PNG.
  ///
  /// Output dimensions stay within `maxDimension x maxDimension` on native
  /// hosts; Web returns [bytes] untouched.
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  });

  /// Downscales and optimizes a raw RGBA8888 avatar crop into full and
  /// thumbnail PNG assets without an intermediate Dart PNG encode.
  ///
  /// Web throws [UnsupportedError] so callers fall back to Dart PNG encoding.
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  });

  /// Decodes an encoded avatar image once and optimizes it into full and
  /// thumbnail PNG assets.
  ///
  /// Web throws [UnsupportedError] so callers fall back to uploading the
  /// original image without advertising a thumbnail.
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  });

  /// Verifies an offline Ed25519-signed `SN2.` outpass or resident digital ID token.
  ///
  /// Web returns `QrVerificationOutcome(valid: false, reason: 'native_unavailable')`.
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  });

  /// Decodes a QR Code or Code-128 barcode directly from 8-bit luma camera bytes.
  ///
  /// Web returns `null`.
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  });

  /// Decodes a QR Code or Code-128 barcode directly from BGRA8888 camera bytes,
  /// converting only the optional crop region to Rec.601 luma in Rust.
  ///
  /// Web returns `null`.
  Future<DecodedBarcodeFrame?> decodeBgraFrame(
    Uint8List bgraBytes, {
    required int width,
    required int height,
    required int rowStride,
    int? cropLeft,
    int? cropTop,
    int? cropWidth,
    int? cropHeight,
  });

  /// Opens and unlocks the encrypted offline SQLite store (SQLCipher v4 + FTS5).
  ///
  /// Web is a deterministic no-op.
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  });

  /// Atomically upserts cached snapshot records and FTS5 index entries for [scope].
  ///
  /// Web returns `0`.
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  });

  /// Atomically upserts typed cached snapshot records and FTS5 index entries for [scope].
  ///
  /// Web returns `0`.
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  });

  /// Runs a sanitized FTS5 prefix search scoped strictly to [scope] and [collection].
  ///
  /// Web returns `"[]"`.
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  });

  /// Runs a typed sanitized FTS5 prefix search scoped strictly to [scope] and [collection].
  ///
  /// Web returns `const []`.
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  });

  /// Reads a single cached record by exact `(scope, collection, recordId)` key.
  ///
  /// Web returns `null`.
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  });

  /// Deletes a single cached record and its FTS5 index entry by `(scope, collection, recordId)`.
  ///
  /// Web is a deterministic no-op.
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  });

  /// Idempotently queues a pending offline mutation keyed by `(scope, opId)`.
  ///
  /// Web is a deterministic no-op.
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  });

  /// Atomically inserts or replaces a pending offline mutation keyed by
  /// `(scope, opId)`, resetting `attempts` to `0`.
  ///
  /// Web is a deterministic no-op.
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  });

  /// Returns up to [limit] pending offline mutations in FIFO order for [scope].
  ///
  /// Web returns `"[]"`.
  Future<String> peekOfflineMutations({required String scope, int limit = 50});

  /// Removes an acknowledged mutation strictly scoped to `(scope, opId)`.
  ///
  /// Web is a deterministic no-op.
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  });

  /// Atomically wipes all cached rows, FTS5 entries, and queued mutations for [scope].
  ///
  /// Web is a deterministic no-op.
  Future<void> wipeOfflineScope({required String scope});

  /// Builds a multi-page A4 rent ledger PDF in Rust using embedded TTF fonts.
  ///
  /// Web throws [UnsupportedError] so callers fall back to pure-Dart PDF generation.
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  });

  /// Builds an A4 student rent receipt or invoice PDF in Rust using embedded
  /// TTF fonts and vector QR encoding.
  ///
  /// Web throws [UnsupportedError] so callers fall back to pure-Dart PDF generation.
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  });

  /// Formats rent ledger rows into a formula-safe, RFC 4180 CRLF CSV string.
  ///
  /// Runs in Rust on both native IO and WebAssembly when compute is ready.
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows);
}

/// Platform-aware facade over [HostelRustApi].
final class HostelRustBridge {
  HostelRustBridge._();

  static HostelRustApi? _defaultInstance;
  static HostelRustApi? _testOverride;

  /// Active [HostelRustApi] instance (or the test override if installed).
  static HostelRustApi get instance =>
      _testOverride ?? (_defaultInstance ??= createPlatformHostelRustApi());

  /// Whether a test fake is currently installed via [overrideForTesting].
  static bool get hasTestOverride => _testOverride != null;

  /// Installs or clears a fake [HostelRustApi] for unit and widget tests.
  static void overrideForTesting(HostelRustApi? fake) {
    _testOverride = fake;
  }
}

/// Whether the process is running under the `flutter test` VM harness.
bool get isPlatformFlutterTestHost => isPlatformFlutterTest;

/// Removes an unreadable encrypted offline SQLite cache and its WAL/SHM sidecars.
///
/// Web is a deterministic no-op without importing `dart:io`.
Future<void> deleteOfflineStoreFiles(String dbPath) =>
    deletePlatformOfflineStoreFiles(dbPath);
