import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/account_role.dart';
import 'package:hostel_admin/shared/lazy_indexed_stack.dart';
import 'package:hostel_admin/shared/refresh_coordinator.dart';
import 'package:hostel_admin/shared/time_service.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';

void main() {
  group('IST dates and instants', () {
    test(
      'selected evening converts to actual UTC rather than UTC wall time',
      () {
        final departure = TimeService.utcFromIst(2026, 10, 7, 18, 30);
        expect(departure.toIso8601String(), '2026-10-07T13:00:00.000Z');
        expect(
          TimeService.toIstWallClock(departure),
          DateTime.utc(2026, 10, 7, 18, 30),
        );
      },
    );
    test('IST midnight rolls over the UTC date', () {
      expect(
        TimeService.utcFromIst(2026, 10, 8, 0, 15),
        DateTime.utc(2026, 10, 7, 18, 45),
      );
      expect(
        TimeService.parseIst('2026-10-07T23:30:00Z'),
        DateTime.utc(2026, 10, 8, 5),
      );
    });
    test('offset timestamps identify the same instant', () {
      expect(
        TimeService.parseIst('2026-10-07T18:30:00+05:30'),
        TimeService.parseIst('2026-10-07T13:00:00Z'),
      );
      expect(TimeService.parseIst('bad date'), isNull);
    });
  });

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

  group('refresh concurrency', () {
    test(
      'a burst shares the running read and queues exactly one follow-up',
      () async {
        final gates = [Completer<void>(), Completer<void>()];
        var calls = 0;
        final refresh = RefreshCoordinator(() => gates[calls++].future);
        final first = refresh.refresh();
        for (var i = 0; i < 20; i++) {
          expect(identical(refresh.refresh(), first), isTrue);
        }
        expect(calls, 1);
        gates[0].complete();
        await Future<void>.delayed(Duration.zero);
        expect(calls, 2);
        gates[1].complete();
        await first;
        expect(calls, 2);
        refresh.dispose();
      },
    );
    test('a failed read still runs a queued successful refresh', () async {
      final firstRead = Completer<void>();
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) await firstRead.future;
      });
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      firstRead.completeError(StateError('offline'));
      await request;
      expect(calls, 2);
      refresh.dispose();
    });
    test('errors propagate and a retry can succeed', () async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) throw StateError('offline');
      });
      await expectLater(refresh.refresh(), throwsStateError);
      await refresh.refresh();
      expect(calls, 2);
      refresh.dispose();
    });
    testWidgets('debounces events and cancels scheduled work on dispose', (
      tester,
    ) async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        calls++;
      });
      for (var i = 0; i < 20; i++) {
        refresh.schedule();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1);
      refresh.schedule();
      refresh.dispose();
      await tester.pump(const Duration(seconds: 1));
      await refresh.refresh();
      expect(calls, 1);
    });
    test('dispose prevents a queued follow-up', () async {
      final gate = Completer<void>();
      var calls = 0;
      final refresh = RefreshCoordinator(() {
        calls++;
        return gate.future;
      });
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      refresh.dispose();
      gate.complete();
      await request;
      expect(calls, 1);
    });
  });

  test('staff roles are explicit and normalized', () {
    expect(isStaffRole(' WARDEN '), isTrue);
    expect(isStaffRole('professional'), isFalse);
    expect(isStaffRole(null), isFalse);
  });

  testWidgets(
    'tabs initialize only on visit and keep state with hidden tickers off',
    (tester) async {
      final starts = <String>[];
      Widget stack(int index) => MaterialApp(
        home: LazyIndexedStack(
          index: index,
          children: [
            _Probe('home', starts),
            _Probe('room', starts),
            _Probe('payments', starts),
          ],
        ),
      );
      await tester.pumpWidget(stack(0));
      expect(starts, ['home']);
      await tester.tap(find.text('home:0'));
      await tester.pump();
      expect(find.text('home:1'), findsOneWidget);
      await tester.pumpWidget(stack(1));
      expect(starts, ['home', 'room']);
      final hiddenHome = tester.element(
        find.text('home:1', skipOffstage: false),
      );
      expect(TickerMode.valuesOf(hiddenHome).enabled, isFalse);
      await tester.pumpWidget(stack(0));
      expect(starts, ['home', 'room']);
      expect(find.text('home:1'), findsOneWidget);
    },
  );
}

class _Probe extends StatefulWidget {
  const _Probe(this.label, this.starts);
  final String label;
  final List<String> starts;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  var count = 0;
  @override
  void initState() {
    super.initState();
    widget.starts.add(widget.label);
  }

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => count++),
    child: Text('${widget.label}:$count'),
  );
}
