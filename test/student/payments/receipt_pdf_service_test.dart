import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/receipt_pdf_service.dart';

class _RecordingReceiptRustApi implements HostelRustApi {
  _RecordingReceiptRustApi({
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

  int buildReceiptPdfCalls = 0;
  String? lastReceiptJson;
  int? lastRegularFontLength;
  int? lastBoldFontLength;

  final Uint8List sentinelPdf = Uint8List.fromList(
    ascii.encode('%PDF-1.7\n%rust-receipt-sentinel\n%%EOF\n'),
  );

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async {
    buildReceiptPdfCalls++;
    lastReceiptJson = receiptJson;
    lastRegularFontLength = fontRegularBytes.length;
    lastBoldFontLength = fontBoldBytes.length;
    if (shouldThrow) {
      throw StateError('Simulated native receipt PDF error');
    }
    return sentinelPdf;
  }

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

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => sentinelPdf;
}

List<String> _decodedPdfStreams(Uint8List bytes) {
  final pdf = latin1.decode(bytes);
  final streams = <String>[];
  for (final match in RegExp(
    r'stream\r?\n([\s\S]*?)\r?\nendstream',
  ).allMatches(pdf)) {
    final raw = latin1.encode(match.group(1)!);
    try {
      streams.add(latin1.decode(zlib.decode(raw)));
    } on FormatException {
      streams.add(latin1.decode(raw));
    }
  }
  return streams;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ReceiptPdfService.resetForTesting();
    TimeService.resetForTesting();
  });

  test(
    'receipt embeds both bundled Noto fonts and rupees without HTTP',
    () async {
      var networkAttempts = 0;
      final bytes = await HttpOverrides.runZoned(
        () => ReceiptPdfService.build(
          RentInvoice.fromJson(const {
            'id': 'invoice-font-test',
            'amount_due': 100.75,
            'amount_paid': 25.50,
            'month_year': 'October 2026',
            'due_date': '2026-10-31',
            'status': 'partial',
          }),
          const ResidentProfile(name: 'Resident', roomNo: '101', bedNo: 'A'),
        ),
        createHttpClient: (_) {
          networkAttempts++;
          throw StateError('Receipt generation must use bundled font assets.');
        },
      );

      final pdf = latin1.decode(bytes);
      expect(pdf.startsWith('%PDF-'), isTrue);
      expect(
        pdf.contains('/FontFile2'),
        isTrue,
        reason: 'TrueType font embedding',
      );
      expect(
        pdf.contains('NotoSans-Regular'),
        isTrue,
        reason: 'Regular Noto font',
      );
      expect(pdf.contains('NotoSans-Bold'), isTrue, reason: 'Bold Noto font');

      // Inspect the PDF's ToUnicode maps, including compressed streams. This
      // rejects the Helvetica/Rs. fallback even if generation itself succeeds.
      final unicodeMaps = _decodedPdfStreams(bytes)
          .where((contents) => contents.contains('beginbfchar'))
          .toList();
      expect(unicodeMaps, hasLength(2));
      expect(unicodeMaps.every((map) => map.contains('<20B9>')), isTrue);
      expect(networkAttempts, 0);
    },
  );

  test(
    'paid and itemized breakdown invoices produce valid PDF documents',
    () async {
      final paidBytes = await ReceiptPdfService.build(
        RentInvoice.fromJson(const {
          'id': 'paid-invoice-1234',
          'amount_due': 8500,
          'amount_paid': 8500,
          'status': 'paid',
          'month_year': 'September 2026',
          'due_date': '2026-09-07',
          'room_rent': 6500,
          'mess_charges': 2000,
        }),
        const ResidentProfile(name: 'Paid Resident', roomNo: '202', bedNo: 'B'),
      );
      expect(latin1.decode(paidBytes).startsWith('%PDF-'), isTrue);
      expect(paidBytes.length, greaterThan(1000));

      final breakdownUnpaidBytes = await ReceiptPdfService.build(
        RentInvoice.fromJson(const {
          'id': 'due-invoice-5678',
          'amount_due': 9000,
          'amount_paid': 1000,
          'status': 'partial',
          'month_year': 'October 2026',
          'due_date': '2026-10-07',
          'room_rent': 7000,
          'mess_charges': 2000,
        }),
        const ResidentProfile(name: 'Due Resident', roomNo: '103', bedNo: '1'),
      );
      expect(latin1.decode(breakdownUnpaidBytes).startsWith('%PDF-'), isTrue);
      expect(breakdownUnpaidBytes.length, greaterThan(1000));
    },
  );

