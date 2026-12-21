import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_image/crop_image.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';

/// Straight (unpremultiplied) RGBA8888 pixels returned by [showAvatarCropDialog]
/// to avoid an intermediate Flutter PNG encode before Rust optimization.
typedef CroppedAvatarRgba = ({Uint8List rgbaBytes, int width, int height});

/// Encodes a straight-alpha RGBA8888 crop to PNG in Dart solely as a fallback
/// when the native Rust optimizer is unavailable or rejects the buffer.
Future<Uint8List> encodeCroppedAvatarRgbaToPng(CroppedAvatarRgba crop) async {
  final expectedLen = crop.width * crop.height * 4;
  if (crop.width <= 0 ||
      crop.height <= 0 ||
      crop.rgbaBytes.length != expectedLen) {
    throw ArgumentError('Invalid RGBA avatar buffer dimensions or length.');
  }
  // `ui.PixelFormat.rgba8888` expects premultiplied RGB; convert from straight
  // alpha without mutating the caller's buffer.
  final premultiplied = Uint8List(crop.rgbaBytes.length);
  for (var i = 0; i < crop.rgbaBytes.length; i += 4) {
    final a = crop.rgbaBytes[i + 3];
    if (a == 255) {
      premultiplied[i] = crop.rgbaBytes[i];
      premultiplied[i + 1] = crop.rgbaBytes[i + 1];
      premultiplied[i + 2] = crop.rgbaBytes[i + 2];
      premultiplied[i + 3] = 255;
    } else if (a > 0) {
      premultiplied[i] = (crop.rgbaBytes[i] * a + 127) ~/ 255;
      premultiplied[i + 1] = (crop.rgbaBytes[i + 1] * a + 127) ~/ 255;
      premultiplied[i + 2] = (crop.rgbaBytes[i + 2] * a + 127) ~/ 255;
      premultiplied[i + 3] = a;
    }
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    premultiplied,
    crop.width,
    crop.height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final image = await completer.future;
  try {
    final pngData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (pngData == null) {
      throw StateError('Failed to encode cropped avatar to PNG.');
    }
    return pngData.buffer.asUint8List(
      pngData.offsetInBytes,
      pngData.lengthInBytes,
    );
  } finally {
    image.dispose();
  }
}

/// Opens a responsive 1:1 avatar cropper and disposes its [CropController]
/// strictly after [MotionDialogRoute.completed] resolves.
Future<CroppedAvatarRgba?> showAvatarCropDialog(
  BuildContext context,
  Uint8List bytes,
) async {
  final controller = CropController(aspectRatio: 1.0);
  final navigator = Navigator.of(context, rootNavigator: true);
  final callerDirectionality = context
      .getInheritedWidgetOfExactType<Directionality>();
  final callerMedia = context.getInheritedWidgetOfExactType<MediaQuery>();
  final navigatorMedia = navigator.context
      .getInheritedWidgetOfExactType<MediaQuery>();
  final scopedMedia =
      callerMedia != null && !identical(callerMedia, navigatorMedia)
      ? callerMedia.data
      : null;

  final route = MotionDialogRoute<CroppedAvatarRgba>(
    context: context,
    barrierDismissible: false,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierColor:
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54,
    useSafeArea: true,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    builder: (_) {
      Widget dialog = _AvatarCropDialog(controller: controller, bytes: bytes);
      if (scopedMedia != null) {
        dialog = MediaQuery(data: scopedMedia, child: dialog);
      }
      if (callerDirectionality != null) {
        dialog = Directionality(
          textDirection: callerDirectionality.textDirection,
          child: dialog,
        );
      }
      return dialog;
    },
  );

  final popped = navigator.push<CroppedAvatarRgba>(route);
  try {
    return await popped;
  } finally {
    await route.completed;
    controller.dispose();
  }
}

class _AvatarCropDialog extends StatefulWidget {
  const _AvatarCropDialog({required this.controller, required this.bytes});

  final CropController controller;
  final Uint8List bytes;

  @override
  State<_AvatarCropDialog> createState() => _AvatarCropDialogState();
}

class _AvatarCropDialogState extends State<_AvatarCropDialog> {
  bool _cropping = false;

  Future<void> _cropAndPop() async {
    if (_cropping || widget.controller.getImage() == null) return;
    setState(() => _cropping = true);
    var popped = false;
    try {
      final bitmap = await widget.controller.croppedBitmap();
      try {
        final data = await bitmap.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (!mounted || data == null) return;
        final rgbaBytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final CroppedAvatarRgba crop = (
          rgbaBytes: rgbaBytes,
          width: bitmap.width,
          height: bitmap.height,
        );
        Navigator.pop(context, crop);
        popped = true;
      } finally {
        bitmap.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not crop this image. Please choose another photo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted && !popped) {
        setState(() => _cropping = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return PopScope(
      canPop: !_cropping,
      child: AlertDialog(
        backgroundColor: palette.surface,
        title: const Text('Crop Profile Picture'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400, maxHeight: 400),
          child: SizedBox(
            width: 400,
            child: AspectRatio(
              aspectRatio: 1,
              child: CropImage(
                controller: widget.controller,
                image: Image.memory(widget.bytes),
                paddingSize: 25.0,
                alwaysMove: true,
              ),
            ),
          ),
        ),
        actions: [
          MotionPress(
            enabled: !_cropping,
            child: TextButton(
              onPressed: _cropping ? null : () => Navigator.pop(context, null),
              child: const Text('Cancel'),
            ),
          ),
          ValueListenableBuilder<CropControllerValue>(
            valueListenable: widget.controller,
            builder: (context, _, _) {
              final canCrop =
                  !_cropping && widget.controller.getImage() != null;
              return MotionPress(
                enabled: canCrop,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.brand700,
                    foregroundColor: palette.onBrand,
                  ),
                  onPressed: canCrop ? _cropAndPop : null,
                  child: const Text('Crop & Upload'),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
