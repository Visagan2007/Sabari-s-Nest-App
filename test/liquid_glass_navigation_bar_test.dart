import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/liquid_glass_navigation_bar.dart';

const _destinations = [
  LiquidGlassDestination(
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    label: 'Home',
  ),
  LiquidGlassDestination(
    icon: Icons.door_front_door_outlined,
    selectedIcon: Icons.door_front_door,
    label: 'My Room',
  ),
  LiquidGlassDestination(
    icon: Icons.payments_outlined,
    selectedIcon: Icons.payments,
    label: 'Payments',
  ),
  LiquidGlassDestination(
    icon: Icons.confirmation_number_outlined,
    selectedIcon: Icons.confirmation_number,
    label: 'Tickets',
  ),
  LiquidGlassDestination(
    icon: Icons.badge_outlined,
    selectedIcon: Icons.badge,
    label: 'Outpass',
  ),
];

Finder _tab(int index) => find.byKey(ValueKey('liquid-glass-tab-$index'));

Widget _harness({
  required List<int> taps,
  int initialIndex = 0,
  double textScale = 1,
  bool disableAnimations = false,
  bool highContrast = false,
  TextDirection direction = TextDirection.ltr,
}) {
  var currentIndex = initialIndex;
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: disableAnimations,
        highContrast: highContrast,
      ),
      child: Directionality(textDirection: direction, child: child!),
    ),
    home: StatefulBuilder(
      builder: (context, setState) => Scaffold(
        extendBody: true,
        body: const SizedBox.expand(),
        bottomNavigationBar: LiquidGlassNavigationBar(
          currentIndex: currentIndex,
          destinations: _destinations,
          onTap: (index) {
            taps.add(index);
            setState(() => currentIndex = index);
          },
        ),
      ),
    ),
  );
}

Finder _selectionLens() => find
    .descendant(
      of: find.byKey(const ValueKey('liquid-glass-selection')),
      matching: find.byType(FractionallySizedBox),
    )
    .first;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final previousTheme = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = false;
    addTearDown(() => isBlackAndWhiteTheme.value = previousTheme);
  });

  testWidgets('all destinations select once and expose one labeled action', (
    tester,
  ) async {
    try {
      final taps = <int>[];
      await tester.pumpWidget(_harness(taps: taps));

      for (var index = 0; index < _destinations.length; index++) {
        await tester.tap(_tab(index));
        await tester.pumpAndSettle();
        expect(taps, List.generate(index + 1, (value) => value));

        final accessibleNodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .toList();
        for (var other = 0; other < _destinations.length; other++) {
          final label = _destinations[other].label;
          expect(find.text(label), findsOneWidget);
          expect(
            accessibleNodes.where((node) => node.label == label),
            hasLength(1),
            reason: '$label must have exactly one screen-reader action.',
          );
          final data = tester.getSemantics(_tab(other)).getSemanticsData();
          expect(data.label, label);
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          expect(
            data.flagsCollection.isSelected,
            other == index ? Tristate.isTrue : Tristate.isFalse,
          );
        }
      }

      final home = tester.getSemantics(_tab(0));
      home.owner!.performAction(home.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(taps, [0, 1, 2, 3, 4, 0]);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, semanticsEnabled: true);

  testWidgets('narrow screens with large text keep every touch target usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps, textScale: 2));
    await tester.pumpAndSettle();

    for (var index = 0; index < _destinations.length; index++) {
      final rect = tester.getRect(_tab(index));
      expect(rect.width, greaterThanOrEqualTo(48));
      expect(rect.height, greaterThanOrEqualTo(48));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      await tester.tapAt(Offset(rect.center.dx, rect.bottom - 2));
      await tester.pumpAndSettle();
    }
    expect(taps, [0, 1, 2, 3, 4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion moves selection to the destination immediately', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps, disableAnimations: true));
    await tester.tap(_tab(4));
    await tester.pump();

    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(4)).dx, 1),
    );
    expect(taps, [4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RTL selection follows the actual destination positions', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps, direction: TextDirection.rtl));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(_tab(0)).dx,
      greaterThan(tester.getCenter(_tab(4)).dx),
    );
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(0)).dx, 1),
    );

    for (final index in [2, 4]) {
      await tester.tap(_tab(index));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(_selectionLens()).dx,
        closeTo(tester.getCenter(_tab(index)).dx, 1),
      );
    }
    expect(taps, [2, 4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('focused destination activates once with Enter and Space', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps));
    final focus = Focus.of(tester.element(find.text('Tickets')));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, [3]);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(taps, [3, 3]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'theme changes preserve selection with high contrast and large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final taps = <int>[];
      await tester.pumpWidget(
        _harness(taps: taps, textScale: 2, highContrast: true),
      );
      await tester.tap(_tab(2));
      await tester.pumpAndSettle();

      isBlackAndWhiteTheme.value = true;
      await tester.pumpAndSettle();
      expect(taps, [2]);
      expect(
        tester
            .widget<LiquidGlassNavigationBar>(
              find.byType(LiquidGlassNavigationBar),
            )
            .currentIndex,
        2,
      );
      expect(
        tester.getCenter(_selectionLens()).dx,
        closeTo(tester.getCenter(_tab(2)).dx, 1),
      );

      await tester.tap(_tab(4));
      await tester.pumpAndSettle();
      isBlackAndWhiteTheme.value = false;
      await tester.pumpAndSettle();
      expect(taps, [2, 4]);
      expect(
        tester.getCenter(_selectionLens()).dx,
        closeTo(tester.getCenter(_tab(4)).dx, 1),
      );
      for (var index = 0; index < _destinations.length; index++) {
        final size = tester.getSize(_tab(index));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    },
  );
}
