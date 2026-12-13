import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:hostel_admin/app/startup_gate.dart';
import 'package:hostel_admin/shared/widgets/theme_mode_slider.dart';

void main() {
  testWidgets('theme options fit narrow layouts with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    ThemeMode? selected;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: ThemeModeSlider(
              currentMode: ThemeMode.light,
              onModeChanged: (mode) => selected = mode,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final label in ['Light', 'Dark', 'System']) {
      final option = find.widgetWithText(InkWell, label);
      expect(option, findsOneWidget);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(selected, ThemeMode.system);
  });

  testWidgets('wrapped material button exposes one enabled labeled action', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BouncingButton(
              onTap: () {},
              child: const ElevatedButton(
                onPressed: null,
                child: Text('Pay now'),
              ),
            ),
          ),
        ),
      );
      final data = tester
          .getSemantics(find.byType(MergeSemantics))
          .getSemanticsData();
      expect(data.label, 'Pay now');
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isEnabled, Tristate.isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
    } finally {
      handle.dispose();
    }
  });
  testWidgets('custom button can be activated once by Enter or screen reader', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BouncingButton(
            onTap: () => taps++,
            child: const Text('Continue'),
          ),
        ),
      ),
    );
    final detector = tester.widget<FocusableActionDetector>(
      find.byType(FocusableActionDetector),
    );
    final actionContext = tester.element(find.byType(GestureDetector).first);
    Focus.of(actionContext).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(taps, 1);
    expect(detector.enabled, isTrue);
    final semantics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byType(FocusableActionDetector),
            matching: find.byType(Semantics),
          )
          .first,
    );
    semantics.properties.onTap!();
    expect(taps, 2);
  });

  testWidgets('disabled custom button does not respond to taps', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: BouncingButton(child: Text('Unavailable'))),
      ),
    );
    await tester.tap(find.text('Unavailable'));
    await tester.pump();
    expect(
      tester
          .widget<FocusableActionDetector>(find.byType(FocusableActionDetector))
          .enabled,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup supports large text on a short viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 360);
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
        home: StartupGate(
          initialize: () async {
            throw StateError('fixture');
          },
          builder: (_) => const Text('Ready'),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Retry'), findsOneWidget);
  });
}
