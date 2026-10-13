import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/frosted_glass_card.dart';
import 'package:hostel_admin/shared/liquid_glass_backdrop.dart';
import 'package:hostel_admin/shared/liquid_glass_navigation_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('glass samples a changed live backdrop in the current frame', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousTheme = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = true;
    var background = Colors.blue;
    late StateSetter updateBackground;
    const boundaryKey = ValueKey('live-glass-preview');
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateBackground = setState;
              return RepaintBoundary(
                key: boundaryKey,
                child: Scaffold(
                  extendBody: true,
                  backgroundColor: background,
                  bottomNavigationBar: LiquidGlassNavigationBar(
                    currentIndex: 0,
                    onTap: (_) {},
                    destinations: const [
                      LiquidGlassDestination(
                        icon: Icons.home,
                        selectedIcon: Icons.home,
                        label: 'Home',
                      ),
                      LiquidGlassDestination(
                        icon: Icons.bed,
                        selectedIcon: Icons.bed,
                        label: 'Room',
                      ),
                      LiquidGlassDestination(
                        icon: Icons.payments,
                        selectedIcon: Icons.payments,
                        label: 'Pay',
                      ),
                      LiquidGlassDestination(
                        icon: Icons.receipt,
                        selectedIcon: Icons.receipt,
                        label: 'Tickets',
                      ),
                      LiquidGlassDestination(
                        icon: Icons.badge,
                        selectedIcon: Icons.badge,
                        label: 'Pass',
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LiquidGlassBackdrop), findsOneWidget);
      final navRect = tester.getRect(find.byType(LiquidGlassNavigationBar));
      final samplePoint = Offset(navRect.center.dx, navRect.top + 15);
      Future<List<int>> sample() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundaryKey),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final pixels = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!.buffer.asUint8List();
            final offset =
                (samplePoint.dy.floor() * image.width +
                    samplePoint.dx.floor()) *
                4;
            return pixels.sublist(offset, offset + 4);
          } finally {
            image.dispose();
          }
        }))!;
      }

      final blueFrame = await sample();
      expect(blueFrame[2] - blueFrame[0], greaterThan(20));
      updateBackground(() => background = Colors.red);
      await tester.pump();
      final redFrame = await sample();
      expect(redFrame[0] - redFrame[2], greaterThan(20));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      isBlackAndWhiteTheme.value = previousTheme;
    }
  }, skip: !ui.ImageFilter.isShaderFilterSupported);

  testWidgets(
    'compiled refraction shader loads with its complete uniform contract',
    (tester) async {
      await tester.runAsync(() async {
        final program = await ui.FragmentProgram.fromAsset(
          'shaders/liquid_glass.frag',
        );
        final shader = program.fragmentShader();
        try {
          // Engine size (0,1), bounds (2..5), DPR (6), lens (7..10), touch (11..13).
          for (var index = 2; index < 14; index++) {
            shader.setFloat(index, 1);
          }
          expect(() => shader.setFloat(14, 1), throwsRangeError);
          if (ui.ImageFilter.isShaderFilterSupported) {
            expect(() => ui.ImageFilter.shader(shader), returnsNormally);
          }
        } finally {
          shader.dispose();
        }
      });
    },
  );

  testWidgets('dark app backgrounds and cards retain their original colors', (
    tester,
  ) async {
    final previousTheme = isBlackAndWhiteTheme.value;
    isBlackAndWhiteTheme.value = true;
    try {
      expect(ThemeColors.surface, const Color(0xFF131514));
      expect(ThemeColors.surface0, const Color(0xFF131514));
      expect(ThemeColors.surfaceContainer, const Color(0xFF19221E));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: FrostedGlassCard(child: Text('Resident card'))),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final decorated = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .map((container) => container.decoration)
          .whereType<BoxDecoration>()
          .singleWhere((decoration) => decoration.color != null);
      expect(decorated.color, const Color(0xFF19221E));
      expect(decorated.gradient, isNull);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FrostedGlassCard(useBlur: false, child: Text('List card')),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      isBlackAndWhiteTheme.value = previousTheme;
    }
  });
}
