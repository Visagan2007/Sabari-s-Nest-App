import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/navigation/adaptive_navigation_scaffold.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_capture.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_surface.dart';

const _frameKey = ValueKey('fallback-frame');
const _frameWidth = 400;
const _destinations = [
  LiquidGlassDestination(
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    label: 'Home',
  ),
  LiquidGlassDestination(
    icon: Icons.hotel_outlined,
    selectedIcon: Icons.hotel,
    label: 'Rooms',
  ),
  LiquidGlassDestination(
    icon: Icons.confirmation_number_outlined,
    selectedIcon: Icons.confirmation_number,
    label: 'Tickets',
  ),
];

Finder _tab(int index) => find.byKey(ValueKey('liquid-glass-tab-$index'));
Finder get _lens => find.byKey(const ValueKey('liquid-glass-selection'));

Future<Uint8List> _pixels(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_frameKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Uint8List.fromList(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }))!;
}

double _pixelChange(Uint8List first, Uint8List second, Offset point) {
  var difference = 0;
  for (var y = point.dy.round() - 1; y <= point.dy.round() + 1; y++) {
    for (var x = point.dx.round() - 1; x <= point.dx.round() + 1; x++) {
      final offset = (y * _frameWidth + x) * 4;
      for (var channel = 0; channel < 3; channel++) {
        difference += (first[offset + channel] - second[offset + channel])
            .abs();
      }
    }
  }
  return difference / 27;
}

Widget _dragHarness({
  required List<int> taps,
  required LiquidGlassCapture captureBackdrop,
}) {
  var selected = 0;
  return MaterialApp(
    home: StatefulBuilder(
      builder: (context, setState) => Scaffold(
        extendBody: true,
        body: const ColoredBox(
          color: Color(0xFF526775),
          child: SizedBox.expand(),
        ),
        bottomNavigationBar: LiquidGlassNavigationBar(
          currentIndex: selected,
          destinations: _destinations,
          captureBackdrop: captureBackdrop,
          onTap: (index) {
            taps.add(index);
            setState(() => selected = index);
          },
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    final previousTheme = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = false;
    addTearDown(() => isBlackAndWhiteTheme.value = previousTheme);
  });

  testWidgets('fallback bar and held lens keep sampling the live page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pageColor = ValueNotifier(const Color(0xFF203040));
    addTearDown(pageColor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: _frameKey,
          child: AdaptiveNavigationScaffold(
            currentIndex: 0,
            onDestinationSelected: (_) {},
            destinations: _destinations,
            body: ValueListenableBuilder<Color>(
              valueListenable: pageColor,
              builder: (context, color, _) => ColoredBox(color: color),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
    await tester.pumpAndSettle();
    final bar = tester.getRect(find.byType(LiquidGlassSurface));
    final lens = tester.getRect(_lens);
    final barSample = Offset(bar.left + bar.width * 0.34, bar.center.dy + 10);
    final lensSample = lens.center + Offset(lens.width * 0.32, 0);
    final before = await _pixels(tester);

    pageColor.value = const Color(0xFF80C0E0);
    await tester.pumpAndSettle();
    final after = await _pixels(tester);

    expect(
      _pixelChange(before, after, barSample),
      greaterThan(20),
      reason: 'The bar must show a page change while the pointer is held.',
    );
    expect(
      _pixelChange(before, after, lensSample),
      greaterThan(20),
      reason: 'The enlarged lens must not retain an older page capture.',
    );
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: ui.ImageFilter.isShaderFilterSupported);

  testWidgets(
    'fallback drag enlarges and settles without captures or moving neighbors',
    (tester) async {
      var captures = 0;
      final taps = <int>[];
      await tester.pumpWidget(
        _dragHarness(
          taps: taps,
          captureBackdrop: (_) async {
            captures++;
            return null;
          },
        ),
      );
      await tester.pumpAndSettle();
      final idle = tester.getSize(_lens);
      final neighborIcon = find.descendant(
        of: _tab(2),
        matching: find.byType(Icon),
      );
      final neighborLabel = find.descendant(
        of: _tab(2),
        matching: find.byType(Text),
      );
      final iconPosition = tester.getCenter(neighborIcon);
      final labelPosition = tester.getCenter(neighborLabel);
      final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
      await gesture.moveTo(tester.getCenter(_tab(1)));
      await tester.pumpAndSettle();

      expect(tester.getSize(_lens).width, greaterThan(idle.width * 1.15));
      expect(tester.getSize(_lens).height, greaterThan(idle.height * 1.15));
      expect(taps, isEmpty);
      expect(captures, 0);
      expect(tester.getCenter(neighborIcon), iconPosition);
      expect(tester.getCenter(neighborLabel), labelPosition);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, [1]);
      expect(tester.getSize(_lens).width, closeTo(idle.width, 0.1));
      expect(tester.getSize(_lens).height, closeTo(idle.height, 0.1));
      expect(tester.getCenter(neighborIcon), iconPosition);
      expect(tester.getCenter(neighborLabel), labelPosition);
      expect(captures, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
    skip: ui.ImageFilter.isShaderFilterSupported,
  );

  testWidgets(
    'disposing during a fallback hold leaves no capture or animation work',
    (tester) async {
      var captures = 0;
      final taps = <int>[];
      await tester.pumpWidget(
        _dragHarness(
          taps: taps,
          captureBackdrop: (_) async {
            captures++;
            return null;
          },
        ),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(_tab(0)));
      await gesture.moveTo(tester.getCenter(_tab(1)));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpWidget(const SizedBox.shrink());
      await gesture.cancel();
      await tester.pumpAndSettle();

      expect(captures, 0);
      expect(taps, isEmpty);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
    skip: ui.ImageFilter.isShaderFilterSupported,
  );
}
