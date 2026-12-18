import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:material_ui/material_ui.dart';

const _configuredOutputDir = String.fromEnvironment('OUTPUT_DIR');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture native water displacement with a real image sampler', (
    tester,
  ) async {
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
    await tester.runAsync(() async {
      const width = 400.0;
      const height = 160.0;
      const ratio = 2.0;
      const bounds = Rect.fromLTWH(12, 38, 376, 84);
      const origin = Offset(45, 42);
      const settings = LiquidGlassSettings();
      final inputRecorder = ui.PictureRecorder();
      final canvas = Canvas(inputRecorder)..scale(ratio);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, width, height),
        Paint()..color = const Color(0xFFE9EDE2),
      );
      for (var x = 0.0; x <= width; x += 12) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, height),
          Paint()
            ..color = const Color(0xFF547366)
            ..strokeWidth = 1.5,
        );
      }
      for (var y = 8.0; y <= height; y += 12) {
        canvas.drawLine(
          Offset(0, y),
          Offset(width, y),
          Paint()
            ..color = const Color(0xFF547366)
            ..strokeWidth = 1.5,
        );
      }
      for (var index = 0; index < 5; index++) {
        final center = Offset(52 + index * 74, 80);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: 32, height: 32),
            const Radius.circular(5),
          ),
          Paint()
            ..color = index.isEven
                ? const Color(0xFFC77A50)
                : const Color(0xFF709E85),
        );
        canvas.drawLine(
          center - const Offset(9, 0),
          center + const Offset(9, 0),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 3,
        );
        canvas.drawLine(
          center - const Offset(0, 9),
          center + const Offset(0, 9),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 3,
        );
      }
      final inputPicture = inputRecorder.endRecording();
      final ui.Image input;
      try {
        input = await inputPicture.toImage(
          (width * ratio).round(),
          (height * ratio).round(),
        );
      } finally {
        inputPicture.dispose();
      }
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      try {
        for (var frame = 0; frame <= 45; frame++) {
          final progress = frame / 45;
          final shader = program.fragmentShader();
          ui.Picture? picture;
          ui.Image? image;
          try {
            final values = <double>[
              width * ratio,
              height * ratio,
              bounds.left * ratio,
              bounds.top * ratio,
              bounds.width * ratio,
              bounds.height * ratio,
              ratio,
              1000,
              1000,
              40,
              60,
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
              0,
              origin.dx * ratio,
              origin.dy * ratio,
              progress,
              1,
              0,
              0,
              0,
              0,
              0,
              0,
              0,
              0,
            ];
            for (var index = 0; index < values.length; index++) {
              shader.setFloat(index, values[index]);
            }
            shader.setImageSampler(0, input);
            final recorder = ui.PictureRecorder();
            Canvas(recorder).drawRect(
              const Rect.fromLTWH(0, 0, width * ratio, height * ratio),
              Paint()..shader = shader,
            );
            picture = recorder.endRecording();
            image = await picture.toImage(
              (width * ratio).round(),
              (height * ratio).round(),
            );
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            expect(data, isNotNull);
            expect(data!.lengthInBytes, greaterThan(0));
            await File(
              '${outDir.path}/native_wave_${frame.toString().padLeft(3, '0')}.png',
            ).writeAsBytes(data.buffer.asUint8List());
          } finally {
            image?.dispose();
            picture?.dispose();
            shader.dispose();
          }
        }
      } finally {
        input.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  });
}
