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
      expect(Money.format(100.00000000000001), '₹100');
      expect(Money.format(100.1 + 200.2), '₹300.30');
      expect(Money.format(-0.0), '₹0');
      expect(Money.format(0.001), '₹0');
    });

    test('paise arithmetic eliminates float drift and -0.0 balances', () {
      final inv = invoice({
        'amount_due': 0.1 + 0.2,
        'amount_paid': 0.3,
        'room_rent': 0.1,
        'mess_charges': 0.2,
      });
      expect(inv.isPaid, isTrue);
      expect(inv.outstanding, 0);
      expect(inv.hasBreakdown, isTrue);

      final negZero = invoice({'amount_due': -0.0, 'amount_paid': -0.0});
      expect(negZero.amountDue.isNegative, isFalse);
      expect(negZero.amountPaid.isNegative, isFalse);

      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          invoice({'id': 'a', 'amount_due': 0.1 + 0.2, 'amount_paid': 0.3}),
        ],
        profile: ResidentProfile.empty,
      );
      expect(snapshot.hasDues, isFalse);
      expect(snapshot.totalDue, 0);

      final subPaiseRpc = PaymentsSnapshot.compute(
        invoices: [
          invoice({'id': 'b', 'amount_due': 10}),
        ],
        profile: ResidentProfile.empty,
        totalDue: 0.001,
      );
      expect(subPaiseRpc.hasDues, isFalse);
      expect(subPaiseRpc.totalDue, 0);
    });

    test('date parsing trims ISO calendar strings and rejects non-date 10-char text', () {
      final trimmed = invoice({'due_date': '  2026-10-08  '});
      expect(trimmed.dueDate, DateTime.utc(2026, 10, 8));

      final blank = invoice({'due_date': '   ', 'created_at': ''});
      expect(blank.dueDate, isNull);
      expect(blank.createdAt, isNull);

      final garbageTenChars = invoice({'due_date': '1234567890'});
      expect(garbageTenChars.dueDate, isNull);
    });

    test(
      'dueStatus and oldestUnpaid prioritize dated and overdue invoices',
      () {
        final datedVsUndated = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'undated-old-created',
              'amount_due': 100,
              'created_at': '2026-08-01T00:00:00Z',
            }),
            invoice({
              'id': 'dated-upcoming',
              'amount_due': 100,
              'due_date': '2026-10-15',
              'created_at': '2026-10-01T00:00:00Z',
            }),
          ],
          profile: ResidentProfile.empty,
        );
        expect(datedVsUndated.oldestUnpaid?.id, 'dated-upcoming');
        expect(
          datedVsUndated.dueStatus(DateTime.utc(2026, 10, 10)).label,
          'Due in 5d (15 Oct)',
        );

        final undatedOverdueWithPendingDated = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'pending-dated',
              'amount_due': 100,
              'due_date': '2026-10-20',
            }),
            invoice({
              'id': 'explicit-overdue',
              'amount_due': 100,
              'status': 'overdue',
            }),
          ],
          profile: ResidentProfile.empty,
        );
        expect(
          undatedOverdueWithPendingDated.dueStatus(DateTime.utc(2026, 10, 10)),
          isA<DueStatus>()
              .having((s) => s.tone, 'tone', DueTone.overdue)
              .having((s) => s.label, 'label', 'Overdue'),
        );

        final pastDueBeatsUndatedOverdue = PaymentsSnapshot.compute(
          invoices: [
            invoice({'id': 'explicit', 'amount_due': 100, 'status': 'overdue'}),
            invoice({
              'id': 'past-due',
              'amount_due': 100,
              'due_date': '2026-10-05',
            }),
          ],
          profile: ResidentProfile.empty,
        );
        expect(
          pastDueBeatsUndatedOverdue
              .dueStatus(DateTime.utc(2026, 10, 10))
              .label,
          'Overdue by 5d',
        );
      },
    );

    test(
      'dueStatus covers dueToday, upcoming, and noDueDate states accurately',
      () {
        final dueToday = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'today',
              'amount_due': 200,
              'due_date': '2026-10-10',
            }),
          ],
          profile: ResidentProfile.empty,
        );
        final todayStatus = dueToday.dueStatus(DateTime.utc(2026, 10, 10));
        expect(todayStatus.tone, DueTone.dueToday);
        expect(todayStatus.label, 'Due Today');

        final dueSoon = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'tomorrow',
              'amount_due': 200,
              'due_date': '2026-10-11',
            }),
          ],
          profile: ResidentProfile.empty,
        );
        final soonStatus = dueSoon.dueStatus(DateTime.utc(2026, 10, 10));
        expect(soonStatus.tone, DueTone.upcoming);
        expect(soonStatus.label, 'Due in 1d (11 Oct)');

        final undated = PaymentsSnapshot.compute(
          invoices: [
            invoice({'id': 'undated', 'amount_due': 200}),
          ],
          profile: ResidentProfile.empty,
        );
        final undatedStatus = undated.dueStatus(DateTime.utc(2026, 10, 10));
        expect(undatedStatus.tone, DueTone.noDueDate);
        expect(undatedStatus.label, 'Payment Pending');
      },
    );

    test('invalid calendar dates and malformed timestamps parse to null', () {
      for (final badDate in [
        '2026-02-30',
        '2026-04-31',
        '2026-13-01',
        'not-a-timestamp',
        '2026-10-08T99:00',
        '2026-02-30T10:00:00Z',
        '2026-10-08T12:60:00Z',
      ]) {
        final row = invoice({'due_date': badDate, 'created_at': badDate});
        expect(row.dueDate, isNull, reason: 'due_date=$badDate');
        expect(row.createdAt, isNull, reason: 'created_at=$badDate');
      }

      final spaceTimestamp = invoice({'created_at': '2026-10-08 18:30:00Z'});
      expect(spaceTimestamp.createdAt, DateTime.utc(2026, 10, 9));
    });

    test(
      'Money formatting/rounding and ResidentProfile/billingLabel edges',
      () {
        expect(Money.format(double.nan), '₹0');
        expect(Money.format(double.infinity), '₹0');
        expect(Money.format(double.negativeInfinity), '₹0');
        expect(Money.format(100.005), '₹100.01');
        expect(Money.format(99.999), '₹100');
        expect(Money.format(10000000), '₹1,00,00,000');
        expect(Money.fromPaise(500), isA<int>().having((v) => v, 'int', 5));
        expect(Money.fromPaise(550), 5.5);

        expect(ResidentProfile.fromJson(null), ResidentProfile.empty);
        final parsedProfile = ResidentProfile.fromJson(const {
          'name': '   ',
          'room_no': ' 202 ',
          'bed_no': ' b ',
          'deposit_paid': 'TRUE',
          'security_deposit': '5000',
        });
        expect(parsedProfile.name, 'Student');
        expect(parsedProfile.depositPaid, isTrue);
        expect(parsedProfile.securityDeposit, 5000);
        expect(parsedProfile.roomBedLabel, '202 / Bed 2');

        final clearedSnapshot = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'paid-1',
              'amount_due': 100,
              'amount_paid': 100,
              'status': 'paid',
            }),
          ],
          profile: parsedProfile,
        );
        expect(
          clearedSnapshot.billingLabel(DateTime.utc(2026, 10, 10)),
          'October 2026',
        );
        expect(clearedSnapshot.primaryInvoice?.id, 'paid-1');

        final multiUnpaid = PaymentsSnapshot.compute(
          invoices: [
            invoice({
              'id': 'oct',
              'amount_due': 100,
              'due_date': '2026-10-15',
              'month_year': 'October 2026',
            }),
            invoice({
              'id': 'sep',
              'amount_due': 100,
              'due_date': '2026-09-15',
              'month_year': 'September 2026',
            }),
          ],
          profile: parsedProfile,
        );
        expect(
          multiUnpaid.billingLabel(DateTime.utc(2026, 10, 10)),
          'September 2026 +1 more',
        );
      },
    );
  });
}
