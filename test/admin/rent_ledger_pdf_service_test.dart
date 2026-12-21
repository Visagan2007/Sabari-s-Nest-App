import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_models.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_pdf_service.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';

class _RecordingPdfRustApi implements HostelRustApi {
  _RecordingPdfRustApi({
    required this.isNativeAvailable,
    bool? isComputeAvailable,
    bool? isOfflineStoreAvailable,
    this.shouldThrow = false,
  }) : isComputeAvailable = isComputeAvailable ?? isNativeAvailable,
       isOfflineStoreAvailable = isOfflineStoreAvailable ?? isNativeAvailable;

  @override
  final bool isNativeAvailable;
  @override
  final bool isComputeAvailable;
  @override
  final bool isOfflineStoreAvailable;
  final bool shouldThrow;

  @override
  Future<bool> ensureComputeAvailable() async => isComputeAvailable;

  int buildBulkPdfCalls = 0;
  String? lastReportJson;
  int? lastRegularFontLength;
  int? lastBoldFontLength;

  final Uint8List sentinelPdf = Uint8List.fromList(
    ascii.encode('%PDF-1.7\n%rust-sentinel\n%%EOF\n'),
  );

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async {
    buildBulkPdfCalls++;
    lastReportJson = reportJson;
    lastRegularFontLength = fontRegularBytes.length;
    lastBoldFontLength = fontBoldBytes.length;
    if (shouldThrow) {
      throw StateError('Simulated native PDF error');
    }
    return sentinelPdf;
  }

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => sentinelPdf;

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async => '';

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
}

