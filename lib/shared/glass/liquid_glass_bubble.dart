import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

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
    if (highContrast || widget.refraction <= 0) return widget.child;
    final shader = _shader;
    return LayoutBuilder(
      builder: (context, constraints) => ClipRRect(
        borderRadius: BorderRadius.circular(
          constraints.biggest.shortestSide / 2,
        ),
        child: shader != null && ui.ImageFilter.isShaderFilterSupported
            ? _BubbleFilter(
                shader: shader,
                pixelRatio: widget.pixelRatio,
                lift: widget.lift,
                motion: widget.motion,
                refraction: widget.refraction,
                child: widget.child,
              )
            : widget.child,
      ),
    );
  }
}

class _BubbleFilter extends SingleChildRenderObjectWidget {
  const _BubbleFilter({
    required this.shader,
    required this.pixelRatio,
    required this.lift,
    required this.motion,
    required this.refraction,
    required super.child,
  });

  final ui.FragmentShader shader;
  final double pixelRatio;
  final double lift;
  final double motion;
  final double refraction;

  @override
  RenderLiquidGlassBubbleBackdrop createRenderObject(BuildContext context) =>
      RenderLiquidGlassBubbleBackdrop(
        shader,
        pixelRatio,
        lift,
        motion,
        refraction,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLiquidGlassBubbleBackdrop renderObject,
  ) => renderObject.update(shader, pixelRatio, lift, motion, refraction);
}

class RenderLiquidGlassBubbleBackdrop extends RenderProxyBox {
  RenderLiquidGlassBubbleBackdrop(
    this._shader,
    this._pixelRatio,
    this._lift,
    this._motion, [
    this._refraction = 0,
  ]);

  ui.FragmentShader _shader;
  double _pixelRatio;
  double _lift;
  double _motion;
  double _refraction;
  final _layer = LayerHandle<BackdropFilterLayer>();

  void update(
    ui.FragmentShader shader,
    double pixelRatio,
    double lift,
    double motion, [
    double refraction = 0,
  ]) {
    if (_shader == shader &&
        _pixelRatio == pixelRatio &&
        _lift == lift &&
        _motion == motion &&
        _refraction == refraction) {
      return;
    }
    _shader = shader;
    _pixelRatio = pixelRatio;
    _lift = lift;
    _motion = motion;
    _refraction = refraction;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    final origin = localToGlobal(Offset.zero) * _pixelRatio;
    // Engine-owned texture dimensions occupy floats 0..1 and sampler 0.
    final values = <double>[
      origin.dx,
      origin.dy,
      size.width * _pixelRatio,
      size.height * _pixelRatio,
      _pixelRatio,
      _lift.clamp(0.0, 1.0),
      _motion.clamp(-1.0, 1.0),
      _refraction.clamp(0.0, 1.0),
    ];
    for (var index = 0; index < values.length; index++) {
      _shader.setFloat(index + 2, values[index]);
    }
    _layer.layer ??= BackdropFilterLayer();
    _layer.layer!.filter = ui.ImageFilter.shader(_shader);
    _layer.layer!.blendMode = BlendMode.srcOver;
    context.pushLayer(_layer.layer!, super.paint, offset);
  }

  @override
  void dispose() {
    _layer.layer = null;
    super.dispose();
  }
}
