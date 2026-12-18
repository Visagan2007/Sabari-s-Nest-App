import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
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
    final handle = tester.ensureSemantics();
    try {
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
      final node = tester.getSemantics(find.byType(BouncingButton));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(taps, 2);
      expect(tester.takeException(), isNull);
    } finally {
      handle.dispose();
    }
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

  testWidgets('BouncingButton enforces 48x48 tap target with compact opt-out', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              BouncingButton(
                onTap: () {},
                child: const SizedBox(
                  key: ValueKey('compact-default'),
                  width: 20,
                  height: 20,
                ),
              ),
              BouncingButton(
                onTap: () {},
                minTapTargetSize: Size.zero,
                child: const SizedBox(
                  key: ValueKey('compact-opt-out'),
                  width: 20,
                  height: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final defaultButton = find.ancestor(
      of: find.byKey(const ValueKey('compact-default')),
      matching: find.byType(BouncingButton),
    );
    expect(tester.getSize(defaultButton).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(defaultButton).height, greaterThanOrEqualTo(48));

    final optOutButton = find.ancestor(
      of: find.byKey(const ValueKey('compact-opt-out')),
      matching: find.byType(BouncingButton),
    );
    expect(tester.getSize(optOutButton), const Size(20, 20));
  });

  testWidgets(
    'BouncingButton supports non-merged semantics, explicit semanticLabel, and keyboard focus ring',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  BouncingButton(
                    mergeSemantics: false,
                    onTap: () {},
                    child: Row(
                      children: [
                        const Text('Card title'),
                        TextButton(
                          onPressed: () {},
                          child: const Text('Inner action'),
                        ),
                      ],
                    ),
                  ),
                  BouncingButton(
                    semanticLabel: 'Open profile',
                    excludeChildSemantics: true,
                    onTap: () {},
                    child: const Text('S'),
                  ),
                ],
              ),
            ),
          ),
        );

        final nodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((n) => n.label)
            .where((l) => l.isNotEmpty)
            .toList();
        expect(nodes, contains('Inner action'));
        expect(nodes, contains('Open profile'));
        expect(nodes, isNot(contains('S')));

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focusDecorators = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .where((box) {
              final decoration = box.decoration;
              return box.position == DecorationPosition.foreground &&
                  decoration is BoxDecoration &&
                  decoration.border != null;
            });
        expect(focusDecorators, isNotEmpty);
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets('BouncingButton rim taps around compact child fire onTap', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: BouncingButton(
              onTap: () => taps++,
              child: const SizedBox(
                key: ValueKey('compact-hit-target'),
                width: 20,
                height: 20,
              ),
            ),
          ),
        ),
      ),
    );

    final buttonRect = tester.getRect(find.byType(BouncingButton));
    final childRect = tester.getRect(
      find.byKey(const ValueKey('compact-hit-target')),
    );
    expect(buttonRect.width, greaterThanOrEqualTo(48));
    expect(buttonRect.height, greaterThanOrEqualTo(48));

    final rimPoint = buttonRect.topLeft + const Offset(4, 4);
    expect(childRect.contains(rimPoint), isFalse);

    final tapPaddingBox = tester.renderObject<RenderBox>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('compact-hit-target')),
            matching: find.byWidgetPredicate(
              (widget) => widget is SingleChildRenderObjectWidget,
            ),
          )
          .first,
    );
    expect(
      tapPaddingBox.hitTest(BoxHitTestResult(), position: const Offset(-5, -5)),
      isFalse,
    );
    expect(
      tapPaddingBox.hitTest(
        BoxHitTestResult(),
        position: const Offset(100, 100),
      ),
      isFalse,
    );

    await tester.tapAt(rimPoint);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets(
    'BouncingButton non-button label tap does not hijack to centered inner button',
    (tester) async {
      var outerTaps = 0;
      var innerTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: BouncingButton(
                mergeSemantics: false,
                onTap: () => outerTaps++,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      key: ValueKey('non-button-slot'),
                      padding: EdgeInsets.all(16),
                      child: Text('Card'),
                    ),
                    TextButton(
                      onPressed: () => innerTaps++,
                      child: const Text('Inner action'),
                    ),
                    const SizedBox(width: 100, height: 48),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final rowRect = tester.getRect(find.byType(Row));
      final innerBtnRect = tester.getRect(find.byType(TextButton));
      expect(innerBtnRect.contains(rowRect.center), isTrue);

      // Tap non-interactive padding in non-button-slot (super.hitTest is false)
      // and verify outer BouncingButton fires rather than the centered TextButton.
      final slotTopLeft = tester.getTopLeft(
        find.byKey(const ValueKey('non-button-slot')),
      );
      await tester.tapAt(slotTopLeft + const Offset(4, 4));
      await tester.pump();
      expect(outerTaps, 1);
      expect(innerTaps, 0);

      await tester.tap(find.text('Card'));
      await tester.pump();
      expect(outerTaps, 2);
      expect(innerTaps, 0);

      await tester.tap(find.text('Inner action'));
      await tester.pump();
      expect(outerTaps, 2);
      expect(innerTaps, 1);
    },
  );
}
