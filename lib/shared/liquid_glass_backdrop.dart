import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Uses the live composited backdrop, without capturing app screenshots.
class LiquidGlassBackdrop extends SingleChildRenderObjectWidget {
  const LiquidGlassBackdrop({
    super.key,
    required this.shader,
    required this.pixelRatio,
    required this.lensFraction,
    required this.destinationCount,
    required this.touch,
    required this.press,
    required super.child,
  });

  final ui.FragmentShader shader;
  final double pixelRatio;
  final double lensFraction;
  final int destinationCount;
  final Offset touch;
  final double press;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderLiquidGlassBackdrop(
        shader,
        pixelRatio,
        lensFraction,
        destinationCount,
        touch,
        press,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderLiquidGlassBackdrop renderObject,
  ) {
    renderObject.update(
      shader,
      pixelRatio,
      lensFraction,
      destinationCount,
      touch,
      press,
    );
  }
}

class RenderLiquidGlassBackdrop extends RenderProxyBox {
  RenderLiquidGlassBackdrop(
    this._shader,
    this._pixelRatio,
    this._fraction,
    this._count,
    this._touch,
    this._press,
  );

  ui.FragmentShader _shader;
  double _pixelRatio;
  double _fraction;
  int _count;
  Offset _touch;
  double _press;
  final _layer = LayerHandle<BackdropFilterLayer>();

  void update(
    ui.FragmentShader shader,
    double pixelRatio,
    double fraction,
    int count,
    Offset touch,
    double press,
  ) {
    _shader = shader;
    _pixelRatio = pixelRatio;
    _fraction = fraction;
    _count = count;
    _touch = touch;
    _press = press;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    final origin = localToGlobal(Offset.zero) * _pixelRatio;
    final width = size.width * _pixelRatio;
    final height = size.height * _pixelRatio;
    final inset = 5 * _pixelRatio;
    final lane = (width - inset * 2) / _count;
    final lensWidth = lane - 2 * _pixelRatio;
    final lensHeight = height - 18 * _pixelRatio;
    // The first two floats and sampler zero belong to the rendering engine.
    final values = [
      origin.dx,
      origin.dy,
      width,
      height,
      _pixelRatio,
      inset + lane * (_count - 1) * _fraction + _pixelRatio,
      (height - lensHeight) / 2,
      lensWidth,
      lensHeight,
      _touch.dx * _pixelRatio,
      _touch.dy * _pixelRatio,
      _press,
    ];
    for (var i = 0; i < values.length; i++) {
      _shader.setFloat(i + 2, values[i]);
    }
    _layer.layer ??= BackdropFilterLayer();
    _layer.layer!.filter = ui.ImageFilter.compose(
      outer: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
      inner: ui.ImageFilter.shader(_shader),
    );
    _layer.layer!.blendMode = BlendMode.srcOver;
    context.pushLayer(_layer.layer!, super.paint, offset);
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }
}
