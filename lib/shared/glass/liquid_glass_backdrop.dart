import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'liquid_glass_settings.dart';

/// One outward water wave, measured in the navbar's local logical pixels.
@immutable
class LiquidGlassRipple {
  const LiquidGlassRipple({
    required this.origin,
    required this.progress,
    this.strength = 1,
  }) : assert(progress >= 0 && progress <= 1),
       assert(strength >= 0 && strength <= 1);

  final Offset origin;
  final double progress;
  final double strength;
}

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
    this.drag = 0,
    this.selectionLens = true,
    this.ripples = const [],
    this.settings = const LiquidGlassSettings(),
    required super.child,
  });

  final ui.FragmentShader shader;
  final double pixelRatio;
  final double lensFraction;
  final int destinationCount;
  final Offset touch;
  final double press;
  final double drag;
  final bool selectionLens;
  final List<LiquidGlassRipple> ripples;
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
        drag,
        ripples,
        selectionLens,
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
      drag: drag,
      ripples: ripples,
      selectionLens: selectionLens,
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
    this._settings, [
    this._drag = 0,
    this._ripples = const [],
    this._selectionLens = true,
  ]);

  ui.FragmentShader _shader;
  double _pixelRatio;
  double _fraction;
  int _count;
  Offset _touch;
  double _press;
  double _drag;
  bool _selectionLens;
  List<LiquidGlassRipple> _ripples;
  LiquidGlassSettings _settings;
  final _layer = LayerHandle<BackdropFilterLayer>();

  void update(
    ui.FragmentShader shader,
    double pixelRatio,
    double fraction,
    int count,
    Offset touch,
    double press,
    LiquidGlassSettings settings, {
    double drag = 0,
    List<LiquidGlassRipple> ripples = const [],
    bool selectionLens = true,
  }) {
    _shader = shader;
    _pixelRatio = pixelRatio;
    _fraction = fraction;
    _count = count;
    _touch = touch;
    _press = press;
    _drag = drag;
    _ripples = ripples;
    _selectionLens = selectionLens;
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
    final drag = _drag.clamp(0.0, 1.0);
    // Match the visible selection pill's press and drag deformation.
    final lensWidth =
        (lane - 2 * _pixelRatio) * (1 + _press * 0.025 + drag * 0.22);
    final lensHeight =
        (height - 18 * _pixelRatio) * (1 - _press * 0.025 + drag * 0.24);
    // The first two floats and sampler zero belong to the rendering engine.
    final values = [
      origin.dx,
      origin.dy,
      width,
      height,
      _pixelRatio,
      inset + lane * (_count - 1) * _fraction + (lane - lensWidth) / 2,
      (height - lensHeight) / 2,
      _selectionLens ? lensWidth : 0.0,
      _selectionLens ? lensHeight : 0.0,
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
      // Appended at float index 22, after the existing refraction uniforms.
      drag,
    ];
    final firstRipple = _ripples.length > 3 ? _ripples.length - 3 : 0;
    for (var slot = 0; slot < 3; slot++) {
      final index = firstRipple + slot;
      final ripple = index < _ripples.length ? _ripples[index] : null;
      // Three vec4 slots occupy float indices 23..34. Unused strengths are zero.
      values.addAll([
        (ripple?.origin.dx ?? 0) * _pixelRatio,
        (ripple?.origin.dy ?? 0) * _pixelRatio,
        ripple?.progress.clamp(0.0, 1.0) ?? 0,
        ripple?.strength.clamp(0.0, 1.0) ?? 0,
      ]);
    }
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
