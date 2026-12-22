import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LiquidGlassRipple &&
        other.origin == origin &&
        other.progress == progress &&
        other.strength == strength;
  }

  @override
  int get hashCode => Object.hash(origin, progress, strength);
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
  }) : assert(pixelRatio > 0),
       assert(destinationCount >= 1);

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
    List<LiquidGlassRipple> ripples = const [],
    this._selectionLens = true,
  ]) : assert(_pixelRatio > 0),
       assert(_count >= 1),
       _ripples = ripples.isEmpty
           ? const []
           : List<LiquidGlassRipple>.unmodifiable(ripples);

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
  Matrix4? _lastTransform;
  ui.ImageFilter? _cachedBlurFilter;
  double? _cachedBlurSigma;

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
    assert(pixelRatio > 0);
    assert(count >= 1);
    final propsEqual =
        _shader == shader &&
        _pixelRatio == pixelRatio &&
        _fraction == fraction &&
        _count == count &&
        _touch == touch &&
        _press == press &&
        _drag == drag &&
        _selectionLens == selectionLens &&
        _settings == settings &&
        listEquals(_ripples, ripples);
    if (propsEqual) {
      final transform = attached && hasSize ? getTransformTo(null) : null;
      if (transform == null || transform == _lastTransform) {
        return;
      }
      _lastTransform = transform;
      markNeedsPaint();
      return;
    }
    if (_settings.blurSigma != settings.blurSigma) {
      _cachedBlurFilter = null;
      _cachedBlurSigma = null;
    }
    _shader = shader;
    _pixelRatio = pixelRatio;
    _fraction = fraction;
    _count = count;
    _touch = touch;
    _press = press;
    _drag = drag;
    _ripples = ripples.isEmpty
        ? const []
        : List<LiquidGlassRipple>.unmodifiable(ripples);
    _selectionLens = selectionLens;
    _settings = settings;
    markNeedsPaint();
  }

  @visibleForTesting
  Rect computePhysicalBounds([Matrix4? transform]) {
    final logicalBounds = MatrixUtils.transformRect(
      transform ?? getTransformTo(null),
      Offset.zero & size,
    );
    return Rect.fromLTRB(
      logicalBounds.left * _pixelRatio,
      logicalBounds.top * _pixelRatio,
      logicalBounds.right * _pixelRatio,
      logicalBounds.bottom * _pixelRatio,
    );
  }

  @visibleForTesting
  bool get hasBackdropLayer => _layer.layer != null;

  @visibleForTesting
  void seedBackdropLayerForTesting(BackdropFilterLayer layer) {
    _layer.layer = layer;
  }

  @visibleForTesting
  double applyShaderUniforms(
    Rect bounds, {
    void Function(int index, double value)? setFloat,
  }) {
    final writeFloat = setFloat ?? _shader.setFloat;
    final width = bounds.width;
    final height = bounds.height;
    final scaleRatio = size.height > 0 ? height / size.height : _pixelRatio;
    final inset = 5 * scaleRatio;
    final lane = (width - inset * 2) / _count;
    final drag = _drag.clamp(0.0, 1.0);
    // Match the visible selection pill's press and drag deformation.
    final lensWidth = math.max(
      0.0,
      (lane - 2 * scaleRatio) * (1 + _press * 0.025 + drag * 0.22),
    );
    final lensHeight = math.max(
      0.0,
      (height - 18 * scaleRatio) * (1 - _press * 0.025 + drag * 0.24),
    );
    final firstRipple = _ripples.length > 3 ? _ripples.length - 3 : 0;
    final ripple0 = firstRipple < _ripples.length
        ? _ripples[firstRipple]
        : null;
    final ripple1 = firstRipple + 1 < _ripples.length
        ? _ripples[firstRipple + 1]
        : null;
    final ripple2 = firstRipple + 2 < _ripples.length
        ? _ripples[firstRipple + 2]
        : null;

    // The first two floats and sampler zero belong to the rendering engine.
    writeFloat(2, bounds.left);
    writeFloat(3, bounds.top);
    writeFloat(4, width);
    writeFloat(5, height);
    writeFloat(6, scaleRatio);
    writeFloat(
      7,
      inset + lane * (_count - 1) * _fraction + (lane - lensWidth) / 2,
    );
    writeFloat(8, (height - lensHeight) / 2);
    writeFloat(9, _selectionLens ? lensWidth : 0.0);
    writeFloat(10, _selectionLens ? lensHeight : 0.0);
    writeFloat(11, _touch.dx * scaleRatio);
    writeFloat(12, _touch.dy * scaleRatio);
    writeFloat(13, _press);
    writeFloat(14, _settings.edgeIntensity);
    writeFloat(15, _settings.rimIntensity);
    writeFloat(16, _settings.baseIntensity);
    writeFloat(17, _settings.cornerBoost);
    writeFloat(18, _settings.edgeDistance);
    writeFloat(19, _settings.rimDistance);
    writeFloat(20, _settings.baseDistance);
    writeFloat(21, _settings.rippleEffect);
    // Appended at float index 22, after the existing refraction uniforms.
    writeFloat(22, drag);
    // Three vec4 slots occupy float indices 23..34. Unused strengths are zero.
    writeFloat(23, (ripple0?.origin.dx ?? 0) * scaleRatio);
    writeFloat(24, (ripple0?.origin.dy ?? 0) * scaleRatio);
    writeFloat(25, ripple0?.progress.clamp(0.0, 1.0) ?? 0);
    writeFloat(26, ripple0?.strength.clamp(0.0, 1.0) ?? 0);
    writeFloat(27, (ripple1?.origin.dx ?? 0) * scaleRatio);
    writeFloat(28, (ripple1?.origin.dy ?? 0) * scaleRatio);
    writeFloat(29, ripple1?.progress.clamp(0.0, 1.0) ?? 0);
    writeFloat(30, ripple1?.strength.clamp(0.0, 1.0) ?? 0);
    writeFloat(31, (ripple2?.origin.dx ?? 0) * scaleRatio);
    writeFloat(32, (ripple2?.origin.dy ?? 0) * scaleRatio);
    writeFloat(33, ripple2?.progress.clamp(0.0, 1.0) ?? 0);
    writeFloat(34, ripple2?.strength.clamp(0.0, 1.0) ?? 0);
    return scaleRatio;
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) {
      _layer.layer = null;
      return;
    }
    final transform = getTransformTo(null);
    _lastTransform = transform;
    final bounds = computePhysicalBounds(transform);
    if (bounds.width <= 0 || bounds.height <= 0) {
      _layer.layer = null;
      return;
    }
    assert(
      ui.ImageFilter.isShaderFilterSupported,
      'LiquidGlassBackdrop requires ImageFilter.shader support.',
    );

    applyShaderUniforms(bounds);

    _layer.layer ??= BackdropFilterLayer();
    final refraction = ui.ImageFilter.shader(_shader);
    // Native image filters inherit the layer's device transform themselves.
    final sigma = _settings.blurSigma;
    // Blur the input before bending it. Blurring the refracted result erases
    // the source library's narrow rim and its nested selection lens.
    if (sigma <= 0) {
      _layer.layer!.filter = refraction;
    } else {
      if (_cachedBlurFilter == null || _cachedBlurSigma != sigma) {
        _cachedBlurSigma = sigma;
        _cachedBlurFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
      }
      _layer.layer!.filter = ui.ImageFilter.compose(
        outer: refraction,
        inner: _cachedBlurFilter!,
      );
    }
    _layer.layer!.blendMode = BlendMode.srcOver;
    context.pushLayer(_layer.layer!, super.paint, offset);
  }

  @override
  void dispose() {
    _layer.layer = null;
    _cachedBlurFilter = null;
    _cachedBlurSigma = null;
    _lastTransform = null;
    super.dispose();
  }
}
