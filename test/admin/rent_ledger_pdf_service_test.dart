import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_models.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RentLedgerPdfService.build generates valid PDF bytes for ledger summary and residents', () async {
    const residents = [
      {'id': 'r1', 'name': 'Asha Devi', 'room_no': '101', 'bed_no': '1'},
      {'id': 'r2', 'name': 'Bala Kumar', 'room_no': '102', 'bed_no': 'A'},
      {'id': 'r3', 'name': 'Chitra', 'room_no': '201', 'bed_no': '2'},
    ];
    const invoices = {
      'r1': {
        'id': 'inv-1',
        'resident_id': 'r1',
        'amount_due': 8500,
        'amount_paid': 8500,
        'room_rent': 5500,
        'mess_charges': 3000,
        'status': 'paid',
        'payment_method': 'UPI',
        'upi_reference': 'UTR123456',
      },
      'r2': {
        'id': 'inv-2',
        'resident_id': 'r2',
        'amount_due': 9000,
        'amount_paid': 4000,
        'status': 'partial',
        'payment_method': 'Cash',
      },
    };

    final summary = RentLedgerSummary.compute(
      residents: residents,
      invoicesByResidentId: invoices,
    );

    final bytes = await RentLedgerPdfService.build(
      monthLabel: 'December 2026',
      summary: summary,
      residents: residents,
      invoicesByResidentId: invoices,
      generatedAt: DateTime.utc(2026, 12, 18, 10, 30),
    );

    expect(bytes, isNotEmpty);
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
  });
}
