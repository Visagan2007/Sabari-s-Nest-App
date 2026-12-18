import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:material_ui/material_ui.dart';

const _configuredOutputDir = String.fromEnvironment('OUTPUT_DIR');
const _boundaryKey = ValueKey('navbar-preview');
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

class _Pattern extends CustomPainter {
  const _Pattern(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xFF131514) : const Color(0xFFF3F1EB),
    );
    for (var index = 0; index < 10; index++) {
      canvas.drawLine(
        Offset(index * 52 - 100, size.height - 18),
        Offset(index * 52 + 50, size.height - 110),
        Paint()
          ..color = dark ? const Color(0xFF295A46) : const Color(0xFFC1B591)
          ..strokeWidth = 18,
      );
    }
    canvas.drawCircle(
      Offset(size.width * .57, size.height - 42),
      29,
      Paint()..color = dark ? const Color(0xFF915E36) : const Color(0xFFA8C9A4),
    );
  }

  @override
  bool shouldRepaint(_Pattern oldDelegate) => oldDelegate.dark != dark;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture navbar optical states', (tester) async {
    tester.view.physicalSize = const Size(390, 240);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldTheme = isBlackAndWhiteTheme.value;
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() {
      isBlackAndWhiteTheme.value = oldTheme;
      debugDisableShadows = oldShadows;
    });
    await tester.runAsync(() async {
      final loader = FontLoader('NavbarPreview')
        ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    final configured = _configuredOutputDir.trim();
    final useTempDir = configured.isEmpty;
    final outDir = useTempDir
        ? Directory.systemTemp.createTempSync('sabari_preview_')
        : Directory(configured);
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }
    if (useTempDir) {
      addTearDown(() {
        if (outDir.existsSync()) {
          outDir.deleteSync(recursive: true);
        }
      });
    }
    Future<void> capture(String name) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_boundaryKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          expect(data, isNotNull);
          await File('${outDir.path}/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    for (final variant in [
      'light',
      'dark',
      'high_contrast',
      'reduced_motion',
    ]) {
      final dark = variant == 'dark';
      final contrast = variant == 'high_contrast';
      final reduced = variant == 'reduced_motion';
      isBlackAndWhiteTheme.value = dark;
      var selected = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            fontFamily: 'NavbarPreview',
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(highContrast: contrast, disableAnimations: reduced),
            child: TooltipVisibility(visible: false, child: child!),
          ),
          home: StatefulBuilder(
            builder: (context, setState) => RepaintBoundary(
              key: _boundaryKey,
              child: Scaffold(
                extendBody: true,
                body: CustomPaint(
                  painter: _Pattern(dark),
                  child: SizedBox.expand(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 100),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sabari’s Nest',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              color: dark
                                  ? Colors.white
                                  : const Color(0xFF17372A),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            'Navigation interaction preview',
                            style: TextStyle(
                              fontSize: 14,
                              color: dark
                                  ? const Color(0xFFAFBEB5)
                                  : const Color(0xFF637268),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                bottomNavigationBar: LiquidGlassNavigationBar(
                  currentIndex: selected,
                  destinations: _destinations,
                  onTap: (index) => setState(() => selected = index),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      await capture('${variant}_idle');
      final tab1 = find.byKey(const ValueKey('liquid-glass-tab-1'));
      final tab2 = find.byKey(const ValueKey('liquid-glass-tab-2'));
      final tab3 = find.byKey(const ValueKey('liquid-glass-tab-3'));
      final gesture = await tester.startGesture(tester.getCenter(tab1));
      await tester.pump();
      if (variant == 'light' || variant == 'dark') {
        await capture('${variant}_wave_000');
        await tester.pump(const Duration(milliseconds: 100));
        await capture('${variant}_wave_100');
        await tester.pump(const Duration(milliseconds: 100));
        await capture('${variant}_wave_200');
      } else {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await capture('${variant}_holding_active');
      if (variant == 'light' || variant == 'dark') {
        await tester.pump(const Duration(milliseconds: 100));
        await capture('${variant}_wave_300');
        await tester.pump(const Duration(milliseconds: 150));
        await capture('${variant}_wave_450');
        await tester.pump(const Duration(milliseconds: 250));
        await capture('${variant}_wave_700');
        await tester.pump(const Duration(milliseconds: 200));
        await capture('${variant}_wave_900');
      }
      await gesture.moveTo(
        Offset.lerp(tester.getCenter(tab2), tester.getCenter(tab3), .3)!,
      );
      await tester.pumpAndSettle();
      await capture('${variant}_held');
      await gesture.up();
      await tester.pumpAndSettle();
      await capture('${variant}_released');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    }
  });
}
