import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'liquid_glass_settings.dart';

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
    this.settings = const LiquidGlassSettings(),
    required super.child,
  });

  final ui.FragmentShader shader;
  final double pixelRatio;
  final double lensFraction;
  final int destinationCount;
  final Offset touch;
  final double press;
  final LiquidGlassSettings settings;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderLiquidGlassBackdrop(
        shader,
        pixelRatio,
        lensFraction,
        destinationCount,
        touch,
        press,
        settings,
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
      settings,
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
    this._settings,
  );

  ui.FragmentShader _shader;
  double _pixelRatio;
  double _fraction;
  int _count;
  Offset _touch;
  double _press;
  LiquidGlassSettings _settings;
  final _layer = LayerHandle<BackdropFilterLayer>();

  void update(
    ui.FragmentShader shader,
    double pixelRatio,
    double fraction,
    int count,
    Offset touch,
    double press,
    LiquidGlassSettings settings,
  ) {
    _shader = shader;
    _pixelRatio = pixelRatio;
    _fraction = fraction;
    _count = count;
    _touch = touch;
    _press = press;
    _settings = settings;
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
    // Match the visible selection pill, including its press deformation.
    final lensWidth = (lane - 2 * _pixelRatio) * (1 + _press * 0.025);
    final lensHeight = (height - 18 * _pixelRatio) * (1 - _press * 0.025);
    // The first two floats and sampler zero belong to the rendering engine.
    final values = [
      origin.dx,
      origin.dy,
      width,
      height,
      _pixelRatio,
      inset + lane * (_count - 1) * _fraction + (lane - lensWidth) / 2,
      (height - lensHeight) / 2,
      lensWidth,
      lensHeight,
      _touch.dx * _pixelRatio,
      _touch.dy * _pixelRatio,
      _press,
      _settings.edgeIntensity,
      _settings.rimIntensity,
      _settings.baseIntensity,
      _settings.cornerBoost,
      _settings.edgeDistance,
      _settings.rimDistance,
      _settings.baseDistance,
      _settings.rippleEffect,
    ];
    for (var i = 0; i < values.length; i++) {
      _shader.setFloat(i + 2, values[i]);
    }
    _layer.layer ??= BackdropFilterLayer();
    final refraction = ui.ImageFilter.shader(_shader);
    // Native image filters inherit the layer's device transform themselves.
    final sigma = _settings.blurSigma;
    // Blur the input before bending it. Blurring the refracted result erases
    // the source library's narrow rim and its nested selection lens.
    _layer.layer!.filter = sigma == 0
        ? refraction
        : ui.ImageFilter.compose(
            outer: refraction,
            inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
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