  test(
    'offline font load failure falls back cleanly and recovers on next build',
    () async {
      ReceiptPdfService.resetForTesting();
      ReceiptPdfService.fontLoader = (_) async {
        throw StateError('Simulated offline bundle failure');
      };

      final fallbackBytes = await ReceiptPdfService.build(
        RentInvoice.fromJson(const {
          'id': 'offline-fallback',
          'amount_due': 500,
          'amount_paid': 0,
          'month_year': 'October 2026',
        }),
        const ResidentProfile(name: 'Offline Resident'),
      );
      final fallbackPdf = latin1.decode(fallbackBytes);
      expect(fallbackPdf.startsWith('%PDF-'), isTrue);
      expect(fallbackPdf.contains('/FontFile2'), isFalse);

      // Restore font loader — cached null must have been cleared so Noto recovers.
      ReceiptPdfService.fontLoader = rootBundle.load;
      final recoveredBytes = await ReceiptPdfService.build(
        RentInvoice.fromJson(const {
          'id': 'recovered-noto',
          'amount_due': 500,
          'amount_paid': 0,
          'month_year': 'October 2026',
        }),
        const ResidentProfile(name: 'Recovered Resident'),
      );
      final recoveredPdf = latin1.decode(recoveredBytes);
      expect(recoveredPdf.contains('/FontFile2'), isTrue);
      expect(recoveredPdf.contains('NotoSans-Regular'), isTrue);
    },
  );

  test('decoded fallback PDF streams include accurate PAID, OVERDUE, PARTIAL, DUE labels, breakdowns, and QR gating', () async {
    TimeService.configureForTesting(
      clock: () => DateTime.utc(2026, 10, 15, 6, 0),
    );
    // Force built-in Helvetica fallback so PDF streams contain readable ASCII
    // text strings without TrueType CID glyph encoding.
    ReceiptPdfService.fontLoader = (_) async {
      throw StateError('Force ASCII Helvetica stream inspection');
    };

    Future<String> buildText(RentInvoice inv, ResidentProfile profile) async {
      final bytes = await ReceiptPdfService.build(inv, profile);
      final streams = _decodedPdfStreams(bytes).join('\n');
      return RegExp(r'\[\((.*?)\)\]TJ')
          .allMatches(streams)
          .map(
            (m) => m
                .group(1)!
                .replaceAll(r"\'", "'")
                .replaceAll(r'\(', '(')
                .replaceAll(r'\)', ')'),
          )
          .join(' ');
    }

    const resident = ResidentProfile(
      name: 'Asha Rao',
      roomNo: '101',
      bedNo: 'A',
    );

    final paidText = await buildText(
      RentInvoice.fromJson(const {
        'id': 'inv-paid-01',
        'amount_due': 8500,
        'amount_paid': 8500,
        'status': 'paid',
        'month_year': 'September 2026',
        'room_rent': 6500,
        'mess_charges': 2000,
      }),
      resident,
    );
    expect(paidText, contains('Official Rent Receipt'));
    expect(paidText, contains('PAID'));
    expect(paidText, contains('Total paid'));
    expect(paidText, contains('Room rent & maintenance'));
    expect(paidText, contains('Mess & dining'));
    expect(paidText, contains('Amount received'));
    expect(paidText, contains('Rs. 8,500'));
    expect(paidText, isNot(contains('Scan with any UPI app to pay.')));

    final overdueText = await buildText(
      RentInvoice.fromJson(const {
        'id': 'inv-over-02',
        'amount_due': 9000,
        'amount_paid': 0,
        'status': 'pending',
        'month_year': 'October 2026',
        'due_date': '2026-10-05',
      }),
      resident,
    );
    expect(overdueText, contains('Rent Invoice'));
    expect(overdueText, contains('OVERDUE'));
    expect(overdueText, contains('Balance due'));
    expect(overdueText, contains('Due date'));
    expect(overdueText, contains('Rent, room & mess (consolidated)'));
    expect(overdueText, isNot(contains('Amount received')));
    expect(overdueText, contains('Scan with any UPI app to pay.'));

    final dueText = await buildText(
      RentInvoice.fromJson(const {
        'id': 'inv-due-03',
        'amount_due': 7000,
        'amount_paid': 0,
        'status': 'pending',
        'month_year': 'October 2026',
        'due_date': '2026-10-25',
      }),
      resident,
    );
    expect(dueText, contains('DUE'));
    expect(dueText, contains('Balance due'));
    expect(dueText, contains('Scan with any UPI app to pay.'));

    final partialText = await buildText(
      RentInvoice.fromJson(const {
        'id': 'inv-part-04',
        'amount_due': 7000,
        'amount_paid': 2000,
        'status': 'partial',
        'month_year': 'October 2026',
        'due_date': '2026-10-25',
      }),
      resident,
    );
    expect(partialText, contains('PARTIAL'));
    expect(partialText, contains('Amount received'));
    expect(partialText, contains('Rs. 5,000'));
  });

