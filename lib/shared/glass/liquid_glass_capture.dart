import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'liquid_glass_backdrop.dart';
import 'liquid_glass_settings.dart';

typedef LiquidGlassCapture = Future<LiquidGlassSnapshot?> Function(
  Rect globalBounds,
);

class LiquidGlassCaptureBoundary extends SingleChildRenderObjectWidget {
  const LiquidGlassCaptureBoundary({super.key, required super.child});

  @override
  RenderLiquidGlassCaptureBoundary createRenderObject(BuildContext context) =>
      RenderLiquidGlassCaptureBoundary();
}

class RenderLiquidGlassCaptureBoundary extends RenderRepaintBoundary {
  Future<ui.Image> capture(Rect bounds, {required double pixelRatio}) {
    final captureLayer = layer;
    if (captureLayer is! OffsetLayer) {
      throw StateError(
        'The body must be painted before capturing its backdrop.',
      );
    }
    return captureLayer.toImage(bounds, pixelRatio: pixelRatio);
  }
}

class LiquidGlassSnapshot {
  LiquidGlassSnapshot({
    required this.image,
    required this.bounds,
    required this.pixelRatio,
  });

  final ui.Image image;
  final Rect bounds;
  final double pixelRatio;
  bool _disposed = false;

  Size get logicalSize =>
      Size(image.width / pixelRatio, image.height / pixelRatio);
  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

class LiquidGlassRippleBackdrop extends StatelessWidget {
  const LiquidGlassRippleBackdrop({
    super.key,
    required this.shader,
    required this.snapshot,
    required this.navbarBounds,
    required this.ripples,
    required this.settings,
  });

  final ui.FragmentShader shader;
  final LiquidGlassSnapshot snapshot;
  final Rect navbarBounds;
  final List<LiquidGlassRipple> ripples;
  final LiquidGlassSettings settings;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: _CapturedRipplePainter(
        shader: shader,
        snapshot: snapshot,
        navbarBounds: navbarBounds,
        ripples: ripples,
        settings: settings,
      ),
    ),
  );
}

class _CapturedRipplePainter extends CustomPainter {
  const _CapturedRipplePainter({
    required this.shader,
    required this.snapshot,
    required this.navbarBounds,
    required this.ripples,
    required this.settings,
  });

  final ui.FragmentShader shader;
  final LiquidGlassSnapshot snapshot;
  final Rect navbarBounds;
  final List<LiquidGlassRipple> ripples;
  final LiquidGlassSettings settings;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || snapshot.isDisposed) return;
    final captureSize = snapshot.logicalSize;
    final captureOffset = navbarBounds.topLeft - snapshot.bounds.topLeft;
    final values = <double>[
      size.width,
      size.height,
      captureSize.width,
      captureSize.height,
      captureOffset.dx,
      captureOffset.dy,
      settings.rippleEffect,
    ];
    final first = ripples.length > 3 ? ripples.length - 3 : 0;
    for (var slot = 0; slot < 3; slot++) {
      final index = first + slot;
      final ripple = index < ripples.length ? ripples[index] : null;
      values.addAll([
        ripple?.origin.dx ?? 0,
        ripple?.origin.dy ?? 0,
        ripple?.progress ?? 0,
        ripple?.strength ?? 0,
      ]);
    }
    values.add(settings.blurSigma);
    for (var index = 0; index < values.length; index++) {
      shader.setFloat(index, values[index]);
    }
    shader.setImageSampler(0, snapshot.image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_CapturedRipplePainter oldDelegate) =>
      shader != oldDelegate.shader ||
      snapshot != oldDelegate.snapshot ||
      navbarBounds != oldDelegate.navbarBounds ||
      ripples != oldDelegate.ripples ||
      settings != oldDelegate.settings;
}
