import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_dialogs.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_models.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_repository.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_widgets.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _jsonResponse(
  http.Request request,
  Object? body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

void main() {
  group('RentLedgerRepository', () {
    test('fetchMonthLedger selects newest duplicate invoice, generateSingleInvoice/Missing use upsert select(id), and RPC params match', () async {
      final rpcCalls = <({String fn, Map<String, dynamic> body})>[];
      final upsertUris = <Uri>[];
      var returnSingleCreated = false;

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return _jsonResponse(request, [
            {'id': 'r1', 'name': 'Asha', 'room_no': '101', 'bed_no': '1'},
            {'id': 'r2', 'name': 'Bala', 'room_no': '101', 'bed_no': '2'},
            {'id': '  ', 'name': 'SkipNoId', 'room_no': '101'},
            {'id': 'r3', 'name': 'SkipNoRoom', 'room_no': '   '},
          ]);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          if (request.method == 'POST') {
            upsertUris.add(request.url);
            final decoded = jsonDecode(request.body);
            if (decoded is Map) {
              return _jsonResponse(
                request,
                returnSingleCreated
                    ? [
                        {'id': 'inv-new'},
                      ]
                    : <Object>[],
              );
            }
            return _jsonResponse(request, [
              {'id': 'inv-bulk-1'},
            ]);
          }
          return _jsonResponse(request, [
            {
              'id': 'inv-newest',
              'resident_id': 'r1',
              'amount_due': 9200,
              'amount_paid': 0,
              'status': 'pending',
              'created_at': '2026-10-12T00:00:00Z',
            },
            {
              'id': 'inv-older',
              'resident_id': 'r1',
              'amount_due': 8000,
              'amount_paid': 8000,
              'status': 'paid',
              'created_at': '2026-10-01T00:00:00Z',
            },
          ]);
        }
        if (request.url.path.contains('/rpc/')) {
          rpcCalls.add((
            fn: request.url.pathSegments.last,
            body: Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          ));
          return _jsonResponse(request, null);
        }
        return _jsonResponse(request, <Object>[]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
      );
      final bus = AdminActionsBus.forTesting(
        client: client,
        subscribeTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(() async {
        await bus.dispose();
        await client.dispose();
        transport.close();
      });

      final repo = RentLedgerRepository(client, adminActionsBus: bus);
      final ledger = await repo.fetchMonthLedger('October 2026');
      expect(ledger.residents.map((r) => r['id']), ['r1', 'r2']);
      expect(ledger.invoicesByResidentId['r1']?['id'], 'inv-newest');

      // 0-row upsert -> false, 1-row upsert -> true.
      expect(
        await repo.generateSingleInvoice(
          residentId: 'r1',
          monthYear: 'October 2026',
          amountDue: 8500,
          dueDate: DateTime(2026, 10, 8),
        ),
        isFalse,
      );
      returnSingleCreated = true;
      expect(
        await repo.generateSingleInvoice(
          residentId: 'r2',
          monthYear: 'October 2026',
          amountDue: 8500,
          dueDate: DateTime(2026, 10, 8),
        ),
        isTrue,
      );
      expect(
        await repo.generateMissingInvoices(
          residentIds: const ['r1', 'r2'],
          monthYear: 'October 2026',
          amountDue: 8500,
          dueDate: DateTime(2026, 10, 8),
        ),
        1,
      );
      expect(upsertUris, hasLength(3));
      expect(
        upsertUris.every((u) => u.queryParameters['select'] == 'id'),
        isTrue,
      );

      await repo.markRentPaid('inv-newest');
      await repo.updateResidentFinances(
        residentId: 'r1',
        invoiceId: 'inv-newest',
        rentAmount: 9500.5,
        depositAmount: 10000,
        depositIsPaid: true,
      );
      expect(rpcCalls.length, 2);
      expect(rpcCalls[0].fn, 'mark_rent_paid');
      expect(rpcCalls[0].body, {'invoice_id': 'inv-newest'});
      expect(rpcCalls[1].fn, 'update_resident_finances');
      expect(rpcCalls[1].body, {
        'target_resident_id': 'r1',
        'target_invoice_id': 'inv-newest',
        'rent_amount': 9500.5,
        'deposit_amount': 10000,
        'deposit_is_paid': true,
      });
    });

    test('RentInvoiceMetrics detects partial status and optional breakdown/method metadata', () {
      final partial = RentInvoiceMetrics.fromRow({
        'id': 'inv-p',
        'amount_due': 9000,
        'amount_paid': 3500.50,
        'room_rent': 6000,
        'mess_charges': 3000,
        'status': 'partial',
        'payment_method': 'UPI',
        'upi_reference': 'UTR987',
      });
      expect(partial.hasInvoice, isTrue);
      expect(partial.isPaid, isFalse);
      expect(partial.isPartial, isTrue);
      expect(partial.outstandingPaise, 549950);
      expect(partial.roomRent, 6000);
      expect(partial.messCharges, 3000);
      expect(partial.paymentMethod, 'UPI');
      expect(partial.upiReference, 'UTR987');

      final unpaid = RentInvoiceMetrics.fromRow({
        'id': 'inv-u',
        'amount_due': 9000,
        'amount_paid': 0,
        'status': 'pending',
      });
      expect(unpaid.isPartial, isFalse);

      final paid = RentInvoiceMetrics.fromRow({
        'id': 'inv-d',
        'amount_due': 9000,
        'amount_paid': 9000,
        'status': 'paid',
      });
      expect(paid.isPartial, isFalse);
    });

    test('recordPayment uses record_rent_payment RPC and falls back to direct update if RPC missing', () async {
      final rpcCalls = <({String fn, Map<String, dynamic> body})>[];
      final patches = <({Uri uri, Map<String, dynamic> body})>[];
      var missingRpc = false;

      final transport = MockClient((request) async {
        if (request.url.path.contains('/rpc/record_rent_payment')) {
          rpcCalls.add((
            fn: request.url.pathSegments.last,
            body: Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          ));
          if (missingRpc) {
            return _jsonResponse(request, {
              'code': 'PGRST202',
              'message': 'Could not find function',
            }, status: 404);
          }
          return _jsonResponse(request, null);
        }
        if (request.url.path.endsWith('/rent_ledger') &&
            request.method == 'PATCH') {
          patches.add((
            uri: request.url,
            body: Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          ));
          return _jsonResponse(request, {'id': 'inv-1'});
        }
        return _jsonResponse(request, <Object>[]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
      );
      final bus = AdminActionsBus.forTesting(
        client: client,
        subscribeTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(() async {
        await bus.dispose();
        await client.dispose();
        transport.close();
      });

      final repo = RentLedgerRepository(client, adminActionsBus: bus);
      await repo.recordPayment(
        invoiceId: 'inv-1',
        paymentAmount: 3000,
        currentPaid: 1000,
        amountDue: 9000,
        paymentMethod: 'UPI',
        reference: 'UTR111222',
      );
      expect(rpcCalls, hasLength(1));
      expect(rpcCalls.single.body, {
        'p_invoice_id': 'inv-1',
        'p_payment_amount': 3000,
        'p_payment_method': 'UPI',
        'p_reference': 'UTR111222',
      });
      expect(patches, isEmpty);

      missingRpc = true;
      await repo.recordPayment(
        invoiceId: 'inv-1',
        paymentAmount: 4000,
        currentPaid: 0,
        amountDue: 9000,
        paymentMethod: 'Cash',
        reference: 'REC-09',
      );
      expect(patches, hasLength(1));
      expect(patches.single.body['amount_paid'], 4000);
      expect(patches.single.body['status'], 'partial');
      expect(patches.single.body['payment_method'], 'Cash');
      expect(patches.single.body['upi_reference'], 'REC-09');
    });
  });

  group('RentLedgerDialogs', () {
    testWidgets(
      'edit finances, generate single, and generate missing dialogs parse values & cancel cleanly at 320px 2.0x',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        // 1) showEditFinancesDialog cancel & save
        final editCancel = showEditFinancesDialog(
          rootContext,
          residentName: 'Asha',
          currentRent: 8500,
          currentDeposit: 10000,
          currentDepositPaid: false,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await editCancel, isNull);

        final editSave = showEditFinancesDialog(
          rootContext,
          residentName: 'Asha',
          currentRent: 8500,
          currentDeposit: 10000,
          currentDepositPaid: false,
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '9100.75');
        await tester.enterText(find.byType(TextField).last, '12000');
        await tester.ensureVisible(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SwitchListTile));
        await tester.pump();
        await tester.ensureVisible(find.text('Save'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        final edited = await editSave;
        expect(edited?.rent, 9100.75);
        expect(edited?.deposit, 12000);
        expect(edited?.depositPaid, isTrue);

        // 2) showGenerateInvoiceDialog cancel & save
        final genCancel = showGenerateInvoiceDialog(
          rootContext,
          residentName: 'Asha',
          monthYear: 'October 2026',
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect((await genCancel).confirmed, isFalse);

        final genConfirm = showGenerateInvoiceDialog(
          rootContext,
          residentName: 'Asha',
          monthYear: 'October 2026',
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '9250');
        await tester.ensureVisible(find.text('Generate'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Generate'));
        await tester.pumpAndSettle();
        expect(await genConfirm, (confirmed: true, amount: 9250));

        // 3) showGenerateMissingInvoicesDialog
        final missingConfirm = showGenerateMissingInvoicesDialog(
          rootContext,
          missingCount: 1,
          monthYear: 'October 2026',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('1 resident who'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '8800');
        await tester.ensureVisible(find.text('Generate All'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Generate All'));
        await tester.pumpAndSettle();
        expect(await missingConfirm, (confirmed: true, amount: 8800));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('RentLedgerWidgets', () {
    testWidgets(
      'RentExecutiveHeroCard, RentFilterBar, RentRoomCard, and RentResidentRow handle blank ids, floor fallback, and 2.0x wrap',
      (tester) async {
        tester.view.physicalSize = const Size(320, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final searchController = TextEditingController();
        addTearDown(searchController.dispose);

        var addRentCalls = 0;
        var editCalls = 0;
        var markPaidCalls = 0;
        var statusChanged = '';

        final summary = RentLedgerSummary.compute(
          residents: const [
            {'id': 'r1'},
            {'id': 'r2'},
            {'id': ''},
          ],
          invoicesByResidentId: const {
            'r1': {
              'id': 'inv-1',
              'amount_due': 8500,
              'amount_paid': 8500,
              'status': 'paid',
            },
            'r2': {
              'id': '',
              'amount_due': 8500,
              'amount_paid': 0,
              'status': 'pending',
            },
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    RentExecutiveHeroCard(
                      monthLabel: 'October 2026',
                      isCurrentMonth: false,
                      monthSwitchDisabled: false,
                      actionsDisabled: false,
                      summary: summary,
                      onPreviousMonth: () {},
                      onNextMonth: () {},
                      onResetToCurrentMonth: () {},
                      onRefresh: () {},
                      onGenerateMissing: () {},
                    ),
                    RentFilterBar(
                      searchController: searchController,
                      availableFloors: const ['All', '1st Floor'],
                      selectedFloor: 'MissingFloor',
                      selectedStatusFilter: 'all',
                      totalResidents: 3,
                      summary: summary,
                      onFloorChanged: (_) {},
                      onStatusChanged: (s) => statusChanged = s,
                    ),
                    RentRoomCard(
                      roomNo: 'Unassigned',
                      residentsInRoom: const [
                        {
                          'id': 'r2',
                          'name': 'Bala',
                          'bed_no': '1',
                          'security_deposit': 5000,
                          'deposit_paid': false,
                        },
                        {
                          'id': '',
                          'name': '',
                          'bed_no': null,
                          'security_deposit': 0,
                          'deposit_paid': true,
                        },
                      ],
                      invoicesByResidentId: const {
                        'r2': {
                          'id': '',
                          'amount_due': 8500,
                          'amount_paid': 0,
                          'status': 'pending',
                        },
                      },
                      actionsDisabled: false,
                      onAddRent: (_, _) => addRentCalls++,
                      onEditFinances: (_, _, _, _, _, _) => editCalls++,
                      onMarkPaid: (_, _) => markPaidCalls++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unassigned'), findsOneWidget);
        expect(find.text('1 Due'), findsOneWidget);
        expect(find.text('Unknown'), findsOneWidget);

        // Blank resident/invoice IDs keep actions safely disabled.
        await tester.ensureVisible(find.text('Add Rent'));
        await tester.tap(find.text('Add Rent'));
        await tester.ensureVisible(find.text('MARK PAID'));
        await tester.tap(find.text('MARK PAID'));
        await tester.ensureVisible(
          find.bySemanticsLabel('Edit finances for Bala'),
        );
        await tester.tap(find.bySemanticsLabel('Edit finances for Bala'));

        expect(addRentCalls, 0);
        expect(markPaidCalls, 0);
        expect(editCalls, 0);

        await tester.ensureVisible(find.text('Paid (1)'));
        await tester.tap(find.text('Paid (1)'));
        expect(statusChanged, 'paid');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'showRecordPaymentDialog validates amount, method & reference and RentResidentRow renders PARTIAL state + Record Payment',
      (tester) async {
        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Builder(
              builder: (context) {
                rootContext = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        );

        final dialogFuture = showRecordPaymentDialog(
          rootContext,
          residentName: 'Bala',
          amountDue: 9000,
          currentPaid: 4000,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('5,000'), findsWidgets);
        await tester.enterText(find.byType(TextFormField).first, '2500');
        await tester.enterText(find.byType(TextFormField).last, 'UTR7788');
        await tester.tap(find.text('Record Payment'));
        await tester.pumpAndSettle();

        final payment = await dialogFuture;
        expect(payment, isNotNull);
        expect(payment!.amount, 2500);
        expect(payment.method, 'UPI');
        expect(payment.reference, 'UTR7788');

        var recordCalls = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: RentRoomCard(
                  roomNo: '101',
                  residentsInRoom: const [
                    {
                      'id': 'r1',
                      'name': 'Bala',
                      'bed_no': '1',
                      'security_deposit': 5000,
                      'deposit_paid': true,
                    },
                  ],
                  invoicesByResidentId: const {
                    'r1': {
                      'id': 'inv-1',
                      'amount_due': 9000,
                      'amount_paid': 4000,
                      'room_rent': 6000,
                      'mess_charges': 3000,
                      'status': 'partial',
                      'payment_method': 'UPI',
                      'upi_reference': 'UTR123',
                    },
                  },
                  actionsDisabled: false,
                  onAddRent: (_, _) {},
                  onEditFinances: (_, _, _, _, _, _) {},
                  onMarkPaid: (_, _) {},
                  onRecordPayment: (_, _, _) => recordCalls++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PARTIAL'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Record payment for Bala'),
          findsOneWidget,
        );
        await tester.tap(find.bySemanticsLabel('Record payment for Bala'));
        expect(recordCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
