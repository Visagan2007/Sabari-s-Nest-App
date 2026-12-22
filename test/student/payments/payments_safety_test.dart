import 'dart:async';
import 'dart:convert';

import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/student/payments/payment_config.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/payments_repository.dart';
import 'package:hostel_admin/student/payments/upi_launcher.dart';
import 'package:hostel_admin/student/payments/widgets/hero_statement_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('payment actions expose one semantics button per action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          RentInvoice.fromJson(const {'amount_due': 100}),
        ],
        profile: ResidentProfile.empty,
      );
      var invoiceOpens = 0;
      for (final enabled in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HeroStatementCard(
                snapshot: snapshot,
                now: DateTime.utc(2026, 10, 20),
                onPay: () {},
                onShare: () {},
                onViewInvoice: enabled ? () => invoiceOpens++ : null,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.semantics.byFlag(SemanticsFlag.isButton).evaluate(),
          hasLength(3),
        );
        final invoices = find.semantics.byLabel('View Invoice').evaluate();
        expect(invoices, hasLength(1));
        expect(
          invoices.single
              .getSemanticsData()
              .flagsCollection
              .isEnabled
              .toBoolOrNull(),
          enabled,
        );
        expect(
          invoices.single.getSemanticsData().hasAction(SemanticsAction.tap),
          enabled,
        );
        expect(
          find.semantics.byLabel('Pay ${Money.format(100)} via UPI').evaluate(),
          hasLength(1),
        );
        if (enabled) await tester.tap(find.text('View Invoice'));
      }
      expect(invoiceOpens, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('payment statement wraps long names and enlarged cleared text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final due in [100, 0]) {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          RentInvoice.fromJson({
            'amount_due': due,
            'month_year': 'October 2026',
          }),
        ],
        profile: const ResidentProfile(
          name: 'A Resident With A Very Long Registered Family Name',
          roomNo: '101',
          bedNo: 'A',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: HeroStatementCard(
                snapshot: snapshot,
                now: DateTime.utc(2026, 10, 20),
                onPay: () {},
                onShare: () {},
                onViewInvoice: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('balance breakdown expands without initiating a payment', (
    tester,
  ) async {
    final snapshot = PaymentsSnapshot.compute(
      invoices: [
        RentInvoice.fromJson(const {
          'amount_due': 100,
          'month_year': 'September 2026',
        }),
        RentInvoice.fromJson(const {
          'amount_due': 200,
          'month_year': 'October 2026',
        }),
      ],
      profile: const ResidentProfile(
        name: 'Resident Example',
        roomNo: '101',
        bedNo: 'A',
      ),
    );
    var payments = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HeroStatementCard(
              snapshot: snapshot,
              now: DateTime.utc(2026, 10, 20),
              onPay: () => payments++,
              onShare: () {},
              onViewInvoice: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 unpaid months included'), findsOneWidget);
    expect(find.text('Resident Example'), findsNothing);
    await tester.tap(find.text('Balance breakdown'));
    await tester.pumpAndSettle();
    expect(find.text('Resident Example'), findsOneWidget);
    expect(find.text('Months pending'), findsOneWidget);
    expect(payments, 0);
    expect(tester.takeException(), isNull);
  });

  group('payment input safety', () {
    test('receipt filenames cannot contain external path separators', () {
      final invoice = RentInvoice.fromJson(const {'id': '../bad\\id\n'});
      expect(invoice.receiptNumber, 'INV-BADID');
      expect(
        RentInvoice.fromJson(const {'id': '../'}).receiptNumber,
        'INV-UNKNOWN',
      );
    });
    test(
      'malformed and nonfinite ledger amounts never become cleared balances',
      () {
        for (final value in [
          'bad',
          'NaN',
          'Infinity',
          -1,
          double.nan,
          double.infinity,
          true,
        ]) {
          expect(
            () => RentInvoice.fromJson({'amount_due': value}),
            throwsFormatException,
          );
          expect(
            () =>
                RentInvoice.fromJson({'amount_due': 100, 'amount_paid': value}),
            throwsFormatException,
          );
        }
        final invoice = RentInvoice.fromJson(const {
          'amount_due': '100.75',
          'amount_paid': '25.50',
        });
        expect(invoice.outstanding, 75.25);
      },
    );

    test('malformed RPC summaries cannot claim that an account is cleared', () {
      for (final invoices in [
        null,
        'invalid',
        [null],
        [3],
        [<String, Object?>{}],
      ]) {
        expect(
          () => PaymentsSnapshot.fromSummaryJson({'invoices': invoices}),
          throwsFormatException,
        );
      }
      expect(
        () => PaymentsSnapshot.fromSummaryJson(const {
          'invoices': [],
          'total_due': 'NaN',
        }),
        throwsFormatException,
      );
      expect(
        PaymentsSnapshot.fromSummaryJson(const {'invoices': []}).hasDues,
        isFalse,
      );
    });

    test('an explicit overdue invoice without a date remains overdue', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          RentInvoice.fromJson(const {'amount_due': 100, 'status': 'overdue'}),
        ],
        profile: ResidentProfile.empty,
      );
      expect(
        snapshot.dueStatus(DateTime.utc(2026, 10, 11)).tone,
        DueTone.overdue,
      );
    });

    test('UPI refuses invalid amounts before opening an external app', () {
      for (final amount in [0, -1, 0.001, double.nan, double.infinity]) {
        expect(
          () => UpiPaymentRequest(amount: amount, note: 'Rent').upiLink,
          throwsArgumentError,
        );
      }
    });

    test('UPI encoding preserves paise and truncates Unicode without splitting characters', () {
      final request = UpiPaymentRequest(
        amount: 100.75,
        note: '${'a' * 49}🏡 extra & data',
      );
      final uri = Uri.parse(request.upiLink);
      expect(uri.queryParameters['am'], '100.75');
      expect(uri.queryParameters['tn'], '${'a' * 49}🏡');
      expect(uri.queryParameters['tn']!.runes.length, 50);
      expect(uri.queryParameters['cu'], 'INR');
      expect(request.uriFor(UpiApp.gpay, TargetPlatform.iOS).scheme, 'gpay');
      expect(request.uriFor(UpiApp.gpay, TargetPlatform.android).scheme, 'tez');
    });
  });

  group('payments repository', () {
    const userId = 'resident-1';
    Future<SupabaseClient> clientFor(
      MockClient transport, {
      String token = 'test-session-token',
    }) async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token': token,
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
      return client;
    }

    test('confirmed balances can be restored without a request and are removed on denial', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      String encode(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value)));
      final token =
          '${encode({'alg': 'HS256'})}.'
          '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': 'billing-test'})}.AA';
      var requests = 0;
      var denied = false;
      final transport = MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode(
            denied
                ? {'code': '42501', 'message': 'permission denied'}
                : {
                    'profile': {'name': 'Resident', 'phone': 'private'},
                    'invoices': [
                      {
                        'id': 'invoice',
                        'amount_due': 100.75,
                        'amount_paid': 25.50,
                      },
                    ],
                    'total_due': 75.25,
                  },
          ),
          denied ? 403 : 200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await clientFor(transport, token: token);
      try {
        final repository = PaymentsRepository(client);
        expect((await repository.fetch(userId)).totalDue, 75.25);
        final saved = await repository.readCached(userId);
        expect(saved?.totalDue, 75.25);
        expect(saved?.invoices.single.amountPaid, 25.50);
        expect(requests, 1);
        expect(await repository.readCached('another-resident'), isNull);
        final raw = await StudentReadCache.instance.read(
          StudentReadCache.scopeFor(client.auth.currentSession)!,
          'payments',
          (json) => json as Map,
        );
        expect(raw?['profile'], isNot(contains('phone')));
        denied = true;
        await expectLater(
          repository.fetch(userId, force: true),
          throwsA(isA<PostgrestException>()),
        );
        expect(await repository.readCached(userId), isNull);
      } finally {
        await client.dispose();
        transport.close();
      }
    });

    test('missing summary RPC is probed once then reads are scoped to the resident', () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        final rpc = request.url.path.contains('/rpc/');
        final Object body = rpc
            ? {'code': 'PGRST202', 'message': 'Function missing'}
            : request.url.path.endsWith('/profiles')
            ? {'name': 'Resident'}
            : [
                {'id': 'invoice', 'amount_due': 100.75, 'amount_paid': 25.50},
              ];
        return http.Response(
          jsonEncode(body),
          rpc ? 404 : 200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await clientFor(transport);
      try {
        final repository = PaymentsRepository(client);
        expect((await repository.fetch(userId)).totalDue, 75.25);
        expect((await repository.fetch(userId)).totalDue, 75.25);
        expect(
          requests.where((request) => request.url.path.contains('/rpc/')),
          hasLength(1),
        );
        for (final request in requests.where(
          (request) => !request.url.path.contains('/rpc/'),
        )) {
          final key = request.url.path.endsWith('/profiles')
              ? 'id'
              : 'resident_id';
          expect(request.url.queryParameters[key], 'eq.$userId');
          if (request.url.path.endsWith('/rent_ledger')) {
            expect(request.url.queryParameters['limit'], '100');
          }
        }
        final count = requests.length;
        await expectLater(
          repository.fetch('other-resident'),
          throwsA(isA<AppSessionExpiredException>()),
        );
        expect(requests, hasLength(count));
      } finally {
        await client.dispose();
        transport.close();
      }
    });

    test('permission errors propagate without silently substituting a zero balance', () async {
      var calls = 0;
      final transport = MockClient((request) async {
        calls++;
        return http.Response(
          jsonEncode({'code': '42501', 'message': 'permission denied'}),
          403,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await clientFor(transport);
      try {
        await expectLater(
          PaymentsRepository(client).fetch(userId),
          throwsA(isA<PostgrestException>()),
        );
        expect(calls, 1);
      } finally {
        await client.dispose();
        transport.close();
      }
    });

    test('forced fetch bumps generation before joining an unforced in-flight future', () async {
      final firstGate = Completer<void>();
      var calls = 0;
      final transport = MockClient((request) async {
        final call = ++calls;
        if (call == 1) await firstGate.future;
        return http.Response(
          jsonEncode({
            'profile': {'name': 'Resident'},
            'invoices': [
              {'id': 'inv-$call', 'amount_due': call * 100},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await clientFor(transport);
      try {
        final repository = PaymentsRepository(client);
        final unforced = repository.fetch(userId);
        final forced = repository.fetch(userId, force: true);
        expect(identical(unforced, forced), isFalse);
        expect((await forced).totalDue, 200);
        firstGate.complete();
        expect((await unforced).totalDue, 100);
        // Stale unforced completion must not overwrite the newer forced cache.
        expect((await repository.fetch(userId)).totalDue, 200);
        expect(calls, 2);
      } finally {
        if (!firstGate.isCompleted) firstGate.complete();
        await client.dispose();
        transport.close();
      }
    });

    test('accessToken rotation without cache scope does not drop in-flight fetches', () async {
      final gate = Completer<void>();
      var calls = 0;
      final transport = MockClient((request) async {
        calls++;
        await gate.future;
        return http.Response(
          jsonEncode({
            'profile': {'name': 'Resident'},
            'invoices': [
              {'id': 'inv-1', 'amount_due': 250},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await clientFor(transport, token: 'opaque-token-1');
      try {
        final repository = PaymentsRepository(client);
        final pending = repository.fetch(userId);
        // Rotate access token for the same user while scope == null.
        await client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'opaque-token-2',
            'token_type': 'bearer',
            'user': {'id': userId},
          }),
        );
        gate.complete();
        final snapshot = await pending;
        expect(snapshot.totalDue, 250);
        expect(calls, 1);
      } finally {
        if (!gate.isCompleted) gate.complete();
        await client.dispose();
        transport.close();
      }
    });

    test(
      'direct fallback matches RPC 42501 permission error when profile is null',
      () async {
        final transport = MockClient((request) async {
          final rpc = request.url.path.contains('/rpc/');
          final Object body = rpc
              ? {'code': 'PGRST202', 'message': 'Function missing'}
              : request.url.path.endsWith('/profiles')
              ? <Object?>[]
              : <Object?>[];
          return http.Response(
            jsonEncode(body),
            rpc ? 404 : 200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        });
        final client = await clientFor(transport);
        try {
          final repository = PaymentsRepository(client);
          await expectLater(
            repository.fetch(userId),
            throwsA(
              isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
            ),
          );
        } finally {
          await client.dispose();
          transport.close();
        }
      },
    );
  });

  group('payment config and UPI launcher safety', () {
    test(
      'virtualAccountFor normalizes whitespace and rejects empty room numbers',
      () {
        expect(HostelPaymentConfig.hostelName, isNotEmpty);
        expect(HostelPaymentConfig.upiId, contains('@'));
        expect(HostelPaymentConfig.virtualAccountFor(null), isNull);
        expect(HostelPaymentConfig.virtualAccountFor(''), isNull);
        expect(HostelPaymentConfig.virtualAccountFor('   \t '), isNull);
        expect(HostelPaymentConfig.virtualAccountFor(' 204 '), 'NEST204A9840');
        expect(
          HostelPaymentConfig.virtualAccountFor(' 101 A '),
          'NEST101AA9840',
        );
      },
    );

    test('UPI request strips ASCII control chars, blank notes/refs, and builds app URIs', () {
      const request = UpiPaymentRequest(
        amount: 0.1 + 0.2,
        note: 'Rent\n\r\t\x00\x1F\x7FOct',
        reference: '  \n\t  ',
      );
      final uri = Uri.parse(request.upiLink);
      expect(uri.queryParameters['am'], '0.30');
      expect(uri.queryParameters['tn'], 'Rent      Oct');
      expect(
        RegExp(r'[\x00-\x1F\x7F]').hasMatch(uri.queryParameters['tn']!),
        isFalse,
      );
      expect(uri.queryParameters.containsKey('tr'), isFalse);

      const blankNote = UpiPaymentRequest(amount: 10, note: '\n\t\x00');
      expect(
        Uri.parse(blankNote.upiLink).queryParameters.containsKey('tn'),
        isFalse,
      );

      expect(
        request.uriFor(UpiApp.phonePe, TargetPlatform.android).scheme,
        'phonepe',
      );
      expect(
        request.uriFor(UpiApp.paytm, TargetPlatform.android).scheme,
        'paytmmp',
      );
      expect(request.uriFor(UpiApp.any, TargetPlatform.iOS).scheme, 'upi');
      expect(
        () => const UpiPaymentRequest(amount: 0.004, note: 'tiny').upiLink,
        throwsArgumentError,
      );
    });
  });
}
