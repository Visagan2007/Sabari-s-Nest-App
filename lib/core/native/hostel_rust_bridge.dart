import 'dart:typed_data';

import 'hostel_rust_bridge_web.dart'
    if (dart.library.io) 'hostel_rust_bridge_io.dart';

/// Maximum encoded avatar payload forwarded over the native FFI bridge (16 MiB).
const int maxAvatarInputBytes = 16 * 1024 * 1024;

/// Maximum signed `SN2.` QR token length forwarded over the native FFI bridge.
const int maxSignedQrTokenBytes = 8192;

/// Maximum barcode camera frame width/height forwarded over the native FFI bridge.
const int maxBarcodeFrameDimension = 4096;

/// Maximum barcode camera frame buffer size forwarded over the native FFI bridge (16 MiB).
const int maxBarcodeFrameBytes = 16 * 1024 * 1024;

/// Maximum serialized bulk PDF report JSON forwarded over the native FFI bridge (16 MiB).
const int maxBulkPdfJsonBytes = 16 * 1024 * 1024;

/// Maximum embedded font buffer size forwarded over the native FFI bridge (16 MiB).
const int maxBulkPdfFontBytes = 16 * 1024 * 1024;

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
  bool get isNativeAvailable;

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

  /// Runs a sanitized FTS5 prefix search scoped strictly to [scope] and [collection].
  ///
  /// Web returns `"[]"`.
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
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
}

/// Platform-aware facade over [HostelRustApi].
final class HostelRustBridge {
  HostelRustBridge._();

  static HostelRustApi? _defaultInstance;
  static HostelRustApi? _testOverride;

  /// Active [HostelRustApi] instance (or the test override if installed).
  static HostelRustApi get instance =>
      _testOverride ?? (_defaultInstance ??= createPlatformHostelRustApi());

  /// Installs or clears a fake [HostelRustApi] for unit and widget tests.
  static void overrideForTesting(HostelRustApi? fake) {
    _testOverride = fake;
  }
}

/// Removes an unreadable encrypted offline SQLite cache and its WAL/SHM sidecars.
///
/// Web is a deterministic no-op without importing `dart:io`.
Future<void> deleteOfflineStoreFiles(String dbPath) =>
    deletePlatformOfflineStoreFiles(dbPath);
