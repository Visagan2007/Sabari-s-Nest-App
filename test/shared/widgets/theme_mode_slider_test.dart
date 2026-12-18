import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/widgets/theme_mode_slider.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    final prev = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = false;
    addTearDown(() => isBlackAndWhiteTheme.value = prev);
  });

  testWidgets(
    'exposes mutually exclusive button semantics, excludes badge, meets 48dp height, and removes dead AnimatedOpacity',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        ThemeMode mode = ThemeMode.light;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => ThemeModeSlider(
                  currentMode: mode,
                  onModeChanged: (next) => setState(() => mode = next),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AnimatedOpacity), findsNothing);
        for (final label in ['Light', 'Dark', 'System']) {
          final ink = find.widgetWithText(InkWell, label);
          expect(tester.getSize(ink).height, greaterThanOrEqualTo(48));
        }

        final accessibleLabels = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((n) => n.label)
            .where((l) => l.isNotEmpty)
            .toList();
        expect(accessibleLabels.where((l) => l == 'Light'), hasLength(1));
        expect(accessibleLabels.where((l) => l == 'Dark'), hasLength(1));
        expect(accessibleLabels.where((l) => l == 'System'), hasLength(1));

        for (final label in ['Light', 'Dark', 'System']) {
          final node = tester
              .getSemantics(find.widgetWithText(InkWell, label))
              .getSemanticsData();
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
          expect(
            node.flagsCollection.isSelected,
            label == 'Light' ? Tristate.isTrue : Tristate.isFalse,
          );
        }
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets('supports RTL alignment and RTL-aware horizontal drag', (
    tester,
  ) async {
    final changes = <ThemeMode>[];
    Widget harness(TextDirection direction, ThemeMode initial) => MaterialApp(
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: SizedBox(
            width: 360,
            child: StatefulBuilder(
              builder: (context, setState) {
                var current = initial;
                return ThemeModeSlider(
                  currentMode: current,
                  onModeChanged: (next) {
                    changes.add(next);
                    setState(() => current = next);
                  },
                );
              },
            ),
          ),
        ),
      ),
    );

    final sliderTrack = find
        .descendant(
          of: find.byType(ThemeModeSlider),
          matching: find.byType(AnimatedContainer),
        )
        .first;

    await tester.pumpWidget(harness(TextDirection.ltr, ThemeMode.light));
    await tester.pumpAndSettle();
    await tester.drag(sliderTrack, const Offset(130, 0));
    await tester.pumpAndSettle();
    expect(changes.last, ThemeMode.dark);

    changes.clear();
    await tester.pumpWidget(harness(TextDirection.rtl, ThemeMode.light));
    await tester.pumpAndSettle();

    final lightCenter = tester.getCenter(find.widgetWithText(InkWell, 'Light'));
    final systemCenter = tester.getCenter(
      find.widgetWithText(InkWell, 'System'),
    );
    expect(lightCenter.dx, greaterThan(systemCenter.dx));

    final pillAlign = find.byWidgetPredicate(
      (w) => w is Align && w.alignment is AlignmentDirectional,
    );
    expect(pillAlign, findsOneWidget);
    final pill = find.descendant(
      of: pillAlign,
      matching: find.byType(FractionallySizedBox),
    );
    expect(tester.getCenter(pill).dx, closeTo(lightCenter.dx, 2));

    // Drag left in RTL moves from Light toward Dark/System.
    await tester.drag(sliderTrack, const Offset(-130, 0));
    await tester.pumpAndSettle();
    expect(changes.last, ThemeMode.dark);
  });

  testWidgets(
    'derives contrast from Theme brightness and dark pill surface without ThemeColors.isDark',
    (tester) async {
      // Global ThemeColors.isDark is false, yet dark pill has white text.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: ThemeModeSlider(
              currentMode: ThemeMode.dark,
              onModeChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final darkLabelStyle = tester
          .widget<AnimatedDefaultTextStyle>(
            find
                .ancestor(
                  of: find.text('Dark').last,
                  matching: find.byType(AnimatedDefaultTextStyle),
                )
                .first,
          )
          .style;
      expect(darkLabelStyle.color, Colors.white);

      // ThemeData.dark() themes slider even when global isBlackAndWhiteTheme is false.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: ThemeModeSlider(
              currentMode: ThemeMode.light,
              onModeChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final headerColor = tester
          .widget<Text>(find.text('App Theme Mode'))
          .style
          ?.color;
      expect(headerColor, AppPalette.dark.ink900);

      final lightLabelStyle = tester
          .widget<AnimatedDefaultTextStyle>(
            find
                .ancestor(
                  of: find.text('Light').last,
                  matching: find.byType(AnimatedDefaultTextStyle),
                )
                .first,
          )
          .style;
      expect(lightLabelStyle.color, AppPalette.light.ink900);
    },
  );

  testWidgets('ignores taps and drags when onModeChanged is null', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ThemeModeSlider(currentMode: ThemeMode.light)),
      ),
    );
    await tester.pumpAndSettle();

    final sliderTrack = find
        .descendant(
          of: find.byType(ThemeModeSlider),
          matching: find.byType(AnimatedContainer),
        )
        .first;
    await tester.tap(find.widgetWithText(InkWell, 'Dark'));
    await tester.pumpAndSettle();
    await tester.drag(sliderTrack, const Offset(150, 0));
    await tester.pumpAndSettle();

    final pillAlign = find.byWidgetPredicate(
      (w) => w is Align && w.alignment is AlignmentDirectional,
    );
    final pill = find.descendant(
      of: pillAlign,
      matching: find.byType(FractionallySizedBox),
    );
    final lightCenter = tester.getCenter(find.widgetWithText(InkWell, 'Light'));
    expect(tester.getCenter(pill).dx, closeTo(lightCenter.dx, 2));
  });
}
