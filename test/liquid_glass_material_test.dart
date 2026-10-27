import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/frosted_glass_card.dart';
import 'package:hostel_admin/shared/liquid_glass_backdrop.dart';
import 'package:hostel_admin/shared/liquid_glass_navigation_bar.dart';

const _frameSize = Size(320, 160);
const _glassBounds = Rect.fromLTWH(16, 40, 288, 80);
const _lensBounds = Rect.fromLTWH(118, 9, 52, 62);
const _neutralOptics = LiquidGlassSettings(
  edgeIntensity: 0,
  rimIntensity: 0,
  baseIntensity: 0,
  cornerBoost: 0,
  rippleEffect: 0,
);

class _ShaderFrame {
  const _ShaderFrame(this.pixels, this.width, this.pixelRatio);

  final Uint8List pixels;
  final int width;
  final double pixelRatio;

  List<int> at(Offset point) {
    final x = ((point.dx + 0.5) * pixelRatio).floor();
    final y = ((point.dy + 0.5) * pixelRatio).floor();
    final offset = (y * width + x) * 4;
    return pixels.sublist(offset, offset + 4);
  }
}

// Painting the compiled shader with a real sampler also exercises refraction on
// the test engine, where live ImageFilter.shader backdrops may be unavailable.
Future<_ShaderFrame> _renderRefraction(
  ui.FragmentProgram program, {
  double pixelRatio = 1,
  bool selectedLens = true,
  LiquidGlassSettings settings = const LiquidGlassSettings(),
}) async {
  final width = (_frameSize.width * pixelRatio).round();
  final height = (_frameSize.height * pixelRatio).round();
  final input = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final offset = (y * width + x) * 4;
      input[offset] = (255 * (x + 0.5) / width).round();
      input[offset + 1] = (255 * (y + 0.5) / height).round();
      input[offset + 2] = 90;
      input[offset + 3] = 255;
    }
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(input);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final backdrop = (await codec.getNextFrame()).image;
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  final shader = program.fragmentShader();
  ui.Picture? picture;
  ui.Image? image;
  try {
    final lens = selectedLens
        ? _lensBounds
        : _lensBounds.shift(const Offset(1000, 1000));
    final uniforms = <double>[
      width.toDouble(),
      height.toDouble(),
      _glassBounds.left * pixelRatio,
      _glassBounds.top * pixelRatio,
      _glassBounds.width * pixelRatio,
      _glassBounds.height * pixelRatio,
      pixelRatio,
      lens.left * pixelRatio,
      lens.top * pixelRatio,
      lens.width * pixelRatio,
      lens.height * pixelRatio,
      0,
      0,
      0,
      settings.edgeIntensity,
      settings.rimIntensity,
      settings.baseIntensity,
      settings.cornerBoost,
      settings.edgeDistance,
      settings.rimDistance,
      settings.baseDistance,
      settings.rippleEffect,
    ];
    for (var index = 0; index < uniforms.length; index++) {
      shader.setFloat(index, uniforms[index]);
    }
    shader.setImageSampler(0, backdrop);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..shader = shader,
    );
    picture = recorder.endRecording();
    image = await picture.toImage(width, height);
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    return _ShaderFrame(
      Uint8List.fromList(data.buffer.asUint8List()),
      width,
      pixelRatio,
    );
  } finally {
    image?.dispose();
    picture?.dispose();
    shader.dispose();
    backdrop.dispose();
  }
}

int _colorDifference(List<int> first, List<int> second) =>
    (first[0] - second[0]).abs() + (first[1] - second[1]).abs();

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
          // Engine size (0,1), bounds (2..5), DPR (6), lens (7..10), touch
          // (11..13), source refraction (14..17), and falloffs (18..21).
          for (var index = 0; index < 22; index++) {
            shader.setFloat(index, 1);
          }
          expect(() => shader.setFloat(22, 1), throwsRangeError);
          if (ui.ImageFilter.isShaderFilterSupported) {
            expect(() => ui.ImageFilter.shader(shader), returnsNormally);
          }
        } finally {
          shader.dispose();
        }
      });
    },
  );

  testWidgets('shader bends the outer rim and the nested selection lens', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      final neutral = await _renderRefraction(
        program,
        settings: _neutralOptics,
      );
      final container = await _renderRefraction(program, selectedLens: false);
      final selected = await _renderRefraction(program);

      // The gradient encodes source coordinates, making a color change evidence
      // that the shader sampled a different part of the actual backdrop.
      const outerRim = Offset(160, 42);
      expect(
        _colorDifference(container.at(outerRim), neutral.at(outerRim)),
        greaterThan(2),
        reason: 'The outer glass rim must refract the backdrop.',
      );
      const lensRim = Offset(160, 51);
      expect(
        _colorDifference(selected.at(lensRim), container.at(lensRim)),
        greaterThan(1),
        reason: 'The selected pill must add its own nested refraction.',
      );
      const awayFromLens = Offset(80, 80);
      expect(
        _colorDifference(selected.at(awayFromLens), container.at(awayFromLens)),
        lessThanOrEqualTo(1),
      );
      for (final point in [const Offset(160, 30), const Offset(18, 42)]) {
        expect(
          selected.at(point),
          neutral.at(point),
          reason: 'Pixels outside the capsule must pass through unchanged.',
        );
      }
      expect(neutral.at(const Offset(160, 80)), [128, 128, 90, 255]);
    });
  });

  testWidgets('shader refraction is stable at different device pixel ratios', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      final logical = await _renderRefraction(program);
      final dense = await _renderRefraction(program, pixelRatio: 2);
      for (final point in [
        const Offset(160, 42),
        const Offset(160, 51),
        const Offset(80, 80),
        const Offset(160, 80),
        const Offset(298, 80),
      ]) {
        final expected = logical.at(point);
        final actual = dense.at(point);
        for (var channel = 0; channel < 4; channel++) {
          expect(
            actual[channel],
            closeTo(expected[channel], 2),
            reason: 'Logical optical geometry must stay fixed at $point.',
          );
        }
      }
    });
  });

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
