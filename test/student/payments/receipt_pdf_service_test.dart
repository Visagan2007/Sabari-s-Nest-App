import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/receipt_pdf_service.dart';

List<String> _decodedPdfStreams(Uint8List bytes) {
  final pdf = latin1.decode(bytes);
  final streams = <String>[];
  for (final match in RegExp(
    r'stream\n([\s\S]*?)\nendstream',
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
