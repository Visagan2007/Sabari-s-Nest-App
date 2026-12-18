import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/payments/widgets/payments_theme.dart';
import 'package:hostel_admin/student/payments/widgets/receipt_dialog.dart';
import 'package:hostel_admin/student/student_payments_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  Future<MockClient> initializeSupabase(
    WidgetTester tester, {
    required Future<http.Response> Function(http.Request) handler,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(handler);
    await tester.runAsync(() async {
      await Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        httpClient: transport,
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      );
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-session-token',
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

  http.Response jsonResponse(
    http.Request request,
    Object? body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<void> waitForFinder(
    WidgetTester tester,
    Finder finder, {
    bool visible = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isNotEmpty != visible) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, visible ? findsOneWidget : findsNothing);
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  Map<String, Object?> summaryPayload({num due = 1500}) => {
    'profile': {'name': 'Test Resident', 'room_no': '101', 'bed_no': 'A'},
    'invoices': [
      {
        'id': 'inv-1',
        'amount_due': due,
        'amount_paid': 0,
        'status': 'pending',
        'month_year': 'October 2026',
        'due_date': '2026-10-20',
      },
    ],
  };

  testWidgets(
    'fast <300ms UPI appNotFound still opens QR fallback sheet cleanly',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final transport = await initializeSupabase(
        tester,
        handler: (request) async => jsonResponse(request, summaryPayload()),
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentPaymentsScreen()),
        );
        await waitForFinder(tester, find.text('Pay ₹1,500 via UPI'));

        await tester.tap(find.text('Pay ₹1,500 via UPI'));
        await tester.pumpAndSettle();

        expect(find.text('Google Pay'), findsOneWidget);
        expect(find.byKey(const ValueKey('sheet-qr-visible')), findsNothing);

        // Tap Google Pay; UpiLauncher finishes in <300ms with appNotFound
        // and must re-open PaymentMethodSheet with QR.
        await tester.tap(find.text('Google Pay'));
        await waitForFinder(
          tester,
          find.byKey(const ValueKey('sheet-qr-visible')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('sheet-qr-visible')), findsOneWidget);
        expect(find.text('Hide QR code'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'desktop unsupportedPlatform direct UPI tap opens QR sheet without appNotFound snackbar',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final transport = await initializeSupabase(
        tester,
        handler: (request) async => jsonResponse(request, summaryPayload()),
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentPaymentsScreen()),
        );
        await waitForFinder(tester, find.text('Instant UPI Pay'));

        await tester.scrollUntilVisible(
          find.text('GPay'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('GPay'));
        await waitForFinder(
          tester,
          find.byKey(const ValueKey('sheet-qr-visible')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('sheet-qr-visible')), findsOneWidget);
        expect(
          find.text('No UPI app found — scan the QR instead.'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets('double-tapping View Invoice opens only one ReceiptDialog', (
    tester,
  ) async {
    final transport = await initializeSupabase(
      tester,
      handler: (request) async => jsonResponse(request, summaryPayload()),
    );
    try {
      await tester.pumpWidget(const MaterialApp(home: StudentPaymentsScreen()));
      await waitForFinder(tester, find.text('View Invoice'));

      final viewInvoice = find.text('View Invoice');
      await tester.tap(viewInvoice);
      await tester.tap(viewInvoice, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(ReceiptDialog), findsOneWidget);
      await tester.tap(find.byTooltip('Close invoice'));
      await tester.pumpAndSettle();
      expect(find.byType(ReceiptDialog), findsNothing);
    } finally {
      await closeSupabase(tester, transport);
    }
  });

  testWidgets(
    'desktop NavigationRail layout omits unconditional 100.0 bottom padding',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transport = await initializeSupabase(
        tester,
        handler: (request) async => jsonResponse(request, summaryPayload()),
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentPaymentsScreen()),
        );
        await waitForFinder(
          tester,
          find.byKey(const PageStorageKey('payments-dues')),
        );

        final listView = tester.widget<ListView>(
          find.byKey(const PageStorageKey('payments-dues')),
        );
        final resolved = listView.padding!.resolve(TextDirection.ltr);
        expect(resolved.bottom, lessThan(100.0));
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets('PaymentsPalette resolves from Theme brightness via context', (
    tester,
  ) async {
    final transport = await initializeSupabase(
      tester,
      handler: (request) async => jsonResponse(request, summaryPayload()),
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const StudentPaymentsScreen(),
        ),
      );
      await waitForFinder(tester, find.text('Total Payable Balance'));

      final palette = PaymentsTheme.of(
        tester.element(find.text('Total Payable Balance')),
      );
      expect(palette.isDark, isTrue);
      expect(palette.brand, AppPalette.dark.brand700);
    } finally {
      await closeSupabase(tester, transport);
    }
  });
}
