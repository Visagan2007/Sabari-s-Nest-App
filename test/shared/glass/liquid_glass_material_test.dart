import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/glass/frosted_glass_card.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_backdrop.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_surface.dart';
import 'package:material_ui/material_ui.dart';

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
const _waveOptics = LiquidGlassSettings(
  edgeIntensity: 0,
  rimIntensity: 0,
  baseIntensity: 0,
  cornerBoost: 0,
  rippleEffect: 0.1,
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
  double drag = 0,
  bool selectedLens = true,
  List<LiquidGlassRipple> ripples = const [],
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
      drag,
      for (var index = 0; index < 3; index++) ...[
        index < ripples.length ? ripples[index].origin.dx * pixelRatio : 0.0,
        index < ripples.length ? ripples[index].origin.dy * pixelRatio : 0.0,
        index < ripples.length ? ripples[index].progress : 0.0,
        index < ripples.length ? ripples[index].strength : 0.0,
      ],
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
          // (11..13), source refraction (14..17), falloffs (18..21), drag (22),
          // and three finite wave slots (23..34).
          for (var index = 0; index < 35; index++) {
            shader.setFloat(index, 1);
          }
          expect(() => shader.setFloat(35, 1), throwsRangeError);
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

  testWidgets('drag deepens the selected lens without altering other glass', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      final idle = await _renderRefraction(program);
      final dragging = await _renderRefraction(program, drag: 1);
      var lensDifference = 0;
      for (final point in [
        const Offset(160, 51),
        const Offset(136, 80),
        const Offset(184, 80),
        const Offset(160, 109),
      ]) {
        lensDifference += _colorDifference(idle.at(point), dragging.at(point));
      }
      expect(lensDifference, greaterThan(2));
      for (final point in [
        const Offset(80, 80),
        const Offset(160, 30),
        const Offset(18, 42),
      ]) {
        expect(dragging.at(point), idle.at(point));
      }
      final neutral = await _renderRefraction(
        program,
        settings: _neutralOptics,
      );
      final magnified = await _renderRefraction(
        program,
        settings: _neutralOptics,
        drag: 1,
      );
      expect(
        _colorDifference(
          neutral.at(const Offset(160, 64)),
          magnified.at(const Offset(160, 64)),
        ),
        greaterThan(0),
      );
      expect(
        magnified.at(const Offset(160, 80)),
        neutral.at(const Offset(160, 80)),
      );
    });
  });

  testWidgets('water wavefront moves backdrop samples then decays to idle', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      final idle = await _renderRefraction(program, settings: _waveOptics);
      final traveling = await _renderRefraction(
        program,
        settings: _waveOptics,
        ripples: const [
          LiquidGlassRipple(origin: Offset(40, 40), progress: 0.35),
        ],
      );
      final later = await _renderRefraction(
        program,
        settings: _waveOptics,
        ripples: const [
          LiquidGlassRipple(origin: Offset(40, 40), progress: 0.65),
        ],
      );
      const firstFront = Offset(160, 80);
      const laterFront = Offset(242, 80);
      expect(
        _colorDifference(traveling.at(firstFront), idle.at(firstFront)),
        greaterThan(0),
      );
      expect(later.at(firstFront), idle.at(firstFront));
      expect(traveling.at(laterFront), idle.at(laterFront));
      expect(
        _colorDifference(later.at(laterFront), idle.at(laterFront)),
        greaterThan(0),
      );
      for (final point in [const Offset(280, 80), const Offset(160, 30)]) {
        expect(traveling.at(point), idle.at(point));
      }
      for (final progress in [0.0, 1.0]) {
        final endpoint = await _renderRefraction(
          program,
          settings: _waveOptics,
          ripples: [
            LiquidGlassRipple(origin: const Offset(40, 40), progress: progress),
          ],
        );
        expect(endpoint.pixels, idle.pixels);
      }
    });
  });

  testWidgets('water displacement keeps its logical scale on dense screens', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      const waves = [LiquidGlassRipple(origin: Offset(40, 40), progress: 0.35)];
      final logical = await _renderRefraction(
        program,
        settings: _waveOptics,
        ripples: waves,
      );
      final dense = await _renderRefraction(
        program,
        settings: _waveOptics,
        ripples: waves,
        pixelRatio: 2,
      );
      for (final point in [
        const Offset(145, 80),
        const Offset(160, 80),
        const Offset(155, 65),
        const Offset(280, 80),
      ]) {
        final first = logical.at(point);
        final second = dense.at(point);
        for (var channel = 0; channel < 4; channel++) {
          expect(second[channel], closeTo(first[channel], 2));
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
      expect(ThemeColors.cardColor, const Color(0xFF19221E));
      expect(ThemeColors.surface0, AppPalette.dark.surface0);
      expect(ThemeColors.surfaceContainer, AppPalette.dark.surfaceContainer);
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

  testWidgets('held glass keeps its center clear', (tester) async {
    const boundaryKey = ValueKey('held-lens-tint');
    Future<List<int>> sample(bool dark, double drag) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 200,
                height: 120,
                child: ColoredBox(
                  color: const Color(0xFF303030),
                  child: Center(
                    child: SizedBox(
                      width: 100,
                      child: LiquidGlassSelectionLens(
                        height: 60,
                        isDark: dark,
                        highContrast: false,
                        accent: Colors.green,
                        drag: drag,
                        frosted: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          return [pixels[(60 * image.width + 100) * 4], pixels[0]];
        } finally {
          image.dispose();
        }
      }))!;
    }

    for (final dark in [false, true]) {
      final idle = await sample(dark, 0);
      final held = await sample(dark, 1);
      expect(
        (held.first - idle.first).abs(),
        lessThan(10),
        reason: 'The raised dome must preserve its clear center while held.',
      );
      expect(held.last, idle.last);
    }
    expect(tester.takeException(), isNull);
  });

  test(
    'LiquidGlassSettings and LiquidGlassRipple implement value equality',
    () {
      const a = LiquidGlassSettings();
      final runtimeSigma = double.parse('4.5');
      final b = LiquidGlassSettings(blurSigma: runtimeSigma);
      const c = LiquidGlassSettings(blurSigma: 6.0);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));

      const r1 = LiquidGlassRipple(
        origin: Offset(12, 24),
        progress: 0.4,
        strength: 0.8,
      );
      final runtimeProgress = double.parse('0.4');
      final r2 = LiquidGlassRipple(
        origin: const Offset(12, 24),
        progress: runtimeProgress,
        strength: 0.8,
      );
      const r3 = LiquidGlassRipple(
        origin: Offset(12, 24),
        progress: 0.5,
        strength: 0.8,
      );
      expect(r1, equals(r2));
      expect(r1.hashCode, equals(r2.hashCode));
      expect(r1, isNot(equals(r3)));
    },
  );

  testWidgets('FrostedGlassCard validates bounds and gates BackdropFilter', (
    tester,
  ) async {
    expect(
      () => FrostedGlassCard(blur: -1, child: const SizedBox()),
      throwsAssertionError,
    );
    expect(
      () => FrostedGlassCard(borderRadius: -1, child: const SizedBox()),
      throwsAssertionError,
    );

    // Light mode default uses blur.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FrostedGlassCard(child: Text('Light blur'))),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);

    // Zero blur skips BackdropFilter.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FrostedGlassCard(blur: 0, child: Text('Zero blur')),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);

    // Clip.none skips BackdropFilter.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FrostedGlassCard(
            clipBehavior: Clip.none,
            child: Text('Unclipped'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);

    // Opaque custom color skips BackdropFilter.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FrostedGlassCard(
            color: Color(0xFF224466),
            child: Text('Opaque'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);

    // ThemeData.dark() without AppPalette extension or global notifier flip
    // still selects dark cardColor and skips BackdropFilter when opaque.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: FrostedGlassCard(child: Text('Dark theme'))),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    final darkDecorated = tester
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .singleWhere((decoration) => decoration.color != null);
    expect(darkDecorated.color, AppPalette.dark.cardColor);

    // Translucent custom color in dark theme preserves BackdropFilter.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: Scaffold(
          body: FrostedGlassCard(
            color: Colors.black.withValues(alpha: 0.4),
            child: const Text('Translucent dark'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'LiquidGlassBackdrop widget mounts and updates RenderLiquidGlassBackdrop',
    (tester) async {
      late ui.FragmentProgram program;
      await tester.runAsync(() async {
        program = await ui.FragmentProgram.fromAsset(
          'shaders/liquid_glass.frag',
        );
      });
      final shader = program.fragmentShader();
      addTearDown(shader.dispose);
      var fraction = 0.0;
      late StateSetter updateFraction;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateFraction = setState;
              return Center(
                child: SizedBox.shrink(
                  child: LiquidGlassBackdrop(
                    shader: shader,
                    pixelRatio: 2.0,
                    lensFraction: fraction,
                    destinationCount: 3,
                    touch: const Offset(10, 10),
                    press: 0.5,
                    child: const SizedBox.shrink(),
                  ),
                ),
              );
            },
          ),
        ),
      );
      expect(
        tester.allRenderObjects.whereType<RenderLiquidGlassBackdrop>(),
        hasLength(1),
      );
      updateFraction(() => fraction = 1.0);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RenderLiquidGlassBackdrop validates args, diffs updates, and computes bounds',
    (tester) async {
      late ui.FragmentProgram program;
      await tester.runAsync(() async {
        program = await ui.FragmentProgram.fromAsset(
          'shaders/liquid_glass.frag',
        );
      });
      final shader = program.fragmentShader();
      addTearDown(shader.dispose);

      expect(
        () => LiquidGlassBackdrop(
          shader: shader,
          pixelRatio: 0,
          lensFraction: 0,
          destinationCount: 3,
          touch: Offset.zero,
          press: 0,
          child: const SizedBox(),
        ),
        throwsAssertionError,
      );
      expect(
        () => LiquidGlassBackdrop(
          shader: shader,
          pixelRatio: 1,
          lensFraction: 0,
          destinationCount: 0,
          touch: Offset.zero,
          press: 0,
          child: const SizedBox(),
        ),
        throwsAssertionError,
      );

      final render = _SpyRenderLiquidGlassBackdrop(
        shader,
        2.0,
        0.5,
        3,
        Offset.zero,
        0,
        const LiquidGlassSettings(),
        0,
        [const LiquidGlassRipple(origin: Offset(10, 10), progress: 0.2)],
      );
      addTearDown(render.dispose);

      expect(
        () => render.update(
          shader,
          0,
          0.5,
          3,
          Offset.zero,
          0,
          const LiquidGlassSettings(),
        ),
        throwsAssertionError,
      );
      expect(
        () => render.update(
          shader,
          2.0,
          0.5,
          0,
          Offset.zero,
          0,
          const LiquidGlassSettings(),
        ),
        throwsAssertionError,
      );

      render.markNeedsPaintCalls = 0;
      // Equal settings and ripples (new list & value instances) must early-return.
      final mutableRipples = [
        const LiquidGlassRipple(origin: Offset(10, 10), progress: 0.2),
      ];
      final runtimeSigma = double.parse('4.5');
      render.update(
        shader,
        2.0,
        0.5,
        3,
        Offset.zero,
        0,
        LiquidGlassSettings(blurSigma: runtimeSigma),
        ripples: mutableRipples,
      );
      expect(render.markNeedsPaintCalls, 0);

      // Mutating the caller's previous list after a change must not corrupt state.
      mutableRipples.clear();
      render.update(
        shader,
        2.0,
        0.75,
        3,
        Offset.zero,
        0,
        const LiquidGlassSettings(),
        ripples: const [
          LiquidGlassRipple(origin: Offset(10, 10), progress: 0.2),
        ],
      );
      expect(render.markNeedsPaintCalls, 1);

      render.layout(const BoxConstraints.tightFor(width: 200, height: 60));
      final transform = Matrix4.translationValues(12, 34, 0)
        ..scaleByDouble(0.5, 0.5, 1, 1);
      final physicalBounds = render.computePhysicalBounds(transform);
      expect(physicalBounds, const Rect.fromLTWH(24, 68, 200, 60));

      // uPixelRatio (float 6) must match scaleRatio (2.0 * 0.5 = 1.0), not raw _pixelRatio (2.0).
      final uniforms = <int, double>{};
      final usedScaleRatio = render.applyShaderUniforms(
        physicalBounds,
        setFloat: (index, value) => uniforms[index] = value,
      );
      expect(usedScaleRatio, 1.0);
      expect(uniforms[6], 1.0);

      // Early returns on empty size and zero physical rect clear any retained backdrop layer.
      final zeroTransformRender = _SpyRenderLiquidGlassBackdrop(
        shader,
        2.0,
        0.5,
        3,
        Offset.zero,
        0,
        const LiquidGlassSettings(),
      );
      addTearDown(zeroTransformRender.dispose);
      zeroTransformRender.layout(
        const BoxConstraints.tightFor(width: 200, height: 60),
      );
      zeroTransformRender.seedBackdropLayerForTesting(BackdropFilterLayer());
      expect(zeroTransformRender.hasBackdropLayer, isTrue);
      // Empty size triggers the first early return and clears the layer handle.
      zeroTransformRender.layout(
        const BoxConstraints.tightFor(width: 0, height: 0),
      );
      zeroTransformRender.paint(
        PaintingContext(ContainerLayer(), Rect.zero),
        Offset.zero,
      );
      expect(zeroTransformRender.hasBackdropLayer, isFalse);

      // Zero physical bounds (ancestor zero scale) triggers the second early return and clears layer.
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: Transform.scale(
              scale: 0,
              child: SizedBox(
                width: 200,
                height: 60,
                child: LiquidGlassBackdrop(
                  shader: shader,
                  pixelRatio: 2.0,
                  lensFraction: 0.5,
                  destinationCount: 3,
                  touch: Offset.zero,
                  press: 0,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      final backdropRo = tester.renderObject<RenderLiquidGlassBackdrop>(
        find.byType(LiquidGlassBackdrop),
      );
      backdropRo.seedBackdropLayerForTesting(BackdropFilterLayer());
      backdropRo.paint(
        PaintingContext(ContainerLayer(), Rect.zero),
        Offset.zero,
      );
      expect(backdropRo.hasBackdropLayer, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LiquidGlassSurface high-contrast dark border ignores global flag',
    (tester) async {
      final previousTheme = isBlackAndWhiteTheme.value;
      isBlackAndWhiteTheme.value = false;
      addTearDown(() => isBlackAndWhiteTheme.value = previousTheme);
      const key = ValueKey('hc-dark-surface');
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 120,
                height: 60,
                child: LiquidGlassSurface(
                  isDark: true,
                  highContrast: true,
                  touch: Offset.zero,
                  press: 0,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      final pixels = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return Uint8List.fromList(data.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }))!;
      // Top border pixel at x=60, y=0 sits inside the 1.5px stroke around 0.8
      // and should match light-on-dark ink700 (~197).
      final offset = (0 * 120 + 60) * 4;
      expect(pixels[offset], greaterThan(150));
      expect(pixels[offset + 1], greaterThan(150));
      expect(pixels[offset + 2], greaterThan(150));
      expect(tester.takeException(), isNull);
    },
  );
}

class _SpyRenderLiquidGlassBackdrop extends RenderLiquidGlassBackdrop {
  _SpyRenderLiquidGlassBackdrop(
    super.shader,
    super.pixelRatio,
    super.fraction,
    super.count,
    super.touch,
    super.press,
    super.settings, [
    super.drag,
    super.ripples,
  ]);

  int markNeedsPaintCalls = 0;

  @override
  void markNeedsPaint() {
    markNeedsPaintCalls++;
    super.markNeedsPaint();
  }
}
