import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Refracts a narrow inner rim while the selection pill is being dragged.
/// Already painted content stays fixed outside the pill and in its center.
class LiquidGlassBubbleBackdrop extends StatefulWidget {
  const LiquidGlassBubbleBackdrop({
    super.key,
    required this.pixelRatio,
    required this.lift,
    required this.motion,
    this.refraction = 0,
    required this.child,
  }) : assert(pixelRatio > 0);

  final double pixelRatio;
  final double lift;
  final double motion;
  final double refraction;
  final Widget child;

  @override
  State<LiquidGlassBubbleBackdrop> createState() =>
      _LiquidGlassBubbleBackdropState();
}

class _LiquidGlassBubbleBackdropState extends State<LiquidGlassBubbleBackdrop> {
  static ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    if (ui.ImageFilter.isShaderFilterSupported) _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program =
          _program ??
          await ui.FragmentProgram.fromAsset(
            'shaders/liquid_glass_bubble.frag',
          );
      _program = program;
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Liquid Glass bubble shader unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.maybeOf(context)?.highContrast ?? false;
    final active = !highContrast && widget.refraction > 0;
    final shader = ui.ImageFilter.isShaderFilterSupported ? _shader : null;
    return ClipRRect(
      clipper: const _CapsuleClipper(),
      clipBehavior: active ? Clip.antiAlias : Clip.none,
      child: _BubbleFilter(
        shader: shader,
        pixelRatio: widget.pixelRatio,
        lift: widget.lift,
        motion: widget.motion,
        refraction: widget.refraction,
        active: active,
        child: widget.child,
      ),
    );
  }
}

class _CapsuleClipper extends CustomClipper<RRect> {
  const _CapsuleClipper();

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(
    Offset.zero & size,
    Radius.circular(size.shortestSide / 2),
  );

  @override
  bool shouldReclip(covariant _CapsuleClipper oldClipper) => false;
}

class _BubbleFilter extends SingleChildRenderObjectWidget {
  const _BubbleFilter({
    required this.shader,
    required this.pixelRatio,
    required this.lift,
    required this.motion,
    required this.refraction,
    required this.active,
    required super.child,
  });

  final ui.FragmentShader? shader;
  final double pixelRatio;
  final double lift;
  final double motion;
  final double refraction;
  final bool active;

  @override
  RenderLiquidGlassBubbleBackdrop createRenderObject(BuildContext context) =>
      RenderLiquidGlassBubbleBackdrop(
        shader,
        pixelRatio,
        lift,
        motion,
        refraction,
        active,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLiquidGlassBubbleBackdrop renderObject,
  ) =>
      renderObject.update(shader, pixelRatio, lift, motion, refraction, active);
}

class RenderLiquidGlassBubbleBackdrop extends RenderProxyBox {
  RenderLiquidGlassBubbleBackdrop(
    this._shader,
    this._pixelRatio,
    this._lift,
    this._motion, [
    this._refraction = 0,
    this._active = true,
  ]) : assert(_pixelRatio > 0);

  ui.FragmentShader? _shader;
  double _pixelRatio;
  double _lift;
  double _motion;
  double _refraction;
  bool _active;
  final _layer = LayerHandle<BackdropFilterLayer>();
  Matrix4? _lastTransform;
  ui.ImageFilter? _cachedBlurFilter;
  double? _cachedBlurSigma;

  void update(
    ui.FragmentShader? shader,
    double pixelRatio,
    double lift,
    double motion, [
    double refraction = 0,
    bool active = true,
  ]) {
    assert(pixelRatio > 0);
    final transform = attached && hasSize ? getTransformTo(null) : null;
    final transformChanged = transform != null && transform != _lastTransform;
    if (_shader == shader &&
        _pixelRatio == pixelRatio &&
        _lift == lift &&
        _motion == motion &&
        _refraction == refraction &&
        _active == active &&
        !transformChanged) {
      return;
    }
    if (_active != active || _refraction != refraction) {
      if (!active) {
        _cachedBlurFilter = null;
        _cachedBlurSigma = null;
      }
    }
    final needsCompositingUpdate = _active != active;
    _shader = shader;
    _pixelRatio = pixelRatio;
    _lift = lift;
    _motion = motion;
    _refraction = refraction;
    _active = active;
    if (transform != null) _lastTransform = transform;
    if (needsCompositingUpdate) markNeedsCompositingBitsUpdate();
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

  @override
  bool get alwaysNeedsCompositing => _active && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    if (!_active || _refraction <= 0) {
      _layer.layer = null;
      super.paint(context, offset);
      return;
    }
    final transform = getTransformTo(null);
    _lastTransform = transform;
    final bounds = computePhysicalBounds(transform);
    if (bounds.width <= 0 || bounds.height <= 0) {
      _layer.layer = null;
      super.paint(context, offset);
      return;
    }

    _layer.layer ??= BackdropFilterLayer();
    final shader = _shader;
    if (shader != null && ui.ImageFilter.isShaderFilterSupported) {
      // Engine-owned texture dimensions occupy floats 0..1 and sampler 0.
      shader
        ..setFloat(2, bounds.left)
        ..setFloat(3, bounds.top)
        ..setFloat(4, bounds.width)
        ..setFloat(5, bounds.height)
        ..setFloat(6, _pixelRatio)
        ..setFloat(7, _lift.clamp(0.0, 1.0))
        ..setFloat(8, _motion.clamp(-1.0, 1.0))
        ..setFloat(9, _refraction.clamp(0.0, 1.0));
      _layer.layer!.filter = ui.ImageFilter.shader(shader);
    } else {
      final sigma = 1.6 * _refraction.clamp(0.0, 1.0);
      if (_cachedBlurFilter == null || _cachedBlurSigma != sigma) {
        _cachedBlurSigma = sigma;
        _cachedBlurFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
      }
      _layer.layer!.filter = _cachedBlurFilter!;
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