  test('delegates to HostelRustApi.buildReceiptPdf when native is available and fonts load', () async {
    TimeService.configureForTesting(
      clock: () => DateTime.utc(2026, 10, 15, 6, 0),
    );
    final fakeApi = _RecordingReceiptRustApi(isNativeAvailable: true);
    final invoice = RentInvoice.fromJson(const {
      'id': 'inv-rust-01',
      'amount_due': 9000,
      'amount_paid': 1000,
      'status': 'partial',
      'month_year': 'October 2026',
      'due_date': '2026-10-05',
      'room_rent': 7000,
      'mess_charges': 2000,
    });
    const resident = ResidentProfile(
      name: 'Asha Rao',
      roomNo: '101',
      bedNo: 'A',
    );

    final bytes = await ReceiptPdfService.build(
      invoice,
      resident,
      api: fakeApi,
    );
    expect(fakeApi.buildReceiptPdfCalls, 1);
    expect(bytes, fakeApi.sentinelPdf);
    expect(fakeApi.lastRegularFontLength, greaterThan(100000));
    expect(fakeApi.lastBoldFontLength, greaterThan(100000));
    final payload =
        jsonDecode(fakeApi.lastReceiptJson!) as Map<String, dynamic>;
    expect(payload['status_label'], 'OVERDUE');
    expect(payload['has_breakdown'], isTrue);
    expect(payload['total_value_text'], contains('₹'));
    expect(payload['qr_data'], startsWith('upi://pay?'));

    // Web/unavailable skips Rust and falls back to Dart PDF.
    final webApi = _RecordingReceiptRustApi(isNativeAvailable: false);
    final webBytes = await ReceiptPdfService.build(
      invoice,
      resident,
      api: webApi,
    );
    expect(webApi.buildReceiptPdfCalls, 0);
    expect(latin1.decode(webBytes).startsWith('%PDF-'), isTrue);

    // Native throw falls back transparently to Dart PDF.
    final failingApi = _RecordingReceiptRustApi(
      isNativeAvailable: true,
      shouldThrow: true,
    );
    final fallbackBytes = await ReceiptPdfService.build(
      invoice,
      resident,
      api: failingApi,
    );
    expect(failingApi.buildReceiptPdfCalls, 1);
    expect(fallbackBytes, isNot(equals(failingApi.sentinelPdf)));
    expect(latin1.decode(fallbackBytes).startsWith('%PDF-'), isTrue);

    // Web WASM profile (compute true, offline store false) delegates to Rust.
    ReceiptPdfService.resetForTesting();
    final wasmApi = _RecordingReceiptRustApi(
      isNativeAvailable: false,
      isComputeAvailable: true,
      isOfflineStoreAvailable: false,
    );
    final wasmBytes = await ReceiptPdfService.build(
      invoice,
      resident,
      api: wasmApi,
    );
    expect(wasmApi.buildReceiptPdfCalls, 1);
    expect(wasmBytes, wasmApi.sentinelPdf);

    // Offline font load failure skips Rust and uses Helvetica fallback.
    ReceiptPdfService.resetForTesting();
    ReceiptPdfService.fontLoader = (_) async {
      throw StateError('Offline font failure');
    };
    final offlineApi = _RecordingReceiptRustApi(isNativeAvailable: true);
    final offlineBytes = await ReceiptPdfService.build(
      invoice,
      resident,
      api: offlineApi,
    );
    expect(offlineApi.buildReceiptPdfCalls, 0);
    final offlinePdf = latin1.decode(offlineBytes);
    expect(offlinePdf.startsWith('%PDF-'), isTrue);
    expect(offlinePdf.contains('/FontFile2'), isFalse);
  });

  test(
    'share returns platform bool result with sanitized PDF filename',
    () async {
      const channel = MethodChannel('net.nfet.printing');
      String? lastFilename;
      var shareReturn = 1;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'sharePdf') {
              final args = call.arguments as Map<dynamic, dynamic>;
              lastFilename = args['name'] as String?;
              return shareReturn;
            }
            return null;
          });
      try {
        final inv = RentInvoice.fromJson(const {
          'id': '../secret/id-99',
          'amount_due': 100,
          'amount_paid': 100,
          'status': 'paid',
        });
        expect(
          await ReceiptPdfService.share(inv, ResidentProfile.empty),
          isTrue,
        );
        expect(lastFilename, 'INV-SECRETID.pdf');

        shareReturn = 0;
        expect(
          await ReceiptPdfService.share(inv, ResidentProfile.empty),
          isFalse,
        );
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
    },
  );
}
