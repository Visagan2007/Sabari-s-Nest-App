import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/payments_repository.dart';
import 'package:hostel_admin/student/payments/upi_launcher.dart';
import 'package:hostel_admin/shared/app_failure.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('payment input safety', () {
    test('receipt filenames cannot contain external path separators', () {
      final invoice = RentInvoice.fromJson({'id': '../bad\\id\n'});
      expect(invoice.receiptNumber, 'INV-BADID');
      expect(RentInvoice.fromJson({'id': '../'}).receiptNumber, 'INV-UNKNOWN');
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
        final invoice = RentInvoice.fromJson({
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
        () => PaymentsSnapshot.fromSummaryJson({
          'invoices': [],
          'total_due': 'NaN',
        }),
        throwsFormatException,
      );
      expect(
        PaymentsSnapshot.fromSummaryJson({'invoices': []}).hasDues,
        isFalse,
      );
    });

    test('an explicit overdue invoice without a date remains overdue', () {
      final snapshot = PaymentsSnapshot.compute(
        invoices: [
          RentInvoice.fromJson({'amount_due': 100, 'status': 'overdue'}),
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
    Future<SupabaseClient> clientFor(MockClient transport) async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-session-token',
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
      return client;
    }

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
  });
}
