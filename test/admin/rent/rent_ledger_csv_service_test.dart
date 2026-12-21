import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_csv_service.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/shared/utils/csv_export_saver_io.dart';

class _RecordingCsvRustApi implements HostelRustApi {
  _RecordingCsvRustApi({
    required this.computeAvailable,
    this.ensureComputeThrowsUnsupported = false,
    this.exportThrowsUnsupported = false,
    this.exportError,
  });

  final bool computeAvailable;
  final bool ensureComputeThrowsUnsupported;
  final bool exportThrowsUnsupported;
  final Object? exportError;
  final String cannedCsv = 'rust-csv-sentinel\r\n';

  int ensureCalls = 0;
  int exportCalls = 0;
  List<LedgerCsvRowInput>? lastRows;

  @override
  bool get isNativeAvailable => false;

  @override
  bool get isComputeAvailable => computeAvailable;

  @override
  bool get isOfflineStoreAvailable => false;

  @override
  Future<bool> ensureComputeAvailable() async {
    ensureCalls++;
    if (ensureComputeThrowsUnsupported) {
      throw UnsupportedError('WASM disabled');
    }
    return computeAvailable;
  }

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async {
    exportCalls++;
    lastRows = rows;
    if (exportThrowsUnsupported) {
      throw UnsupportedError('WASM export unsupported');
    }
    if (exportError != null) {
      throw exportError!;
    }
    return cannedCsv;
  }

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
  }) async => AvatarAssetPair(fullPng: bytes, thumbPng: bytes);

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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final unsortedResidents = <Map<String, dynamic>>[
    {'id': 'r-202', 'name': '=IMPORTXML()', 'room_no': '202', 'bed_no': 'B'},
    {'id': 'r-101b', 'name': 'Bala', 'room_no': '101', 'bed_no': 2},
    {'id': 'r-101a', 'name': 'Asha', 'room_no': '101', 'bed_no': 'A'},
    {'id': 'r-unbilled', 'name': '  +SUM(1,2)', 'room_no': '101', 'bed_no': ''},
  ];
  final invoices = <String, Map<String, dynamic>>{
    'r-202': {
      'amount_due': 8500,
      'amount_paid': 0,
      'due_date': '2026-12-08',
      'status': 'pending',
      'payment_method': 'upi',
      'upi_reference': 'UTR,123',
    },
    'r-101b': {
      'amount_due': 8500.5,
      'amount_paid': 4000,
      'due_date': '2026-12-08',
      'status': 'partial',
      'payment_method': 'Cash',
    },
    'r-101a': {
      'amount_due': 9000,
      'amount_paid': 9000,
      'due_date': '2026-12-08',
      'status': 'paid',
      'payment_method': 'UPI',
      'upi_reference': 'A\u0000B',
    },
  };

  test('buildRows sorts canonically and normalizes invoice fields', () {
    final rows = RentLedgerCsvService.buildRows(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
    );

    expect(
      rows.map((r) => r.residentId).toList(),
      // '101' / '-' ('') -> '101' / '1' ('A') -> '101' / '2' (2) -> '202' / '2' ('B')
      ['r-unbilled', 'r-101a', 'r-101b', 'r-202'],
    );

    expect(rows[0].bedNo, '');
    expect(rows[0].status, 'unbilled');
    expect(rows[0].amountDue, '');
    expect(rows[0].amountPaid, '');
    expect(rows[0].dueDate, '');

    expect(rows[1].bedNo, '1');
    expect(rows[1].status, 'paid');
    expect(rows[1].amountDue, '9000.00');
    expect(rows[1].amountPaid, '9000.00');
    expect(rows[1].dueDate, '2026-12-08');

    expect(rows[2].status, 'partial');
    expect(rows[2].amountDue, '8500.50');
    expect(rows[2].amountPaid, '4000.00');

    expect(rows[3].bedNo, '2');
    expect(rows[3].status, 'pending');
    expect(rows[3].upiReference, 'UTR,123');
  });

  test('buildCsv delegates to HostelRustApi when compute is available and falls back only when unavailable/unsupported', () async {
    final wasmApi = _RecordingCsvRustApi(computeAvailable: true);
    final delegated = await RentLedgerCsvService.buildCsv(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: wasmApi,
    );
    expect(wasmApi.ensureCalls, 1);
    expect(wasmApi.exportCalls, 1);
    expect(delegated, wasmApi.cannedCsv);
    expect(wasmApi.lastRows, hasLength(4));

    final unavailableApi = _RecordingCsvRustApi(computeAvailable: false);
    final fallbackUnavailable = await RentLedgerCsvService.buildCsv(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: unavailableApi,
    );
    expect(unavailableApi.ensureCalls, 1);
    expect(unavailableApi.exportCalls, 0);
    expect(
      fallbackUnavailable,
      startsWith(RentLedgerCsvService.ledgerCsvHeader),
    );

    final unsupportedApi = _RecordingCsvRustApi(
      computeAvailable: true,
      exportThrowsUnsupported: true,
    );
    final fallbackUnsupported = await RentLedgerCsvService.buildCsv(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: unsupportedApi,
    );
    expect(unsupportedApi.exportCalls, 1);
    expect(fallbackUnsupported, fallbackUnavailable);

    final unsupportedEnsureApi = _RecordingCsvRustApi(
      computeAvailable: false,
      ensureComputeThrowsUnsupported: true,
    );
    final fallbackEnsureUnsupported = await RentLedgerCsvService.buildCsv(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: unsupportedEnsureApi,
    );
    expect(unsupportedEnsureApi.ensureCalls, 1);
    expect(unsupportedEnsureApi.exportCalls, 0);
    expect(fallbackEnsureUnsupported, fallbackUnavailable);

    final failingApi = _RecordingCsvRustApi(
      computeAvailable: true,
      exportError: StateError('unexpected failure'),
    );
    await expectLater(
      () => RentLedgerCsvService.buildCsv(
        monthLabel: 'December 2026',
        residents: unsortedResidents,
        invoicesByResidentId: invoices,
        api: failingApi,
      ),
      throwsStateError,
    );
  });

  test(
    'pure-Dart fallback matches native Rust hostel_core output byte-for-byte',
    () async {
      final vectorResidents = <Map<String, dynamic>>[
        {'id': 'v1', 'name': '=cmd', 'room_no': '101', 'bed_no': '1'},
        {'id': 'v2', 'name': '+1+1', 'room_no': '101', 'bed_no': '2'},
        {'id': 'v3', 'name': '-2-3', 'room_no': '101', 'bed_no': '3'},
        {'id': 'v4', 'name': '@SUM(A1)', 'room_no': '101', 'bed_no': '4'},
        {'id': 'v5', 'name': '\t=1', 'room_no': '102', 'bed_no': '1'},
        {'id': 'v6', 'name': '\r+1', 'room_no': '102', 'bed_no': '2'},
        {'id': 'v7', 'name': '  =SUM(A1)', 'room_no': '102', 'bed_no': '3'},
        {'id': 'v8', 'name': '\n@foo', 'room_no': '102', 'bed_no': '4'},
        {'id': 'v9', 'name': 'O"Brien, Jr.', 'room_no': '103', 'bed_no': '1'},
        {'id': 'v10', 'name': 'A\u0000B', 'room_no': '103', 'bed_no': '2'},
      ];
      final nativeCsv = await RentLedgerCsvService.buildCsv(
        monthLabel: 'December 2026',
        residents: vectorResidents,
        invoicesByResidentId: invoices,
        api: HostelRustBridge.instance,
      );
      final fallbackCsv = await RentLedgerCsvService.buildCsv(
        monthLabel: 'December 2026',
        residents: vectorResidents,
        invoicesByResidentId: invoices,
        api: _RecordingCsvRustApi(computeAvailable: false),
      );
      expect(fallbackCsv, nativeCsv);
      expect(nativeCsv, contains("'=cmd"));
      expect(nativeCsv, contains("'+1+1"));
      expect(nativeCsv, contains("'-2-3"));
      expect(nativeCsv, contains("'@SUM(A1)"));
      expect(nativeCsv, contains("'\t=1"));
      expect(nativeCsv, contains("\"'\\r+1\"".replaceAll('\\r', '\r')));
      expect(nativeCsv, contains("'  =SUM(A1)"));
      expect(nativeCsv, contains("\"'\n@foo\""));
      expect(nativeCsv, contains("\"O\"\"Brien, Jr.\""));
      expect(nativeCsv, contains('AB'));
    },
  );

  test('exportAndSave sanitizes filename, saves via hook, and handles MissingPluginException', () async {
    final tempDir = await Directory.systemTemp.createTemp('csv_service_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final result = await RentLedgerCsvService.exportAndSave(
      monthLabel: ' December 2026! ',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: _RecordingCsvRustApi(computeAvailable: false),
      fileSaver: ({required filename, required csvContent}) async {
        final file = File('${tempDir.path}/$filename');
        await file.writeAsString(csvContent, flush: true);
        return file.path;
      },
    );

    expect(result.filename, 'sabaris_nest_rent_ledger_december_2026.csv');
    expect(result.rowCount, 4);
    expect(result.savedPath, isNotNull);
    expect(await File(result.savedPath!).readAsString(), result.csv);

    final noPlugin = await RentLedgerCsvService.exportAndSave(
      monthLabel: 'December 2026',
      residents: const [],
      invoicesByResidentId: const {},
      api: _RecordingCsvRustApi(computeAvailable: false),
      fileSaver: ({required filename, required csvContent}) async {
        throw MissingPluginException('No path_provider in unit test');
      },
    );
    expect(noPlugin.savedPath, isNull);
    expect(noPlugin.saveError, isNull);
    expect(noPlugin.rowCount, 0);
    expect(noPlugin.csv, '${RentLedgerCsvService.ledgerCsvHeader}\r\n');

    final diskError = await RentLedgerCsvService.exportAndSave(
      monthLabel: 'December 2026',
      residents: unsortedResidents,
      invoicesByResidentId: invoices,
      api: _RecordingCsvRustApi(computeAvailable: false),
      fileSaver: ({required filename, required csvContent}) async {
        throw const FileSystemException('Disk full');
      },
    );
    expect(diskError.savedPath, isNull);
    expect(diskError.saveError, isA<FileSystemException>());
    expect(diskError.rowCount, 4);
    expect(diskError.csv, contains('Asha'));
  });

  test('sanitizedFilename and IO saver guard traversal, non-ASCII, and dot segments', () async {
    expect(
      RentLedgerCsvService.sanitizedFilename('../../C:\\evil:name'),
      'sabaris_nest_rent_ledger_c_evil_name.csv',
    );
    expect(
      RentLedgerCsvService.sanitizedFilename('日本語'),
      'sabaris_nest_rent_ledger_ledger.csv',
    );
    expect(sanitizeCsvExportFilename('.'), 'export.csv');
    expect(sanitizeCsvExportFilename('..'), 'export.csv');
    expect(sanitizeCsvExportFilename('...'), 'export.csv');
    expect(sanitizeCsvExportFilename('   '), 'export.csv');
    expect(
      sanitizeCsvExportFilename('../../C:\\evil:name'),
      '.._.._C__evil_name',
    );

    final tempDir = await Directory.systemTemp.createTemp('csv_dot_guard_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    for (final dotName in const ['.', '..', '   ']) {
      final saved = await savePlatformCsvExportFile(
        filename: dotName,
        csvContent: 'header\r\n',
        directoryProvider: () async => tempDir,
      );
      expect(saved, '${tempDir.path}${Platform.pathSeparator}export.csv');
      expect(await File(saved!).readAsString(), 'header\r\n');
    }
  });
}
