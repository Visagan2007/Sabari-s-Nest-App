import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _frameSize = Size(320, 180);
const _bubbleBounds = Rect.fromLTWH(112, 56, 96, 60);
const _barBounds = Rect.fromLTWH(32, 54, 256, 72);

class _BubbleFrame {
  const _BubbleFrame(this.pixels, this.source, this.width, this.pixelRatio);

  final Uint8List pixels;
  final Uint8List source;
  final int width;
  final double pixelRatio;

  List<int> _at(Uint8List bytes, Offset point) {
    final x = (point.dx * pixelRatio).floor();
    final y = (point.dy * pixelRatio).floor();
    final offset = (y * width + x) * 4;
    return bytes.sublist(offset, offset + 4);
  }

  List<int> at(Offset point) => _at(pixels, point);
  List<int> sourceAt(Offset point) => _at(source, point);
  int channelAtPhysical(int x, int y, int channel) =>
      pixels[(y * width + x) * 4 + channel];

  List<int> displacementAt(Offset point) {
    final actual = at(point);
    final original = sourceAt(point);
    return [
      for (var channel = 0; channel < 3; channel++)
        actual[channel] - original[channel],
    ];
  }

  int differenceAt(Offset point) =>
      displacementAt(point).fold(0, (total, channel) => total + channel.abs());
}

// Coordinate-coded colors make even small source shifts measurable. The blue
// channel also supplies a dark bar against a lighter page. This uses the real
// compiled shader and an image sampler without requiring native filter support.
Future<_BubbleFrame> _renderBubble(
  ui.FragmentProgram program, {
  double pixelRatio = 1,
  double refraction = 1,
  double lift = 1,
  double motion = 0,
}) async {
  final width = (_frameSize.width * pixelRatio).round();
  final height = (_frameSize.height * pixelRatio).round();
  final input = Uint8List(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final logical = Offset((x + 0.5) / pixelRatio, (y + 0.5) / pixelRatio);
      final offset = (y * width + x) * 4;
      input[offset] = (32 + logical.dx * 0.6).round();
      input[offset + 1] = (logical.dy * 2.0).clamp(0, 255).round();
      input[offset + 2] = _barBounds.contains(logical) ? 24 : 176;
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
  ui.Image? output;
  try {
    final uniforms = <double>[
      width.toDouble(),
      height.toDouble(),
      _bubbleBounds.left * pixelRatio,
      _bubbleBounds.top * pixelRatio,
      _bubbleBounds.width * pixelRatio,
      _bubbleBounds.height * pixelRatio,
      pixelRatio,
      lift,
      motion,
      refraction,
    ];
    for (var index = 0; index < uniforms.length; index++) {
      shader.setFloat(index, uniforms[index]);
    }
    shader.setImageSampler(0, backdrop);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..shader = shader,
    );
    picture = recorder.endRecording();
    output = await picture.toImage(width, height);
    final data = (await output.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    return _BubbleFrame(
      Uint8List.fromList(data.buffer.asUint8List()),
      input,
      width,
      pixelRatio,
    );
  } finally {
    output?.dispose();
    picture?.dispose();
    shader.dispose();
    backdrop.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dragging bends only the narrow inner edge of the capsule', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_bubble.frag',
      );
      final frame = await _renderBubble(program);
      var changedEdgePixels = 0;
      for (var x = 145; x <= 175; x++) {
        for (var y = 58; y <= 61; y++) {
          if (frame.differenceAt(Offset(x.toDouble(), y.toDouble())) > 3) {
            changedEdgePixels++;
          }
        }
      }
      expect(changedEdgePixels, greaterThan(35));

      for (var x = 136; x <= 184; x += 3) {
        for (var y = 72; y <= 100; y += 3) {
          final point = Offset(x.toDouble(), y.toDouble());
          expect(
            frame.at(point),
            frame.sourceAt(point),
            reason: 'The center must stay undistorted at $point.',
          );
        }
      }
      for (final point in const [
        Offset(110, 86),
        Offset(210, 86),
        Offset(160, 54),
        Offset(160, 118),
        Offset(113, 60),
        Offset(207, 60),
        Offset(113, 112),
        Offset(207, 112),
        Offset(80, 90),
        Offset(240, 90),
        Offset(10, 10),
        Offset(300, 170),
      ]) {
        expect(
          frame.at(point),
          frame.sourceAt(point),
          reason: 'Pixels outside the capsule must stay unchanged at $point.',
        );
      }
    });
  });

  testWidgets('idle and stationary hold preserve the complete source image', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_bubble.frag',
      );
      final frame = await _renderBubble(program, refraction: 0);
      expect(frame.pixels, orderedEquals(frame.source));
    });
  });

  testWidgets('inner edge refraction stays stable across pixel densities', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_bubble.frag',
      );
      final standard = await _renderBubble(program);
      final dense = await _renderBubble(program, pixelRatio: 3);
      for (final point in const [
        Offset(146, 59),
        Offset(160, 59),
        Offset(174, 59),
        Offset(115, 85),
        Offset(204, 85),
        Offset(160, 112),
      ]) {
        final standardShift = standard.displacementAt(point);
        final denseShift = dense.displacementAt(point);
        for (var channel = 0; channel < 3; channel++) {
          expect(
            denseShift[channel],
            closeTo(standardShift[channel], 2),
            reason: 'DPR must preserve logical edge optics at $point.',
          );
        }
      }
    });
  });

  testWidgets('rim refraction never folds or reverses the sampled image', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_bubble.frag',
      );
      for (final pixelRatio in [1.0, 3.0]) {
        for (final lift in [0.0, 1.0]) {
          for (final motion in [-1.0, 1.0]) {
            final frame = await _renderBubble(
              program,
              pixelRatio: pixelRatio,
              lift: lift,
              motion: motion,
            );
            final description =
                'DPR=$pixelRatio, lift=$lift, direction=$motion';
            // These channels encode increasing source coordinates. A reversed
            // output step reveals image folding, including chromatic fringes.
            final scanY = (86 * pixelRatio).round();
            var previousRed = -1;
            for (
              var x = (109 * pixelRatio).round();
              x <= (211 * pixelRatio).round();
              x++
            ) {
              final red = frame.channelAtPhysical(x, scanY, 0);
              expect(
                red,
                greaterThanOrEqualTo(previousRed),
                reason: 'Horizontal rim folded at x=$x ($description).',
              );
              previousRed = red;
            }
            final scanX = (160 * pixelRatio).round();
            var previousGreen = -1;
            for (
              var y = (53 * pixelRatio).round();
              y <= (119 * pixelRatio).round();
              y++
            ) {
              final green = frame.channelAtPhysical(scanX, y, 1);
              expect(
                green,
                greaterThanOrEqualTo(previousGreen),
                reason: 'Vertical rim folded at y=$y ($description).',
              );
              previousGreen = green;
            }
          }
        }
      }
    });
  });
}
