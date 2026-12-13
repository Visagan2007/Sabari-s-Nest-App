import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/auth/auth_fluid_background.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/auth/signup_screen.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
      await tester.pump();
      final submit = tester.widget<BouncingButton>(button).onTap!;
      submit();
      submit();
      await tester.pumpAndSettle();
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
        tester
            .widget<FluidSubmitButton>(find.byType(FluidSubmitButton))
            .onPressed!();
        for (var attempt = 0; attempt < 30; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.byType(AlertDialog).evaluate().isNotEmpty) break;
        }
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
        tester
            .widget<FluidSubmitButton>(find.byType(FluidSubmitButton))
            .onPressed!();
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
}
