import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/auth/auth_fluid_background.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/auth/signup_screen.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/core/theme/motion.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

double _contrastRatio(Color foreground, Color background) {
  final l1 = foreground.computeLuminance();
  final l2 = background.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

Widget _harness(Widget page) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
    child: child!,
  ),
  home: page,
);

Future<MockClient> _initialize(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final transport = MockClient(
    (request) async => http.Response(
      jsonEncode({
        'user': {'id': 'resident-1', 'email': 'resident@example.com'},
      }),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    ),
  );
  await tester.runAsync(
    () => Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      httpClient: transport,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('Realtime disabled in test'),
        disconnectOnEmptyChannelsAfter: Duration.zero,
      ),
    ),
  );
  return transport;
}

Future<void> _close(WidgetTester tester, MockClient transport) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await Supabase.instance.dispose();
    transport.close();
  });
}

void main() {
  testWidgets('pending approval fits large text and safely retries a failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transport = await _initialize(tester);
    final check = Completer<void>();
    var attempts = 0;
    try {
      await tester.pumpWidget(
        _harness(
          PendingApprovalScreen(
            profile: AccountProfile.fromJson({
              'id': 'resident-1',
              'name': 'Resident with a long family name',
              'role': 'professional',
              'is_approved': false,
            }, userId: 'resident-1'),
            onSignOut: () async {},
            onRefresh: () {
              attempts++;
              return check.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final button = find.widgetWithText(
        BouncingButton,
        'Check Approval Status',
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      final busyButton = find.byType(BouncingButton).first;
      expect(tester.widget<BouncingButton>(busyButton).onTap, isNull);
      await tester.tap(busyButton, warnIfMissed: false);
      await tester.pump();
      expect(attempts, 1);
      check.completeError(StateError('fixture failure'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Something went wrong'), findsOneWidget);
      expect(find.text('Check Approval Status'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      if (!check.isCompleted) check.complete();
      await _close(tester, transport);
    }
  });

  testWidgets(
    'signup verification remains readable on a narrow large-text screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final transport = await _initialize(tester);
      try {
        await tester.pumpWidget(_harness(const SignupScreen()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final entry in <int, String>{
          0: 'Resident',
          1: '9876543210',
          2: 'resident@example.com',
          3: 'valid-password',
        }.entries) {
          await tester.enterText(
            find.byType(TextField).at(entry.key),
            entry.value,
          );
        }
        await tester.pumpAndSettle();
        final submit = find.byType(FluidSubmitButton);
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        final stopwatch = Stopwatch()..start();
        while (find.byType(AlertDialog).evaluate().isEmpty) {
          if (stopwatch.elapsed > const Duration(seconds: 5)) {
            fail('Timed out waiting for Verify your email dialog');
          }
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.text('Verify your email'), findsOneWidget);
        expect(find.text('OK, I will check my email'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('OK, I will check my email'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'signup shows progress and validates fields without losing typed values',
    (tester) async {
      final transport = await _initialize(tester);
      try {
        await tester.pumpWidget(_harness(const SignupScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Resident details · 0 of 4 ready'), findsOneWidget);
        await tester.enterText(find.byType(TextField).at(0), 'Resident');
        await tester.enterText(find.byType(TextField).at(1), '9876543210');
        await tester.enterText(find.byType(TextField).at(2), 'invalid-email');
        await tester.enterText(find.byType(TextField).at(3), 'valid-password');
        await tester.pumpAndSettle();
        expect(find.text('Resident details · 3 of 4 ready'), findsOneWidget);
        final submit = find.byType(FluidSubmitButton);
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(find.text('Enter a valid email address.'), findsOneWidget);
        expect(find.text('Verify your email'), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(0))
              .controller!
              .text,
          'Resident',
        );
        await tester.enterText(
          find.byType(TextField).at(2),
          'resident@example.com',
        );
        await tester.pumpAndSettle();
        expect(find.text('Resident details · 4 of 4 ready'), findsOneWidget);
        expect(find.text('Enter a valid email address.'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets('fluid fields keep their label after text replaces the hint', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _harness(
        Scaffold(
          body: FluidTextField(
            label: 'Email Address',
            hint: 'name@example.com',
            icon: Icons.email,
            controller: controller,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'resident@example.com');
    await tester.pump();
    final fields = tester.semantics.simulatedAccessibilityTraversal().where(
      (node) => node.getSemanticsData().flagsCollection.isTextField,
    );
    expect(fields, hasLength(1));
    expect(fields.single.label, contains('Email Address'));
    expect(tester.takeException(), isNull);
  }, semanticsEnabled: true);

  testWidgets(
    'fluid field deduplicates visual label semantics and gates password toggle by enabled',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _harness(
            Scaffold(
              body: Column(
                children: [
                  FluidTextField(
                    label: 'Password',
                    hint: 'Enter password',
                    icon: Icons.lock,
                    controller: controller,
                    isPassword: true,
                    enabled: false,
                  ),
                ],
              ),
            ),
          ),
        );

        final textNodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .where((n) => n.label.contains('Password'))
            .toList();
        expect(textNodes, hasLength(1));
        expect(
          textNodes.single.getSemanticsData().flagsCollection.isTextField,
          isTrue,
        );

        expect(
          tester.widget<TextField>(find.byType(TextField)).obscureText,
          isTrue,
        );
        final toggleBtn = tester.widget<IconButton>(find.byType(IconButton));
        expect(toggleBtn.onPressed, isNull);
        final press = tester.widget<MotionPress>(
          find.ancestor(
            of: find.byType(IconButton),
            matching: find.byType(MotionPress),
          ),
        );
        expect(press.enabled, isFalse);

        await tester.tap(find.byType(IconButton));
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).obscureText,
          isTrue,
        );

        await tester.pumpWidget(
          _harness(
            Scaffold(
              body: FluidTextField(
                label: 'Password',
                hint: 'Enter password',
                icon: Icons.lock,
                controller: controller,
                isPassword: true,
                enabled: true,
              ),
            ),
          ),
        );
        await tester.tap(find.byType(IconButton));
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).obscureText,
          isFalse,
        );
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'FluidRoleToggle exposes mutually exclusive button semantics, avoids 0.55 alpha fade, and clamps narrow widths',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        var isFirst = true;
        await tester.pumpWidget(
          _harness(
            StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    FluidRoleToggle(
                      isFirstSelected: isFirst,
                      firstLabel: 'Resident Sign In',
                      firstIcon: Icons.person,
                      secondLabel: 'Staff & Warden',
                      secondIcon: Icons.admin_panel_settings,
                      onChanged: (v) => setState(() => isFirst = v),
                    ),
                    FluidRoleToggle(
                      isFirstSelected: true,
                      firstLabel: 'Disabled One',
                      firstIcon: Icons.person,
                      secondLabel: 'Disabled Two',
                      secondIcon: Icons.work,
                      enabled: false,
                      onChanged: (_) {},
                    ),
                    SizedBox(
                      width: 2,
                      child: FluidRoleToggle(
                        isFirstSelected: true,
                        firstLabel: 'A',
                        firstIcon: Icons.person,
                        secondLabel: 'B',
                        secondIcon: Icons.work,
                        enabled: false,
                        onChanged: (_) {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(AnimatedOpacity), findsNothing);

        final firstToggle = find.byType(FluidRoleToggle).first;
        final nodes = tester.semantics.simulatedAccessibilityTraversal().where((
          node,
        ) {
          final data = node.getSemanticsData();
          return data.flagsCollection.isButton &&
              (data.label == 'Resident Sign In' ||
                  data.label == 'Staff & Warden');
        }).toList();
        expect(nodes, hasLength(2));
        expect(
          nodes[0].getSemanticsData().flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(
          nodes[1].getSemanticsData().flagsCollection.isSelected,
          Tristate.isFalse,
        );
        expect(
          nodes[0]
              .getSemanticsData()
              .flagsCollection
              .isInMutuallyExclusiveGroup,
          isTrue,
        );
        expect(
          nodes[0].getSemanticsData().flagsCollection.isEnabled,
          Tristate.isTrue,
        );

        await tester.tap(
          find.descendant(
            of: firstToggle,
            matching: find.text('Staff & Warden'),
          ),
        );
        await tester.pumpAndSettle();
        expect(isFirst, isFalse);

        final disabledNodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .where((node) {
              final data = node.getSemanticsData();
              return data.flagsCollection.isButton &&
                  (data.label == 'Disabled One' ||
                      data.label == 'Disabled Two');
            })
            .toList();
        expect(disabledNodes, hasLength(2));
        expect(
          disabledNodes[0].getSemanticsData().flagsCollection.isEnabled,
          Tristate.isFalse,
        );
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'FluidSubmitButton expands for multi-line scaled text and labels loading spinner',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _harness(
            Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 180,
                  child: Column(
                    children: [
                      FluidSubmitButton(
                        label: 'Continue to Digital Key Verification Flow',
                        icon: Icons.arrow_forward,
                        onPressed: () {},
                      ),
                      const SizedBox(height: 12),
                      FluidSubmitButton(
                        label: 'Sign In securely',
                        icon: Icons.arrow_forward,
                        isLoading: true,
                        onPressed: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.bySemanticsLabel('Sign In securely in progress'),
          findsOneWidget,
        );
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'signup AppBar back button meets 48x48 target and guidelines checkbox merges semantics with inkwell tap',
    (tester) async {
      final handle = tester.ensureSemantics();
      final transport = await _initialize(tester);
      try {
        await tester.pumpWidget(_harness(const SignupScreen()));
        await tester.pumpAndSettle();

        final backButton = find.widgetWithIcon(
          IconButton,
          Icons.arrow_back_rounded,
        );
        expect(backButton, findsOneWidget);
        expect(tester.widget<IconButton>(backButton).tooltip, 'Back');
        final backSize = tester.getSize(backButton);
        expect(backSize.width, greaterThanOrEqualTo(48));
        expect(backSize.height, greaterThanOrEqualTo(48));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        final guidelinesText = find.textContaining(
          "I accept Sabari Nest's resident guidelines",
        );
        await tester.ensureVisible(guidelinesText);
        final checkboxMerge = find.ancestor(
          of: guidelinesText,
          matching: find.byType(MergeSemantics),
        );
        expect(checkboxMerge, findsOneWidget);
        final checkboxSem = tester
            .getSemantics(checkboxMerge)
            .getSemanticsData();
        expect(checkboxSem.flagsCollection.isChecked, CheckedState.isTrue);
        expect(checkboxSem.flagsCollection.isEnabled, Tristate.isTrue);
        expect(checkboxSem.label, contains('resident guidelines'));

        await tester.tap(guidelinesText);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
        expect(
          tester
              .widget<FluidSubmitButton>(find.byType(FluidSubmitButton))
              .onPressed,
          isNull,
        );
        await tester.tap(guidelinesText);
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
        expect(
          tester
              .widget<FluidSubmitButton>(find.byType(FluidSubmitButton))
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
        handle.dispose();
      }
    },
  );

  testWidgets(
    'pending approval wraps long applicant details cleanly and exposes spinner semantics',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final handle = tester.ensureSemantics();
      final transport = await _initialize(tester);
      final check = Completer<void>();
      try {
        await tester.pumpWidget(
          _harness(
            PendingApprovalScreen(
              profile: AccountProfile.fromJson({
                'id': 'resident-1',
                'name': 'Very Long Resident Applicant Family Name',
                'role': 'professional',
                'is_approved': false,
              }, userId: 'resident-1'),
              onSignOut: () async {},
              onRefresh: () => check.future,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final wrapFinder = find.byType(Wrap);
        expect(tester.getSize(wrapFinder).width, greaterThan(200));

        final button = find.widgetWithText(
          BouncingButton,
          'Check Approval Status',
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        expect(
          find.bySemanticsLabel('Checking approval status'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        if (!check.isCompleted) check.complete();
        await _close(tester, transport);
        handle.dispose();
      }
    },
  );

  test('auth light and dark AppPalette tokens meet WCAG AA 4.5:1 contrast', () {
    for (final palette in [AppPalette.light, AppPalette.dark]) {
      final card = palette.isDark ? palette.cardColor : palette.surface0;
      final secondary = palette.isDark ? palette.ink500 : palette.ink700;
      final hint = palette.isDark ? palette.ink500 : const Color(0xFF59615D);

      expect(_contrastRatio(palette.ink900, card), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(palette.ink700, card), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(secondary, card), greaterThanOrEqualTo(4.5));
      expect(
        _contrastRatio(hint, palette.surface50),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrastRatio(palette.brand700, card), greaterThanOrEqualTo(4.5));
      expect(
        _contrastRatio(palette.onBrand, palette.brand700),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(palette.statusWarning, palette.warningBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(palette.statusDanger, palette.pink100),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(palette.brand700, palette.brand100),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(palette.ink700, palette.surfaceContainer),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets(
    'SignupScreen back and password toggle IconButtons keep >=48x48 targets under shrinkWrap',
    (tester) async {
      final handle = tester.ensureSemantics();
      final transport = await _initialize(tester);
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              Brightness.light,
            ).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
            home: const SignupScreen(),
          ),
        );
        await tester.pumpAndSettle();

        final backButton = find.widgetWithIcon(
          IconButton,
          Icons.arrow_back_rounded,
        );
        final passwordToggle = find.byTooltip('Show password');
        expect(backButton, findsOneWidget);
        expect(passwordToggle, findsOneWidget);

        final backSize = tester.getSize(backButton);
        expect(backSize.width, greaterThanOrEqualTo(48));
        expect(backSize.height, greaterThanOrEqualTo(48));
        expect(
          tester.getSemantics(backButton).rect.width,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester.getSemantics(backButton).rect.height,
          greaterThanOrEqualTo(48),
        );

        final toggleSize = tester.getSize(passwordToggle);
        expect(toggleSize.width, greaterThanOrEqualTo(48));
        expect(toggleSize.height, greaterThanOrEqualTo(48));
        expect(
          tester.getSemantics(passwordToggle).rect.width,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester.getSemantics(passwordToggle).rect.height,
          greaterThanOrEqualTo(48),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
        handle.dispose();
      }
    },
  );
}
