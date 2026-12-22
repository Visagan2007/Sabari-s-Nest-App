import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/auth/signup_screen.dart';
import 'package:hostel_admin/core/services/meal_cutoff.dart';
import 'package:hostel_admin/features/outpass/outpass_format.dart';
import 'package:hostel_admin/features/outpass/outpass_actions.dart';
import 'package:hostel_admin/shared/utils/input_validation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('auth screens fit a narrow viewport with enlarged text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(
      () => Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
      ),
    );
    try {
      for (final screen in [const LoginScreen(), const SignupScreen()]) {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: screen,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => Supabase.instance.dispose());
    }
  });

  group('meal booking cutoff boundaries', () {
    final mealDate = DateTime(2026, 10, 12);

    test('breakfast and lunch close exactly at midnight on their date', () {
      for (final meal in ['breakfast', 'lunch']) {
        expect(
          hasMealCutoffPassed(
            meal,
            mealDate,
            DateTime(2026, 10, 11, 23, 59, 59),
          ),
          isFalse,
        );
        expect(
          hasMealCutoffPassed(meal, mealDate, DateTime(2026, 10, 12)),
          isTrue,
        );
      }
    });

    test('dinner closes exactly at 4 PM', () {
      expect(
        hasMealCutoffPassed(
          'dinner',
          mealDate,
          DateTime(2026, 10, 12, 15, 59, 59),
        ),
        isFalse,
      );
      expect(
        hasMealCutoffPassed('dinner', mealDate, DateTime(2026, 10, 12, 16)),
        isTrue,
      );
    });

    test('IST calendar fields do not depend on the device timezone flag', () {
      for (final now in [
        DateTime(2026, 10, 12, 15, 59),
        DateTime.utc(2026, 10, 12, 15, 59),
      ]) {
        expect(hasMealCutoffPassed('dinner', mealDate, now), isFalse);
      }
      expect(
        hasMealCutoffPassed('dinner', mealDate, DateTime.utc(2026, 10, 12, 16)),
        isTrue,
      );
    });

    test('a screen left open across midnight cannot edit yesterday dinner', () {
      expect(
        hasMealCutoffPassed(
          'dinner',
          DateTime(2026, 10, 11),
          DateTime(2026, 10, 12, 1),
        ),
        isTrue,
      );
      expect(
        hasMealCutoffPassed('dinner', mealDate, DateTime(2026, 10, 12, 1)),
        isFalse,
      );
    });

    test('the previous-day cutoff works across month and year boundaries', () {
      expect(
        hasMealCutoffPassed(
          'breakfast',
          DateTime(2027, 1, 1),
          DateTime(2026, 12, 31, 23, 59),
        ),
        isFalse,
      );
      expect(
        hasMealCutoffPassed(
          'breakfast',
          DateTime(2027, 1, 1),
          DateTime(2027, 1, 1),
        ),
        isTrue,
      );
    });
  });

  group('auth input validation', () {
    test('email trims surrounding whitespace and permits normal aliases', () {
      expect(isValidEmailAddress(' resident+hostel@example.co.in '), isTrue);
    });

    test('malformed email is rejected before making a network request', () {
      for (final email in [
        '',
        'resident',
        '@example.com',
        'a@',
        'a@@example.com',
        'a b@example.com',
        'a@localhost',
      ]) {
        expect(isValidEmailAddress(email), isFalse, reason: email);
      }
    });

    test('mobile number accepts exactly ten digits', () {
      expect(isValidMobileNumber(' 9876543210 '), isTrue);
      for (final phone in [
        '987654321',
        '98765432101',
        '+919876543210',
        '98765abcde',
        '98765 43210',
      ]) {
        expect(isValidMobileNumber(phone), isFalse, reason: phone);
      }
    });
  });

  test('pass display tolerates absent, short, and legacy non-string IDs', () {
    expect(shortOutpassId(null), '00000000');
    expect(shortOutpassId(''), '00000000');
    expect(shortOutpassId('abc'), 'ABC');
    expect(shortOutpassId(42), '42');
    expect(shortOutpassId('abcd1234-5678-9012'), 'ABCD1234');
  });

  test(
    'withdrawal checks resident ownership and pending state in the write',
    () async {
      var calls = 0;
      final transport = MockClient((request) async {
        calls++;
        expect(request.method, 'PATCH');
        expect(request.url.path, '/rest/v1/outpasses');
        expect(request.url.queryParameters['id'], 'eq.pass-1');
        expect(request.url.queryParameters['student_id'], 'eq.resident-1');
        expect(
          request.url.queryParameters['status'],
          'in.("pending","Pending")',
        );
        expect(jsonDecode(request.body), {'status': 'rejected'});
        return http.Response(
          jsonEncode({'id': 'pass-1'}),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'sb_publishable_test',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });
      await withdrawPendingOutpass(
        client,
        passId: 'pass-1',
        residentId: 'resident-1',
      );
      expect(calls, 1);
    },
  );

  test(
    'a stale or denied withdrawal cannot report success without a row',
    () async {
      var calls = 0;
      final transport = MockClient((request) async {
        calls++;
        return http.Response(
          jsonEncode({
            'message': 'No pending row',
            'code': 'PGRST116',
            'details': '0 rows',
            'hint': null,
          }),
          406,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'sb_publishable_test',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });
      await expectLater(
        withdrawPendingOutpass(
          client,
          passId: 'pass-1',
          residentId: 'resident-1',
        ),
        throwsA(isA<PostgrestException>()),
      );
      expect(calls, 1);
    },
  );
}