({
  List<Map<String, dynamic>> residents,
  Map<String, Map<String, dynamic>> invoices,
  RentLedgerSummary summary,
})
_makeLedgerFixture(int count) {
  final residents = <Map<String, dynamic>>[];
  final invoices = <String, Map<String, dynamic>>{};
  for (var i = 0; i < count; i++) {
    final id = 'r$i';
    residents.add({
      'id': id,
      'name': 'Resident $i',
      'room_no': '${100 + (i ~/ 4)}',
      'bed_no': '${(i % 4) + 1}',
    });
    if (i % 3 != 2) {
      invoices[id] = {
        'id': 'inv-$i',
        'resident_id': id,
        'amount_due': 8500,
        'amount_paid': i % 3 == 0 ? 8500 : 4000,
        'status': i % 3 == 0 ? 'paid' : 'partial',
        'payment_method': i % 3 == 0 ? 'UPI' : 'Cash',
        if (i % 3 == 0) 'upi_reference': 'UTR$i',
      };
    }
  }
  final summary = RentLedgerSummary.compute(
    residents: residents,
    invoicesByResidentId: invoices,
  );
  return (residents: residents, invoices: invoices, summary: summary);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RentLedgerPdfService.build delegates even a 5-resident ledger to Rust when native is available', () async {
    final fakeApi = _RecordingPdfRustApi(isNativeAvailable: true);
    final fixture = _makeLedgerFixture(5);

    final bytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: fixture.summary,
      residents: fixture.residents,
      invoicesByResidentId: fixture.invoices,
      generatedAt: DateTime.utc(2026, 12, 18, 10, 30),
      api: fakeApi,
    );

    expect(RentLedgerPdfService.rustBulkThreshold, 0);
    expect(fakeApi.buildBulkPdfCalls, 1);
    expect(bytes, fakeApi.sentinelPdf);
    expect(fakeApi.lastRegularFontLength, greaterThan(100000));
    expect(fakeApi.lastBoldFontLength, greaterThan(100000));

    final payload = jsonDecode(fakeApi.lastReportJson!) as Map<String, dynamic>;
    expect(payload['month_label'], 'December 2026');
    expect((payload['rows'] as List<dynamic>).length, 5);
    expect((payload['summary'] as Map<String, dynamic>)['residents_count'], 5);
  });

  test('RentLedgerPdfService.build delegates to Rust when residents exceed 100 and native is available', () async {
    final fakeApi = _RecordingPdfRustApi(isNativeAvailable: true);
    final fixture = _makeLedgerFixture(101);

    final bytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: fixture.summary,
      residents: fixture.residents,
      invoicesByResidentId: fixture.invoices,
      generatedAt: DateTime.utc(2026, 12, 18, 10, 30),
      api: fakeApi,
    );

    expect(fakeApi.buildBulkPdfCalls, 1);
    expect(bytes, fakeApi.sentinelPdf);
    expect(fakeApi.lastRegularFontLength, greaterThan(100000));
    expect(fakeApi.lastBoldFontLength, greaterThan(100000));

    final payload = jsonDecode(fakeApi.lastReportJson!) as Map<String, dynamic>;
    expect(payload['month_label'], 'December 2026');
    expect((payload['rows'] as List<dynamic>).length, 101);
    expect(
      (payload['summary'] as Map<String, dynamic>)['residents_count'],
      101,
    );
    expect(
      ((payload['summary'] as Map<String, dynamic>)['collected_display']
          as String),
      contains('\u20B9'),
    );
  });

  test('RentLedgerPdfService.build falls back cleanly to Dart PDF on Web and when native throws', () async {
    final fixture = _makeLedgerFixture(105);

    final webApi = _RecordingPdfRustApi(isNativeAvailable: false);
    final webBytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: fixture.summary,
      residents: fixture.residents,
      invoicesByResidentId: fixture.invoices,
      generatedAt: DateTime.utc(2026, 12, 18, 10, 30),
      api: webApi,
    );
    expect(webApi.buildBulkPdfCalls, 0);
    expect(ascii.decode(webBytes.take(5).toList()), '%PDF-');

    final failingApi = _RecordingPdfRustApi(
      isNativeAvailable: true,
      shouldThrow: true,
    );
    final fallbackBytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: fixture.summary,
      residents: fixture.residents,
      invoicesByResidentId: fixture.invoices,
      generatedAt: DateTime.utc(2026, 12, 18, 10, 30),
      api: failingApi,
    );
    expect(failingApi.buildBulkPdfCalls, 1);
    expect(fallbackBytes, isNot(equals(failingApi.sentinelPdf)));
    expect(ascii.decode(fallbackBytes.take(5).toList()), '%PDF-');
  });

  test('RentLedgerPdfService.buildAnnualBundle delegates to Rust when available and falls back cleanly', () async {
    final oct = _makeLedgerFixture(3);
    final nov = _makeLedgerFixture(5);
    final entries = [
      (
        monthLabel: 'October 2026',
        summary: oct.summary,
        residents: oct.residents,
        invoicesByResidentId: oct.invoices,
      ),
      (
        monthLabel: 'November 2026',
        summary: nov.summary,
        residents: nov.residents,
        invoicesByResidentId: nov.invoices,
      ),
    ];

    final fakeApi = _RecordingPdfRustApi(isNativeAvailable: true);
    final bytes = await RentLedgerPdfService.buildAnnualBundle(
      entries: entries,
      generatedAt: DateTime.utc(2026, 12, 20, 9, 0),
      api: fakeApi,
    );

    expect(fakeApi.buildBulkPdfCalls, 1);
    expect(bytes, fakeApi.sentinelPdf);
    final payload = jsonDecode(fakeApi.lastReportJson!) as Map<String, dynamic>;
    final sections = payload['sections'] as List<dynamic>;
    expect(sections.length, 2);
    expect(
      (sections[0] as Map<String, dynamic>)['month_label'],
      'October 2026',
    );
    expect(
      (sections[1] as Map<String, dynamic>)['month_label'],
      'November 2026',
    );

    final webApi = _RecordingPdfRustApi(isNativeAvailable: false);
    final webBytes = await RentLedgerPdfService.buildAnnualBundle(
      entries: entries,
      generatedAt: DateTime.utc(2026, 12, 20, 9, 0),
      api: webApi,
    );
    expect(webApi.buildBulkPdfCalls, 0);
    expect(ascii.decode(webBytes.take(5).toList()), '%PDF-');

    final failingApi = _RecordingPdfRustApi(
      isNativeAvailable: true,
      shouldThrow: true,
    );
    final fallbackBytes = await RentLedgerPdfService.buildAnnualBundle(
      entries: entries,
      generatedAt: DateTime.utc(2026, 12, 20, 9, 0),
      api: failingApi,
    );
    expect(failingApi.buildBulkPdfCalls, 1);
    expect(ascii.decode(fallbackBytes.take(5).toList()), '%PDF-');
  });

  test('RentLedgerPdfService delegates to Rust on Web WASM profile (compute true, offline store false)', () async {
    final fixture = _makeLedgerFixture(4);
    final wasmApi = _RecordingPdfRustApi(
      isNativeAvailable: false,
      isComputeAvailable: true,
      isOfflineStoreAvailable: false,
    );

    final monthlyBytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: fixture.summary,
      residents: fixture.residents,
      invoicesByResidentId: fixture.invoices,
      generatedAt: DateTime.utc(2026, 12, 20, 10, 0),
      api: wasmApi,
    );
    expect(wasmApi.buildBulkPdfCalls, 1);
    expect(monthlyBytes, wasmApi.sentinelPdf);

    final annualBytes = await RentLedgerPdfService.buildAnnualBundle(
      entries: [
        (
          monthLabel: 'December 2026',
          summary: fixture.summary,
          residents: fixture.residents,
          invoicesByResidentId: fixture.invoices,
        ),
      ],
      generatedAt: DateTime.utc(2026, 12, 20, 10, 0),
      api: wasmApi,
    );
    expect(wasmApi.buildBulkPdfCalls, 2);
    expect(annualBytes, wasmApi.sentinelPdf);
  });
}
