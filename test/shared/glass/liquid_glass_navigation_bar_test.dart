import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_bubble.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_surface.dart';
import 'package:material_ui/material_ui.dart';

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
  VoidCallback? onReselect,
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
          onReselect: onReselect,
          onTap: (index) {
            taps.add(index);
            setState(() => currentIndex = index);
          },
        ),
      ),
    ),
  );
}

Finder _selectionLens() => find.byKey(const ValueKey('liquid-glass-selection'));

Rect _selectionPaintBounds(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byKey(const ValueKey('liquid-glass-selection')),
        matching: find.byType(LiquidGlassSelectionLens),
      )
      .first,
);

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

  for (final direction in TextDirection.values) {
    testWidgets(
      'inactive tab presses cannot start drag selection in ${direction.name}',
      (tester) async {
        final vibrations = <Object?>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') {
            vibrations.add(call.arguments);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final taps = <int>[];
        var reselects = 0;
        await tester.pumpWidget(
          _harness(
            taps: taps,
            initialIndex: 2,
            direction: direction,
            onReselect: () => reselects++,
          ),
        );
        await tester.pumpAndSettle();
        final idle = _selectionPaintBounds(tester);
        final selectedCenter = tester.getCenter(_tab(2));

        for (final cancel in [false, true]) {
          final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(_selectionPaintBounds(tester), idle);

          // Crossing the selected tab must not enable an inactive-origin drag.
          for (final index in [2, 4]) {
            await gesture.moveTo(tester.getCenter(_tab(index)));
            await tester.pumpAndSettle();
            expect(
              tester.getCenter(_selectionLens()).dx,
              closeTo(selectedCenter.dx, 1),
            );
            expect(_selectionPaintBounds(tester), idle);
            expect(taps, isEmpty);
            expect(reselects, 0);
            expect(vibrations, isEmpty);
          }
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await tester.pumpAndSettle();
          expect(_selectionPaintBounds(tester), idle);
          expect(taps, isEmpty);
          expect(reselects, 0);
          expect(vibrations, isEmpty);
        }

        await tester.tap(_tab(1));
        await tester.pumpAndSettle();
        expect(taps, [1]);
        expect(vibrations, ['HapticFeedbackType.selectionClick']);

        final selectedDrag = await tester.startGesture(
          tester.getCenter(_tab(1)),
        );
        await selectedDrag.moveTo(tester.getCenter(_tab(3)));
        await tester.pump();
        expect(
          tester.getCenter(_selectionLens()).dx,
          closeTo(tester.getCenter(_tab(3)).dx, 1),
        );
        expect(taps, [1]);
        await selectedDrag.up();
        await tester.pumpAndSettle();
        expect(taps, [1, 3]);
        expect(reselects, 0);
        expect(vibrations, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('drag follows the finger and commits once on release', (
    tester,
  ) async {
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, onReselect: () => reselects++),
    );
    final position = Offset.lerp(
      tester.getCenter(_tab(1)),
      tester.getCenter(_tab(2)),
      0.35,
    )!;
    final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
    await gesture.moveTo(position);
    await tester.pump();

    expect(taps, isEmpty);
    expect(reselects, 0);
    expect(tester.getCenter(_selectionLens()).dx, closeTo(position.dx, 1));
    expect(
      tester.getCenter(_selectionLens()).dx,
      greaterThan(tester.getCenter(_tab(1)).dx),
    );

    await gesture.moveTo(tester.getCenter(_tab(3)));
    await tester.pump();
    expect(taps, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, [3]);
    expect(reselects, 0);
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(3)).dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('idle pill covers the icon and leaves the label outside', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_harness(taps: <int>[], initialIndex: 2));
    await tester.pumpAndSettle();
    final lens = _selectionPaintBounds(tester);
    final icon = tester.getRect(
      find.descendant(of: _tab(2), matching: find.byType(Icon)),
    );
    final label = tester.getRect(
      find.descendant(of: _tab(2), matching: find.byType(Text)),
    );
    expect(lens.contains(icon.topLeft), isTrue);
    expect(lens.contains(icon.bottomRight), isTrue);
    expect(lens.bottom, lessThan(label.top));
    expect(lens.width, lessThan(tester.getSize(_tab(2)).width));
    final gesture = await tester.startGesture(icon.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widget<LiquidGlassBubbleBackdrop>(
            find.byType(LiquidGlassBubbleBackdrop),
          )
          .refraction,
      0,
    );
    await gesture.moveTo(tester.getCenter(_tab(0)));
    await tester.pumpAndSettle();
    final held = _selectionPaintBounds(tester);
    expect(held.left, greaterThanOrEqualTo(0));
    expect(held.right, lessThanOrEqualTo(400));
    expect(held.width, greaterThan(lens.width * 1.4));
    expect(held.height, greaterThan(lens.height * 1.6));
    expect(
      tester
          .widget<LiquidGlassBubbleBackdrop>(
            find.byType(LiquidGlassBubbleBackdrop),
          )
          .refraction,
      greaterThan(0.95),
    );
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LiquidGlassBubbleBackdrop>(
            find.byType(LiquidGlassBubbleBackdrop),
          )
          .refraction,
      0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reversing an interrupted transition preserves lens position', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps));
    await tester.tap(_tab(4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final before = tester.getCenter(_selectionLens());
    final secondTap = await tester.startGesture(tester.getCenter(_tab(1)));
    await secondTap.up();
    await tester.pump();
    expect((tester.getCenter(_selectionLens()) - before).distance, lessThan(1));
    await tester.pumpAndSettle();
    expect(taps, [4, 1]);
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(1)).dx, 1),
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final cancel in [false, true]) {
    testWidgets(
      'held drag enlarges the glass lens and restores it on ${cancel ? 'cancel' : 'release'}',
      (tester) async {
        final taps = <int>[];
        await tester.pumpWidget(_harness(taps: taps, initialIndex: 1));
        await tester.pumpAndSettle();
        final idle = _selectionPaintBounds(tester).size;
        final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
        await gesture.moveTo(tester.getCenter(_tab(3)));
        await tester.pumpAndSettle();
        final held = _selectionPaintBounds(tester).size;

        expect(held.width, greaterThan(idle.width * 1.15));
        expect(held.height, greaterThan(idle.height * 1.15));
        expect(taps, isEmpty);

        if (cancel) {
          await gesture.cancel();
        } else {
          await gesture.up();
        }
        await tester.pumpAndSettle();
        final settled = _selectionPaintBounds(tester).size;
        expect(settled.width, closeTo(idle.width, 0.1));
        expect(settled.height, closeTo(idle.height, 0.1));
        expect(taps, cancel ? isEmpty : [3]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('holding the active pill lifts it until pointer release', (
    tester,
  ) async {
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, initialIndex: 1, onReselect: () => reselects++),
    );
    await tester.pumpAndSettle();
    final idle = _selectionPaintBounds(tester).size;
    final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final held = _selectionPaintBounds(tester).size;
    expect(held.width, greaterThan(idle.width * 1.15));
    expect(held.height, greaterThan(idle.height * 1.15));
    expect(taps, isEmpty);
    expect(reselects, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    final settled = _selectionPaintBounds(tester).size;
    expect(settled.width, closeTo(idle.width, 0.1));
    expect(settled.height, closeTo(idle.height, 0.1));
    expect(taps, isEmpty);
    expect(reselects, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'edge refraction and pill drags keep other icons and labels fixed',
    (tester) async {
      final taps = <int>[];
      await tester.pumpWidget(_harness(taps: taps));
      await tester.pumpAndSettle();
      final content = [
        for (var index = 1; index < _destinations.length; index++) ...[
          find.descendant(of: _tab(index), matching: find.byType(Icon)),
          find.descendant(of: _tab(index), matching: find.byType(Text)),
        ],
      ];
      final idle = content.map(tester.getCenter).toList();
      final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
      await tester.pump();
      for (var frame = 0; frame < 9; frame++) {
        if (frame == 2) await gesture.moveTo(tester.getCenter(_tab(2)));
        if (frame == 4) await gesture.moveTo(tester.getCenter(_tab(4)));
        await tester.pump(const Duration(milliseconds: 100));
        for (var index = 0; index < content.length; index++) {
          expect(
            (tester.getCenter(content[index]) - idle[index]).distance,
            lessThan(0.1),
          );
        }
      }
      expect(taps, isEmpty);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, [4]);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'drag keeps high-contrast actions usable with reduced motion $reduced',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final taps = <int>[];
        await tester.pumpWidget(
          _harness(
            taps: taps,
            highContrast: true,
            textScale: 2,
            disableAnimations: reduced,
          ),
        );
        await tester.pumpAndSettle();
        final idle = _selectionPaintBounds(tester).size;
        final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
        await gesture.moveTo(tester.getCenter(_tab(2)));
        await tester.pumpAndSettle();

        expect(
          tester.getCenter(_selectionLens()).dx,
          closeTo(tester.getCenter(_tab(2)).dx, 1),
        );
        if (reduced) {
          final held = _selectionPaintBounds(tester).size;
          expect(held.width, closeTo(idle.width, 0.1));
          expect(held.height, closeTo(idle.height, 0.1));
        }
        final nodes = tester.semantics
            .simulatedAccessibilityTraversal()
            .toList();
        for (var index = 0; index < _destinations.length; index++) {
          expect(
            nodes.where((node) => node.label == _destinations[index].label),
            hasLength(1),
          );
          final bounds = tester.getSize(_tab(index));
          expect(bounds.width, greaterThanOrEqualTo(48));
          expect(bounds.height, greaterThanOrEqualTo(48));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(taps, [2]);
        expect(tester.takeException(), isNull);
      },
      semanticsEnabled: true,
    );
  }

  testWidgets('drag returning to the active tab never triggers reselect', (
    tester,
  ) async {
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, initialIndex: 2, onReselect: () => reselects++),
    );
    final gesture = await tester.startGesture(tester.getCenter(_tab(2)));
    await gesture.moveTo(tester.getCenter(_tab(4)));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(_tab(2)));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, isEmpty);
    expect(reselects, 0);
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(2)).dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelled drag restores selection without activating a tab', (
    tester,
  ) async {
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, onReselect: () => reselects++),
    );
    final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
    await gesture.moveTo(tester.getCenter(_tab(3)));
    await tester.pump();
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(3)).dx, 1),
    );
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(taps, isEmpty);
    expect(reselects, 0);
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(0)).dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  for (final direction in TextDirection.values) {
    testWidgets('drag clamps to destination bounds in ${direction.name}', (
      tester,
    ) async {
      final taps = <int>[];
      await tester.pumpWidget(_harness(taps: taps, direction: direction));
      final first = tester.getCenter(_tab(0));
      final last = tester.getCenter(_tab(4));
      final pastLast = last + Offset(last.dx > first.dx ? 300 : -300, 0);
      final gesture = await tester.startGesture(first);
      await gesture.moveTo(pastLast);
      await tester.pump();

      expect(taps, isEmpty);
      expect(tester.getCenter(_selectionLens()).dx, closeTo(last.dx, 1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, [4]);

      final pastFirst = first + Offset(first.dx > last.dx ? 300 : -300, 0);
      final reverseGesture = await tester.startGesture(last);
      await reverseGesture.moveTo(pastFirst);
      await tester.pump();
      expect(tester.getCenter(_selectionLens()).dx, closeTo(first.dx, 1));
      await reverseGesture.up();
      await tester.pumpAndSettle();
      expect(taps, [4, 0]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('selection haptics occur on changes without release duplicates', (
    tester,
  ) async {
    final vibrations = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        vibrations.add(call.arguments);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, onReselect: () => reselects++),
    );
    await tester.tap(_tab(1));
    await tester.pumpAndSettle();
    expect(vibrations, ['HapticFeedbackType.selectionClick']);
    await tester.tap(_tab(1));
    await tester.pumpAndSettle();
    expect(reselects, 1);
    expect(vibrations, hasLength(1));

    final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    expect(vibrations, hasLength(1));
    await gesture.moveTo(tester.getCenter(_tab(2)));
    await tester.pump();
    expect(vibrations, hasLength(2));
    await gesture.moveBy(const Offset(5, 0));
    await tester.pump();
    expect(vibrations, hasLength(2));
    await gesture.moveTo(tester.getCenter(_tab(3)));
    await tester.pump();
    expect(vibrations, hasLength(3));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, [1, 3]);
    expect(reselects, 1);
    expect(vibrations, everyElement('HapticFeedbackType.selectionClick'));
    expect(vibrations, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion drag tracks directly and settles immediately', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps, disableAnimations: true));
    final position = Offset.lerp(
      tester.getCenter(_tab(2)),
      tester.getCenter(_tab(3)),
      0.25,
    )!;
    final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
    await gesture.moveTo(position);
    await tester.pump();
    expect(taps, isEmpty);
    expect(tester.getCenter(_selectionLens()).dx, closeTo(position.dx, 1));
    await gesture.up();
    await tester.pump();

    expect(taps, [2]);
    expect(
      tester.getCenter(_selectionLens()).dx,
      closeTo(tester.getCenter(_tab(2)).dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reselect works once through touch, semantics, and keyboard', (
    tester,
  ) async {
    final taps = <int>[];
    var reselects = 0;
    await tester.pumpWidget(
      _harness(taps: taps, onReselect: () => reselects++),
    );
    await tester.tap(_tab(0));
    await tester.pumpAndSettle();
    expect(reselects, 1);

    final home = tester.getSemantics(_tab(0));
    home.owner!.performAction(home.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(reselects, 2);

    final focus = Focus.of(tester.element(find.text('Home')));
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(reselects, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(reselects, 4);
    expect(taps, isEmpty);
    expect(tester.takeException(), isNull);
  }, semanticsEnabled: true);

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

  testWidgets(
    'tabs preserve focusable, enabled, and mutually exclusive semantics',
    (tester) async {
      await tester.pumpWidget(_harness(taps: <int>[]));
      final data = tester.getSemantics(_tab(3)).getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
      expect(data.flagsCollection.isEnabled, Tristate.isTrue);
      expect(data.flagsCollection.isFocused, Tristate.isFalse);
      expect(data.hasAction(SemanticsAction.focus), isTrue);

      final focus = Focus.of(tester.element(find.text('Tickets')));
      focus.requestFocus();
      await tester.pump();
      final focusedData = tester.getSemantics(_tab(3)).getSemanticsData();
      expect(focusedData.flagsCollection.isFocused, Tristate.isTrue);
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets('RTL spring velocity flips bubble motion sign', (tester) async {
    Future<double> motionFor(TextDirection direction) async {
      await tester.pumpWidget(_harness(taps: <int>[], direction: direction));
      await tester.tap(_tab(4));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      return tester
          .widget<LiquidGlassBubbleBackdrop>(
            find.byType(LiquidGlassBubbleBackdrop),
          )
          .motion;
    }

    final ltrMotion = await motionFor(TextDirection.ltr);
    await tester.pumpWidget(const SizedBox.shrink());
    final rtlMotion = await motionFor(TextDirection.rtl);
    expect(ltrMotion, greaterThan(0));
    expect(rtlMotion, lessThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling a hold before drag releases drag glass and lock', (
    tester,
  ) async {
    final taps = <int>[];
    await tester.pumpWidget(_harness(taps: taps, initialIndex: 0));
    await tester.pumpAndSettle();
    final idle = _selectionPaintBounds(tester).size;

    final hold = await tester.startGesture(tester.getCenter(_tab(0)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      _selectionPaintBounds(tester).size.width,
      greaterThan(idle.width * 1.15),
    );

    await hold.cancel();
    await tester.pumpAndSettle();
    expect(_selectionPaintBounds(tester).size.width, closeTo(idle.width, 0.1));
    expect(taps, isEmpty);

    // Next gesture on inactive tab still cannot drag.
    final inactive = await tester.startGesture(tester.getCenter(_tab(2)));
    await inactive.moveTo(tester.getCenter(_tab(4)));
    await tester.pumpAndSettle();
    expect(_selectionPaintBounds(tester).size.width, closeTo(idle.width, 0.1));
    await inactive.up();
    await tester.pumpAndSettle();
    expect(taps, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'secondary pointer up does not release an active multi-touch drag',
    (tester) async {
      final taps = <int>[];
      await tester.pumpWidget(_harness(taps: taps, initialIndex: 0));
      await tester.pumpAndSettle();
      final idle = _selectionPaintBounds(tester).size;

      final primary = await tester.startGesture(tester.getCenter(_tab(0)));
      await primary.moveTo(tester.getCenter(_tab(2)));
      await tester.pumpAndSettle();
      expect(
        _selectionPaintBounds(tester).size.width,
        greaterThan(idle.width * 1.15),
      );

      final secondary = await tester.startGesture(tester.getCenter(_tab(4)));
      await tester.pump(const Duration(milliseconds: 40));
      await secondary.up();
      await tester.pumpAndSettle();

      expect(
        _selectionPaintBounds(tester).size.width,
        greaterThan(idle.width * 1.15),
      );
      expect(taps, isEmpty);

      await primary.moveTo(tester.getCenter(_tab(4)));
      await tester.pump();
      await primary.up();
      await tester.pumpAndSettle();

      expect(taps, [4]);
      expect(
        _selectionPaintBounds(tester).size.width,
        closeTo(idle.width, 0.1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pill fill omits zero-sigma BackdropFilter at full drag', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(taps: <int>[], initialIndex: 0));
    await tester.pumpAndSettle();
    final pillFill = find.byKey(const ValueKey('liquid-glass-pill-fill'));
    final pillBlur = find.descendant(
      of: pillFill,
      matching: find.byType(BackdropFilter),
    );
    expect(pillBlur, findsOneWidget);

    final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
    await gesture.moveTo(tester.getCenter(_tab(2)));
    await tester.pumpAndSettle();
    expect(pillBlur, findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(pillBlur, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow layout at 2.5x text scale avoids overflow and truncation',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_harness(taps: <int>[], textScale: 2.5));
      await tester.pumpAndSettle();

      for (var index = 0; index < _destinations.length; index++) {
        final text = find.descendant(
          of: _tab(index),
          matching: find.byType(Text),
        );
        expect(text, findsOneWidget);
        expect(tester.widget<Text>(text).overflow, isNull);
        expect(
          tester.getRect(_tab(index)).contains(tester.getCenter(text)),
          isTrue,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ThemeData.dark() themes navigation bar without global flag', (
    tester,
  ) async {
    final previousFlag = isBlackAndWhiteTheme.value;
    addTearDown(() => isBlackAndWhiteTheme.value = previousFlag);
    isBlackAndWhiteTheme.value = false;

    for (final theme in [ThemeData.dark(), buildAppTheme(Brightness.dark)]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            extendBody: true,
            body: const SizedBox.expand(),
            bottomNavigationBar: LiquidGlassNavigationBar(
              currentIndex: 0,
              onTap: (_) {},
              destinations: _destinations,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final unselectedLabel = tester.widget<Text>(find.text('Tickets'));
      expect(unselectedLabel.style?.color, const Color(0xFFE5E5EA));
      final selectedLabel = tester.widget<Text>(find.text('Home'));
      expect(selectedLabel.style?.color, AppPalette.dark.mint500);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'validates destination bounds and clears active drag when destinations change',
    (tester) async {
      expect(
        () => LiquidGlassNavigationBar(
          currentIndex: 0,
          onTap: (_) {},
          destinations: [_destinations.first],
        ),
        throwsAssertionError,
      );
      expect(
        () => LiquidGlassNavigationBar(
          currentIndex: -1,
          onTap: (_) {},
          destinations: _destinations,
        ),
        throwsAssertionError,
      );
      expect(
        () => LiquidGlassNavigationBar(
          currentIndex: _destinations.length,
          onTap: (_) {},
          destinations: _destinations,
        ),
        throwsAssertionError,
      );

      var selected = 1;
      var items = _destinations;
      late StateSetter updateBar;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateBar = setState;
              return Scaffold(
                body: const SizedBox.expand(),
                bottomNavigationBar: LiquidGlassNavigationBar(
                  currentIndex: selected,
                  onTap: (index) => setState(() => selected = index),
                  destinations: items,
                ),
              );
            },
          ),
        ),
      );

      final gesture = await tester.startGesture(tester.getCenter(_tab(1)));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();

      updateBar(() {
        items = _destinations.take(2).toList();
        selected = 0;
      });
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Tickets'), findsNothing);
      await tester.tap(_tab(1));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'intra-lane pointer drag moves the lens without rebuilding destination tabs or outer bar',
    (tester) async {
      await tester.pumpWidget(_harness(taps: <int>[], initialIndex: 0));
      await tester.pumpAndSettle();

      var navBarRebuilds = 0;
      var tabRebuilds = 0;
      final previousRebuildCallback = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
        previousRebuildCallback?.call(element, builtOnce);
        if (element.widget is LiquidGlassNavigationBar) {
          navBarRebuilds++;
        } else if (element.widget.key is ValueKey<String> &&
            (element.widget.key! as ValueKey<String>).value.startsWith(
              'liquid-glass-tab-',
            )) {
          tabRebuilds++;
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previousRebuildCallback);

      final initialCenter = tester.getCenter(_selectionLens()).dx;
      final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
      await gesture.moveBy(const Offset(24, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(8, 0));
      await tester.pump();

      expect(tester.getCenter(_selectionLens()).dx, greaterThan(initialCenter));
      expect(navBarRebuilds, 0);
      expect(tabRebuilds, 0);

      // Crossing into another tab updates only the tab row, never the outer bar.
      await gesture.moveTo(tester.getCenter(_tab(2)));
      await tester.pump();
      expect(navBarRebuilds, 0);
      expect(tabRebuilds, _destinations.length);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
