import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/animated_startup_splash.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader = FontLoader('Roboto')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    await loader.load();
  });

  for (final size in [
    const Size(360, 800),
    const Size(390, 844),
    const Size(768, 1024),
    const Size(320, 640),
  ]) {
    testWidgets('startup preview ${size.width}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const boundary = ValueKey('splash-preview');
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
              ),
              child: child!,
            ),
            home: AnimatedStartupSplash(slow: size.width == 320),
          ),
        ),
      );
      const goldenDir = 'tmp/verification/startup_splash_20261105';
      for (var frame = 0; frame < (size.width == 390 ? 12 : 1); frame++) {
        if (frame > 0) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        final goldenName = 'preview_${size.width.toInt()}_$frame.png';
        if (File('$goldenDir/$goldenName').existsSync()) {
          await expectLater(
            find.byKey(boundary),
            matchesGoldenFile(goldenName),
          );
        } else {
          final renderBoundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(boundary),
          );
          final bytes = await tester.runAsync(() async {
            final image = await renderBoundary.toImage();
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              return data?.buffer.asUint8List();
            } finally {
              image.dispose();
            }
          });
          expect(bytes, isNotNull);
          expect(bytes, isNotEmpty);
        }
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
}
