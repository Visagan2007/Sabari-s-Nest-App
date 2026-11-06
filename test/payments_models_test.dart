import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';

void main() {
  group('rent regressions', () {
    RentInvoice invoice(Map<String, dynamic> row) =>
        RentInvoice.fromJson({'id': 'test', ...row});

    test(
      'paid legacy row with a partial amount records the full settlement',
      () {
        final row = invoice({
          'amount_due': 8500.50,
          'amount_paid': 1000.25,
          'status': 'Paid',
        });
        expect(row.settled, 8500.50);
        expect(row.outstanding, 0);
      },
    );
    test('overpayment does not erase a different invoice balance', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          invoice({'amount_due': 100.50, 'amount_paid': 20.25, 'status': null}),
          invoice({'amount_due': 50, 'amount_paid': 75, 'status': 'pending'}),
        ],
        profile: ResidentProfile.empty,
      );
      expect(snapshot.totalDue, 80.25);
      expect(snapshot.totalPaid, 95.25);
      expect(snapshot.paid.length, 1);
      expect(snapshot.unpaid.length, 1);
    });
    test('oldest unpaid invoice controls overdue badge', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          invoice({'id': 'new', 'amount_due': 100, 'due_date': '2026-10-15'}),
          invoice({'id': 'old', 'amount_due': 100, 'due_date': '2026-09-30'}),
        ],
        profile: ResidentProfile.empty,
      );
      expect(snapshot.oldestUnpaid?.id, 'old');
      expect(
        snapshot.dueStatus(DateTime.utc(2026, 10, 7)).label,
        'Overdue by 7d',
      );
    });
    test('cleared invoice cannot remain overdue', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          invoice({
            'amount_due': 100,
            'amount_paid': 100,
            'due_date': '2026-09-01',
          }),
        ],
        profile: ResidentProfile.empty,
      );
      expect(
        snapshot.dueStatus(DateTime.utc(2026, 10, 7)).tone,
        DueTone.cleared,
      );
    });
    test('partial payments do not display an unallocated full breakdown', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          invoice({
            'amount_due': 100,
            'amount_paid': 25,
            'room_rent': 80,
            'mess_charges': 20,
          }),
        ],
        profile: ResidentProfile.empty,
      );
      expect(snapshot.dueRoomRent, isNull);
      expect(snapshot.dueMessCharges, isNull);
    });
    test('date columns stay calendar dates; timestamps use IST', () {
      final row = invoice({
        'due_date': '2026-10-08',
        'created_at': '2026-10-07T23:30:00Z',
      });
      expect(row.dueDate, DateTime.utc(2026, 10, 8));
      expect(row.createdAt, DateTime.utc(2026, 10, 8, 5));
    });
    test(
      'an incomplete or mismatched breakdown is not presented as the full bill',
      () {
        expect(
          invoice({'amount_due': 100, 'room_rent': 80}).hasBreakdown,
          isFalse,
        );
        expect(
          invoice({'amount_due': 100, 'room_rent': 80, 'mess_charges': 10})
              .hasBreakdown,
          isFalse,
        );
        expect(
          invoice({'amount_due': 100, 'room_rent': 80, 'mess_charges': 20})
              .hasBreakdown,
          isTrue,
        );
      },
    );
    test('currency formatting preserves paise and Indian grouping', () {
      expect(Money.format(123456.75), '₹1,23,456.75');
      expect(Money.format(8500), '₹8,500');
    });
  });
}
