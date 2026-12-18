import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:hostel_admin/student/payments/payment_config.dart';
import 'package:hostel_admin/student/payments/payments_models.dart';
import 'package:hostel_admin/student/payments/upi_launcher.dart';
import 'package:hostel_admin/student/payments/widgets/autopay_card.dart';
import 'package:hostel_admin/student/payments/widgets/bank_transfer_card.dart';
import 'package:hostel_admin/student/payments/widgets/hero_statement_card.dart';
import 'package:hostel_admin/student/payments/widgets/history_tab.dart';
import 'package:hostel_admin/student/payments/widgets/payment_method_sheet.dart';
import 'package:hostel_admin/student/payments/widgets/payments_segmented_control.dart';
import 'package:hostel_admin/student/payments/widgets/payments_theme.dart';
import 'package:hostel_admin/student/payments/widgets/receipt_card.dart';
import 'package:hostel_admin/student/payments/widgets/receipt_dialog.dart';
import 'package:hostel_admin/student/payments/widgets/security_deposit_card.dart';
import 'package:hostel_admin/student/payments/widgets/upi_section.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

double _relativeLuminance(Color c) {
  double linear(double channel) => channel <= 0.03928
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

double _contrastRatio(Color a, Color b) {
  final l1 = _relativeLuminance(a);
  final l2 = _relativeLuminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

void main() {
  group('PaymentsTheme & payments_theme.dart', () {
    testWidgets(
      'PaymentsTheme resolves AppPalette from Theme and detects palette lerp equality',
      (tester) async {
        final lightPalette = PaymentsPalette.fromAppPalette(AppPalette.light);
        final lerpedAppPalette = AppPalette.light.lerp(AppPalette.dark, 0.25);
        final lerpedPaymentsPalette = PaymentsPalette.fromAppPalette(
          lerpedAppPalette,
        );

        expect(
          PaymentsTheme(
            palette: lightPalette,
            child: const SizedBox(),
          ).updateShouldNotify(
            PaymentsTheme(
              palette: lerpedPaymentsPalette,
              child: const SizedBox(),
            ),
          ),
          isTrue,
        );
        expect(
          PaymentsTheme(
            palette: lightPalette,
            child: const SizedBox(),
          ).updateShouldNotify(
            PaymentsTheme(palette: lightPalette, child: const SizedBox()),
          ),
          isFalse,
        );

        late PaymentsPalette darkResolved;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Builder(
              builder: (context) {
                darkResolved = PaymentsTheme.of(context);
                return const StatusPill(label: 'PAID', color: Colors.green);
              },
            ),
          ),
        );
        expect(darkResolved.isDark, isTrue);
        expect(darkResolved.onBrand, AppPalette.dark.onBrand);
        expect(find.byType(AnimatedContainer), findsNothing);
        expect(find.byType(DecoratedBox), findsOneWidget);
      },
    );

    testWidgets('copyWithFeedback handles clipboard errors without crashing', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              throw StateError('Clipboard failure');
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await copyWithFeedback(captured, 'abc', 'UPI ID');
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AutopayCard', () {
    testWidgets(
      'has accessible Switch, locked 52x48 trailing slot, high contrast, and auth user key tracking',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'payments.autopay_interest:user-a': true,
          'payments.autopay_interest:user-b': false,
        });
        final transport = MockClient(
          (request) async => http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          ),
        );
        await tester.runAsync(() async {
          await Supabase.initialize(
            url: 'https://example.supabase.co',
            publishableKey: 'sb_publishable_test',
            httpClient: transport,
            authOptions: const FlutterAuthClientOptions(
              autoRefreshToken: false,
              persistSession: false,
              detectSessionInUri: false,
            ),
            realtimeClientOptions: RealtimeClientOptions(
              transport: (_, _) => throw StateError('disabled'),
              disconnectOnEmptyChannelsAfter: Duration.zero,
            ),
          );
          await Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'token-a',
              'token_type': 'bearer',
              'user': {'id': 'user-a'},
            }),
          );
        });
        final semantics = tester.ensureSemantics();
        try {
          for (final brightness in [Brightness.light, Brightness.dark]) {
            final theme = buildAppTheme(brightness);
            expect(
              _contrastRatio(
                theme.colorScheme.onPrimary,
                theme.colorScheme.primary,
              ),
              greaterThanOrEqualTo(4.5),
              reason: '$brightness Switch active thumb vs track contrast',
            );
          }

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              home: const Scaffold(body: AutopayCard()),
            ),
          );
          await tester.pumpAndSettle();

          final switchWidget = tester.widget<Switch>(find.byType(Switch));
          expect(switchWidget.value, isTrue);
          expect(switchWidget.activeThumbColor, isNull);
          expect(
            find.bySemanticsLabel('UPI Autopay preference'),
            findsOneWidget,
          );
          final toggledNode = find.semantics
              .byFlag(SemanticsFlag.hasToggledState)
              .evaluate()
              .single;
          expect(
            toggledNode.getSemanticsData().label,
            'UPI Autopay preference',
          );
          final autopaySemantics = find.semantics
              .byLabel('UPI Autopay preference')
              .evaluate()
              .single
              .getSemanticsData();
          expect(
            autopaySemantics.flagsCollection.isToggled.toBoolOrNull(),
            isTrue,
          );
          expect(autopaySemantics.hasAction(SemanticsAction.tap), isTrue);

          final slot = find.ancestor(
            of: find.byType(Switch),
            matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.width == 52 && w.height == 48,
            ),
          );
          expect(slot, findsOneWidget);

          // Switching signed-in user updates _prefKey and reloads user-b's value.
          await tester.runAsync(() async {
            await Supabase.instance.client.auth.setInitialSession(
              jsonEncode({
                'access_token': 'token-b',
                'token_type': 'bearer',
                'user': {'id': 'user-b'},
              }),
            );
          });
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
          expect(
            find.semantics
                .byLabel('UPI Autopay preference')
                .evaluate()
                .single
                .getSemanticsData()
                .flagsCollection
                .isToggled
                .toBoolOrNull(),
            isFalse,
          );

          // Toggle switch on user-b and verify persisted value updates cleanly.
          await tester.tap(find.byType(Switch));
          await tester.pumpAndSettle();
          expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
          expect(
            find.semantics
                .byLabel('UPI Autopay preference')
                .evaluate()
                .single
                .getSemanticsData()
                .flagsCollection
                .isToggled
                .toBoolOrNull(),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await Supabase.instance.dispose();
            transport.close();
          });
        }
      },
    );
  });

  group('BankTransferCard', () {
    testWidgets(
      'exposes single semantics per action, 48dp Copy targets, and normalized virtual account',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: BankTransferCard(
                    profile: ResidentProfile(
                      name: 'Resident',
                      roomNo: ' 101 A ',
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final collapsedHeader = find.semantics
              .byFlag(SemanticsFlag.isButton)
              .evaluate()
              .single;
          expect(
            collapsedHeader
                .getSemanticsData()
                .flagsCollection
                .isExpanded
                .toBoolOrNull(),
            isFalse,
          );

          await tester.tap(find.text('Direct NEFT / IMPS / RTGS Details'));
          await tester.pumpAndSettle();

          expect(find.text('NEST101AA9840'), findsOneWidget);
          // Header + 4 copyable rows = 5 single button nodes (no nested buttons).
          final buttons = find.semantics
              .byFlag(SemanticsFlag.isButton)
              .evaluate()
              .toList();
          expect(buttons, hasLength(5));
          final expandedHeader = find.semantics
              .byLabel('Direct NEFT / IMPS / RTGS Details')
              .evaluate()
              .single;
          expect(
            expandedHeader
                .getSemanticsData()
                .flagsCollection
                .isExpanded
                .toBoolOrNull(),
            isTrue,
          );
          for (final copyBtn
              in find.byType(BouncingButton).evaluate().skip(1)) {
            expect(copyBtn.size!.height, greaterThanOrEqualTo(48));
            expect(copyBtn.size!.width, greaterThanOrEqualTo(48));
          }
        } finally {
          semantics.dispose();
        }
      },
    );
  });

  group('HeroStatementCard', () {
    testWidgets(
      'meets 48dp ghost targets, keeps high-contrast breakdown text, and renders saved mode',
      (tester) async {
        final snapshot = PaymentsSnapshot.compute(
          invoices: [
            RentInvoice.fromJson(const {
              'id': 'inv-1',
              'amount_due': 8000,
              'room_rent': 6000,
              'mess_charges': 2000,
            }),
          ],
          profile: const ResidentProfile(
            name: 'Resident',
            roomNo: '101',
            bedNo: 'A',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HeroStatementCard(
                  snapshot: snapshot,
                  now: DateTime.utc(2026, 10, 10),
                  hasCurrentBalance: false,
                  onPay: () {},
                  onShare: () {},
                  onViewInvoice: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Saved balance'), findsOneWidget);
        expect(find.text('Last Known Balance'), findsOneWidget);
        expect(find.text('Pay ₹8,000 via UPI'), findsNothing);

        final viewInvoiceBtn = find.ancestor(
          of: find.text('View Invoice'),
          matching: find.byType(BouncingButton),
        );
        expect(tester.getSize(viewInvoiceBtn).height, greaterThanOrEqualTo(48));

        await tester.tap(find.text('Balance breakdown'));
        await tester.pumpAndSettle();
        final residentLabel = tester.widget<Text>(find.text('Resident Name'));
        expect(residentLabel.style?.color, Colors.white70);
      },
    );
  });

  group('HistoryTab & ReceiptCard', () {
    testWidgets(
      'handles duplicate/empty invoice IDs, single button semantics, 48dp chips, and PARTIAL pill',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final snapshot = PaymentsSnapshot.compute(
            invoices: [
              RentInvoice.fromJson(const {
                'id': '',
                'amount_due': 1000,
                'amount_paid': 250,
                'status': 'pending',
                'month_year': 'October 2026',
              }),
              RentInvoice.fromJson(const {
                'id': '',
                'amount_due': 1000,
                'amount_paid': 1000,
                'status': 'paid',
                'month_year': 'September 2026',
              }),
            ],
            profile: ResidentProfile.empty,
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: HistoryTab(
                  snapshot: snapshot,
                  now: DateTime.utc(2026, 10, 10),
                  onOpenReceipt: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('PARTIAL'), findsOneWidget);
          expect(find.text('PAID'), findsOneWidget);

          // 3 filter chips + 2 receipt open buttons = 5 semantics buttons.
          expect(
            find.semantics.byFlag(SemanticsFlag.isButton).evaluate(),
            hasLength(5),
          );
          final pendingChip = find.ancestor(
            of: find.text('Pending (1)'),
            matching: find.byType(BouncingButton),
          );
          expect(tester.getSize(pendingChip).height, greaterThanOrEqualTo(48));

          await tester.tap(find.text('Pending (1)'));
          await tester.pumpAndSettle();
          expect(find.text('October 2026 Dues'), findsOneWidget);
          expect(find.text('September 2026 Dues'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets('ReceiptCard wraps date and pill cleanly at 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: ReceiptCard(
              invoice: RentInvoice.fromJson(const {
                'id': 'inv-partial',
                'amount_due': 5000,
                'amount_paid': 1500,
                'month_year': 'October 2026',
                'created_at': '2026-10-02T10:00:00Z',
              }),
              now: DateTime.utc(2026, 10, 10),
              onOpen: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('PARTIAL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('PaymentsSegmentedControl', () {
    testWidgets(
      'supports RTL alignment, >=48dp height, single semantics with selection, and accessible dark danger badge',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final snapshot = PaymentsSnapshot.compute(
            invoices: [
              RentInvoice.fromJson(const {'id': '1', 'amount_due': 500}),
            ],
            profile: ResidentProfile.empty,
          );
          var selected = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: StatefulBuilder(
                    builder: (context, setState) => PaymentsSegmentedControl(
                      selectedIndex: selected,
                      snapshot: snapshot,
                      onChanged: (i) => setState(() => selected = i),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final controlSize = tester.getSize(
            find.byType(PaymentsSegmentedControl),
          );
          expect(controlSize.height, greaterThanOrEqualTo(48));
          expect(find.byType(FittedBox), findsNothing);
          expect(find.byType(AnimatedOpacity), findsNothing);

          final align = tester.widget<AnimatedAlign>(
            find.byType(AnimatedAlign),
          );
          expect(align.alignment, AlignmentDirectional.centerStart);

          final buttons = find.semantics
              .byFlag(SemanticsFlag.isButton)
              .evaluate()
              .toList();
          expect(buttons, hasLength(2));
          final duesTab = find.semantics
              .byLabel(RegExp('Dues & Pay'))
              .evaluate()
              .single;
          final historyTab = find.semantics
              .byLabel(RegExp('History & Receipts'))
              .evaluate()
              .single;
          expect(
            duesTab
                .getSemanticsData()
                .flagsCollection
                .isSelected
                .toBoolOrNull(),
            isTrue,
          );
          expect(
            historyTab
                .getSemanticsData()
                .flagsCollection
                .isSelected
                .toBoolOrNull(),
            isFalse,
          );

          // Verify dark danger badge text color has >= 4.5:1 contrast on AppPalette.dark.statusDanger.
          final badgeText = tester.widget<Text>(find.text('₹500'));
          expect(
            _contrastRatio(
              badgeText.style!.color!,
              AppPalette.dark.statusDanger,
            ),
            greaterThanOrEqualTo(4.5),
          );

          await tester.tap(find.text('History & Receipts'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<AnimatedAlign>(find.byType(AnimatedAlign)).alignment,
            AlignmentDirectional.centerEnd,
          );
        } finally {
          semantics.dispose();
        }
      },
    );
  });

  group('PaymentMethodSheet', () {
    testWidgets(
      'returns Paytm UpiApp?, supports QR semantics and in-sheet copy feedback >= 48dp',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        var copiedText = '';
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copiedText =
                    (call.arguments as Map<dynamic, dynamic>)['text'] as String;
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        UpiApp? chosen;
        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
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

        final sheetFuture = PaymentMethodSheet.show(
          rootContext,
          billingLabel: 'October 2026',
          request: const UpiPaymentRequest(amount: 1250, note: 'Rent Oct'),
          showQr: true,
        ).then((app) => chosen = app);

        await tester.pumpAndSettle();
        expect(find.text('Paytm'), findsOneWidget);
        expect(find.text('Google Pay'), findsOneWidget);
        expect(find.text('PhonePe UPI'), findsOneWidget);
        expect(find.text('Any UPI App'), findsOneWidget);
        expect(find.bySemanticsLabel('UPI QR code for ₹1,250'), findsOneWidget);

        final copyButton = find.ancestor(
          of: find.text(HostelPaymentConfig.upiId),
          matching: find.byType(BouncingButton),
        );
        expect(tester.getSize(copyButton).height, greaterThanOrEqualTo(48));

        await tester.ensureVisible(copyButton);
        await tester.pumpAndSettle();
        await tester.tap(copyButton);
        await tester.pump();
        expect(copiedText, HostelPaymentConfig.upiId);
        expect(find.text('UPI ID copied'), findsOneWidget);

        await tester.ensureVisible(find.text('Paytm'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paytm'));
        await tester.pumpAndSettle();
        await sheetFuture;
        expect(chosen, UpiApp.paytm);
      },
    );

    testWidgets(
      'toggles QR visibility cleanly when opened with showQr: false',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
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

        final sheetFuture = PaymentMethodSheet.show(
          rootContext,
          billingLabel: 'October 2026',
          request: const UpiPaymentRequest(amount: 1250, note: 'Rent Oct'),
          showQr: false,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sheet-qr-visible')), findsNothing);
        expect(find.text('Show UPI QR code'), findsOneWidget);

        await tester.ensureVisible(find.text('Show UPI QR code'));
        await tester.tap(find.text('Show UPI QR code'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('sheet-qr-visible')), findsOneWidget);
        expect(find.text('Hide QR code'), findsOneWidget);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await sheetFuture, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ReceiptDialog', () {
    testWidgets(
      'returns bool, renders OVERDUE/PARTIAL/Amount received parity and inline error banner',
      (tester) async {
        const channel = MethodChannel('net.nfet.printing');
        var failShare = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'sharePdf') {
                if (failShare) {
                  throw PlatformException(code: 'share_failed');
                }
                return 1;
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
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

        final partialOverdue = RentInvoice.fromJson(const {
          'id': 'inv-dialog-1',
          'amount_due': 9000,
          'amount_paid': 2000,
          'due_date': '2026-10-01',
          'month_year': 'October 2026',
        });

        final resultFuture = ReceiptDialog.show(
          rootContext,
          invoice: partialOverdue,
          profile: const ResidentProfile(
            name: 'Resident Name',
            roomNo: '101',
            bedNo: 'A',
          ),
          now: DateTime.utc(2026, 10, 10),
        );

        await tester.pumpAndSettle();
        expect(find.text('OVERDUE'), findsOneWidget);
        expect(find.text('Amount received'), findsOneWidget);

        Future<void> waitForExportDone() async {
          final stopwatch = Stopwatch()..start();
          while (find.text('Preparing PDF…').evaluate().isNotEmpty) {
            if (stopwatch.elapsed > const Duration(seconds: 15)) {
              fail('Timed out waiting for PDF export to finish');
            }
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.pump();
        }

        // Failing PDF export shows inline error banner (no SnackBar behind barrier).
        await tester.tap(find.text('Download Invoice PDF'));
        await tester.pump();
        await waitForExportDone();
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);

        failShare = false;
        await tester.tap(find.text('Download Invoice PDF'));
        await tester.pump();
        await waitForExportDone();
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.error_outline_rounded), findsNothing);

        await tester.tap(find.byTooltip('Close invoice'));
        await tester.pumpAndSettle();
        expect(await resultFuture, isTrue);

        // Non-overdue partial invoice displays PARTIAL badge and returns false when closed.
        final partialFuture = ReceiptDialog.show(
          rootContext,
          invoice: RentInvoice.fromJson(const {
            'id': 'inv-dialog-2',
            'amount_due': 9000,
            'amount_paid': 2000,
            'due_date': '2026-10-25',
            'month_year': 'October 2026',
          }),
          profile: const ResidentProfile(name: 'Resident Name'),
          now: DateTime.utc(2026, 10, 10),
        );
        await tester.pumpAndSettle();
        expect(find.text('PARTIAL'), findsOneWidget);
        await tester.tap(find.byTooltip('Close invoice'));
        await tester.pumpAndSettle();
        expect(await partialFuture, isFalse);
      },
    );
  });

  group('SecurityDepositCard & UPISection', () {
    testWidgets(
      'SecurityDepositCard adds Not recorded semantics for null amount',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SecurityDepositCard(
                    profile: ResidentProfile(
                      name: 'Resident',
                      depositPaid: false,
                    ),
                  ),
                  SecurityDepositCard(
                    profile: ResidentProfile(
                      name: 'Resident',
                      depositPaid: true,
                      securityDeposit: 10000,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Not recorded'), findsOneWidget);
        expect(find.text('UNPAID'), findsOneWidget);
        expect(find.text('SECURED'), findsOneWidget);
        expect(find.text('₹10,000'), findsOneWidget);
      },
    );

    testWidgets(
      'UPISection handles 0 DPR cacheWidth, single button semantics, and compact 2x2 layout',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          tester.view.physicalSize = const Size(260, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          UpiApp? tapped;
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  devicePixelRatio: 0.0,
                  textScaler: const TextScaler.linear(2),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: UPISection(
                    enabled: true,
                    onPay: (app) => tapped = app,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.semantics.byFlag(SemanticsFlag.isButton).evaluate(),
            hasLength(4),
          );
          await tester.tap(find.text('Paytm'));
          expect(tapped, UpiApp.paytm);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  });
}
