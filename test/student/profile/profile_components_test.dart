import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_image/crop_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/profile/avatar_crop_dialog.dart';
import 'package:hostel_admin/student/profile/profile_cards.dart';
import 'package:hostel_admin/student/profile/profile_digital_id_card.dart';
import 'package:hostel_admin/student/profile/profile_fullscreen_photo_dialog.dart';
import 'package:material_ui/material_ui.dart';

Future<Uint8List> _createTestPngBytes(WidgetTester tester) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 16, 16),
      Paint()..color = const Color(0xFF3A655B),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(16, 16);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    bytes = data!.buffer.asUint8List();
  });
  return bytes;
}

void main() {
  group('ProfileCards & ProfileDigitalIdCard', () {
    testWidgets(
      'ProfileAvatarButton, ProfileSectionCard, and ProfileDetailRow handle upload, invalid URL, and 2.0x narrow layout',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    ProfileAvatarButton(
                      avatarUrl: 'http://insecure.example.com/photo.png',
                      name: '   ',
                      isUploading: false,
                      onTap: () => taps++,
                    ),
                    const ProfileAvatarButton(
                      avatarUrl: null,
                      name: 'ananya',
                      isUploading: true,
                      onTap: null,
                    ),
                    const ProfileSectionCard(
                      title: 'Stay Details',
                      icon: Icons.hotel_rounded,
                      badge: 'Active',
                      child: Column(
                        children: [
                          ProfileDetailRow(
                            label: 'Room',
                            value: '204 • Bed 2',
                            icon: Icons.verified,
                            iconText: 'Verified',
                            subtext: '2nd Floor',
                          ),
                          SizedBox(height: 8),
                          ProfileDetailRow(label: 'Email', value: 'a@b.com'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('S'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Stay Details'), findsOneWidget);
        expect(find.text('2nd Floor'), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('Profile photo options').first);
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ProfileDigitalIdCard covers empty/short/long UID and room-bed pattern variants',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    ProfileDigitalIdCard(
                      name: 'Asha',
                      userId: '',
                      roomNo: null,
                      bedNo: null,
                    ),
                    ProfileDigitalIdCard(
                      name: 'Bala',
                      userId: 'abc12',
                      roomNo: '101',
                      bedNo: null,
                    ),
                    ProfileDigitalIdCard(
                      name: 'Charu',
                      userId: 'deadbeef-1234',
                      roomNo: '204',
                      bedNo: 'b',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('UID: —'), findsOneWidget);
        expect(find.text('Room not assigned'), findsOneWidget);
        expect(find.text('UID: ABC12'), findsOneWidget);
        expect(find.text('Room 101'), findsOneWidget);
        expect(find.text('UID: DEADBEEF'), findsOneWidget);
        expect(find.text('Room 204 • Bed 2'), findsOneWidget);
        // Empty UID keeps fallback icon; non-empty UIDs render real QR CustomPaint.
        expect(find.byIcon(Icons.qr_code_2), findsOneWidget);
        expect(
          find.byKey(const ValueKey('digital-id-qr-code')),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AvatarCropDialog & FullscreenAvatarDialog', () {
    testWidgets(
      'showAvatarCropDialog cancels cleanly and returns PNG bytes on Crop & Upload',
      (tester) async {
        final pngBytes = await _createTestPngBytes(tester);
        late BuildContext rootContext;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        // 1) Cancel path resolves null and disposes CropController cleanly.
        final cancelFuture = showAvatarCropDialog(rootContext, pngBytes);
        await tester.pump();
        await tester.pump();
        expect(find.text('Crop Profile Picture'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await cancelFuture, isNull);

        // 2) Crop & Upload path decodes image cleanly and returns PNG bytes.
        await tester.runAsync(
          () => precacheImage(
            MemoryImage(pngBytes),
            rootContext,
          ).timeout(const Duration(seconds: 5)),
        );
        final cropFuture = showAvatarCropDialog(rootContext, pngBytes);
        await tester.pumpAndSettle();

        final cropWidget = tester.widget<CropImage>(find.byType(CropImage));
        final controller = cropWidget.controller!;
        expect(controller.getImage(), isNotNull);

        final dialogContext = tester.element(find.text('Crop & Upload'));
        final routeAnimation = ModalRoute.of(dialogContext)!.animation!;
        final popStarted = Completer<void>();
        void onRouteStatus(AnimationStatus status) {
          if ((status == AnimationStatus.reverse ||
                  status == AnimationStatus.dismissed) &&
              !popStarted.isCompleted) {
            popStarted.complete();
          }
        }

        routeAnimation.addStatusListener(onRouteStatus);
        try {
          await tester.tap(find.text('Crop & Upload'));
          final cropWatch = Stopwatch()..start();
          while (!popStarted.isCompleted &&
              cropWatch.elapsed < const Duration(seconds: 5)) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(popStarted.isCompleted, isTrue);
          // While the exit animation is running, cropping stays locked to block double-pops.
          final cancelButton = tester.widget<TextButton>(
            find.ancestor(
              of: find.text('Cancel'),
              matching: find.byType(TextButton),
            ),
          );
          final cropButton = tester.widget<ElevatedButton>(
            find.ancestor(
              of: find.text('Crop & Upload'),
              matching: find.byType(ElevatedButton),
            ),
          );
          final popScope = tester.widget<PopScope<dynamic>>(
            find.byType(PopScope<dynamic>),
          );
          expect(cancelButton.onPressed, isNull);
          expect(cropButton.onPressed, isNull);
          expect(popScope.canPop, isFalse);
        } finally {
          routeAnimation.removeStatusListener(onRouteStatus);
        }
        await tester.pumpAndSettle();

        final cropped = await cropFuture;
        expect(cropped, isNotNull);
        expect(cropped!.isNotEmpty, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'showFullscreenAvatarDialog handles image error fallback, RTL >=48dp close button, and >=4.5:1 light/dark close scrim contrast',
      (tester) async {
        double contrastRatio(Color fg, Color bg) {
          final l1 = fg.computeLuminance();
          final l2 = bg.computeLuminance();
          final lighter = math.max(l1, l2);
          final darker = math.min(l1, l2);
          return (lighter + 0.05) / (darker + 0.05);
        }

        Color compositeOverWhite(Color overlay) {
          final a = overlay.a;
          final r = overlay.r * a + 1.0 * (1 - a);
          final g = overlay.g * a + 1.0 * (1 - a);
          final b = overlay.b * a + 1.0 * (1 - a);
          return Color.from(alpha: 1, red: r, green: g, blue: b);
        }

        for (final brightness in [Brightness.light, Brightness.dark]) {
          late BuildContext rootContext;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(brightness),
              builder: (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    rootContext = context;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          );

          final dialogFuture = showFullscreenAvatarDialog(
            rootContext,
            'https://example.invalid/avatar.png',
          );
          await tester.pumpAndSettle();

          final closeBtn = find.byTooltip('Close photo');
          expect(closeBtn, findsOneWidget);
          expect(tester.getSize(closeBtn).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(closeBtn).height, greaterThanOrEqualTo(48));
          expect(find.byType(InteractiveViewer), findsOneWidget);

          final buttonWidget = tester.widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.close),
          );
          final bgColor = buttonWidget.style!.backgroundColor!.resolve({})!;
          final iconColor = (buttonWidget.icon as Icon).color!;
          final worstCaseOverWhite = compositeOverWhite(bgColor);
          expect(
            contrastRatio(iconColor, worstCaseOverWhite),
            greaterThanOrEqualTo(4.5),
            reason:
                'Close icon must keep >=4.5:1 over bright photos in $brightness',
          );

          await tester.tap(closeBtn);
          await tester.pumpAndSettle();
          await dialogFuture;
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
