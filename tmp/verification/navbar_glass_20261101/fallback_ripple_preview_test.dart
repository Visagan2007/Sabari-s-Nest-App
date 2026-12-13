import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/navigation/adaptive_navigation_scaffold.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_capture.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';

const _key = ValueKey('actual-fallback-preview');
const _destinations = [
  LiquidGlassDestination(
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    label: 'Home',
  ),
  LiquidGlassDestination(
    icon: Icons.hotel_outlined,
    selectedIcon: Icons.hotel,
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

class _Grid extends CustomPainter {
  const _Grid();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE8ECDC),
    );
    for (var x = 0.0; x < size.width; x += 24) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, 12, size.height),
        Paint()..color = const Color(0xFF3B6651),
      );
    }
    for (var index = 0; index < 5; index++) {
      canvas.drawCircle(
        Offset(52 + index * 74, size.height - 42),
        16,
        Paint()..color = const Color(0xFFCC8A56),
      );
    }
  }

  @override
  bool shouldRepaint(_Grid oldDelegate) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture a real fallback navbar touch over body objects', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 220);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previous = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = false;
    addTearDown(() => isBlackAndWhiteTheme.value = previous);
    await tester.runAsync(() async {
      final font = FontLoader('FallbackPreview');
      font.addFont(
        File(r'C:\Windows\Fonts\segoeui.ttf')
            .readAsBytes()
            .then((data) => ByteData.sublistView(data)),
      );
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'FallbackPreview'),
        builder: (_, child) => TooltipVisibility(visible: false, child: child!),
        home: RepaintBoundary(
          key: _key,
          child: AdaptiveNavigationScaffold(
            currentIndex: 0,
            onDestinationSelected: (_) {},
            destinations: _destinations,
            body: const CustomPaint(painter: _Grid(), child: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => ui.FragmentProgram.fromAsset('shaders/liquid_glass_ripple.frag'),
    );
    await tester.pumpAndSettle();
    Future<void> save(String name) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_key),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('tmp/verification/navbar_glass_20261101/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    await save('actual_fallback_idle');
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('liquid-glass-tab-0'))),
    );
    await tester.pump();
    var ready = false;
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(LiquidGlassRippleBackdrop).evaluate().isNotEmpty) {
        ready = true;
        break;
      }
    }
    expect(ready, isTrue);
    for (var frame = 0; frame <= 45; frame++) {
      await save('actual_fallback_wave_${frame.toString().padLeft(3, '0')}');
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    await save('actual_fallback_settled');
    expect(tester.takeException(), isNull);
  }, skip: ui.ImageFilter.isShaderFilterSupported);
}
