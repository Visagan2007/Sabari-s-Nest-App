import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/receipt_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
      final unicodeMaps = <String>[];
      for (final stream in RegExp(
        r'stream\n([\s\S]*?)\nendstream',
      ).allMatches(pdf)) {
        final raw = latin1.encode(stream.group(1)!);
        String contents;
        try {
          contents = latin1.decode(zlib.decode(raw));
        } on FormatException {
          contents = latin1.decode(raw);
        }
        if (contents.contains('beginbfchar')) unicodeMaps.add(contents);
      }
      expect(unicodeMaps, hasLength(2));
      expect(unicodeMaps.every((map) => map.contains('<20B9>')), isTrue);
      expect(networkAttempts, 0);
    },
  );
}
