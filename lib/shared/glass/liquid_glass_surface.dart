import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

class LiquidGlassSelectionLens extends StatelessWidget {
  const LiquidGlassSelectionLens({
    super.key,
    required this.height,
    required this.isDark,
    required this.highContrast,
    required this.accent,
    required this.drag,
    required this.frosted,
  });

  final double height;
  final bool isDark;
  final bool highContrast;
  final Color accent;
  final double drag;
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height / 2);
    final lift = drag.clamp(0.0, 1.0);
    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: highContrast
            ? accent.withValues(alpha: isDark ? 0.18 : 0.12)
            : null,
        border: Border.all(
          color: highContrast
              ? accent
              : Colors.white.withValues(
                  alpha: frosted
                      ? (isDark ? 0.14 : 0.24) * (1 - lift * 0.5)
                      : (isDark ? 0.08 : 0.10) * (1 - lift),
                ),
          width: highContrast ? 1.5 : (frosted ? 0.8 : 0.45),
        ),
        gradient: highContrast
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(
                    alpha: frosted
                        ? (isDark ? 0.08 : 0.12) + lift * 0.02
                        : (isDark ? 0.055 : 0.075) + lift * 0.015,
                  ),
                  Colors.transparent,
                  Colors.black.withValues(alpha: isDark ? 0.025 : 0.012),
                  Colors.white.withValues(
                    alpha: frosted
                        ? (isDark ? 0.04 : 0.06) + lift * 0.01
                        : (isDark ? 0.025 : 0.035) + lift * 0.008,
                  ),
                ],
                stops: const [0, 0.30, 0.72, 1],
              ),
      ),
    );
  }
}

/// Casts the floating shadow outside the glass so it cannot tint the backdrop.
class LiquidGlassShadowPainter extends CustomPainter {
  const LiquidGlassShadowPainter({required this.isDark});

  final bool isDark;

  static final List<({Offset offset, double spreadRadius, Paint paint})>
  _darkShadows = _buildShadowSpecs(isDark: true);
  static final List<({Offset offset, double spreadRadius, Paint paint})>
  _lightShadows = _buildShadowSpecs(isDark: false);

  static Size? _cachedSize;
  static RRect? _cachedShape;
  static Path? _cachedClipPath;

  static List<({Offset offset, double spreadRadius, Paint paint})>
  _buildShadowSpecs({required bool isDark}) {
    final outer = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.46 : 0.20),
      blurRadius: 26,
      spreadRadius: -3,
      offset: const Offset(0, 10),
    );
    final inner = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.12),
      blurRadius: 4,
      spreadRadius: -1,
      offset: const Offset(0, 3),
    );
    return [
      (
        offset: outer.offset,
        spreadRadius: outer.spreadRadius,
        paint: outer.toPaint(),
      ),
      (
        offset: inner.offset,
        spreadRadius: inner.spreadRadius,
        paint: inner.toPaint(),
      ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (_cachedSize != size ||
        _cachedShape == null ||
        _cachedClipPath == null) {
      final rect = Offset.zero & size;
      final shape = RRect.fromRectAndRadius(
        rect,
        Radius.circular(size.height / 2),
      );
      _cachedSize = size;
      _cachedShape = shape;
      _cachedClipPath = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(80))
        ..addRRect(shape);
    }
    final shape = _cachedShape!;
    canvas.save();
    // An ordinary box shadow also paints under its translucent child, where
    // BackdropFilter would sample it as part of the scene and muddy the glass.
    canvas.clipPath(_cachedClipPath!);
    for (final shadow in isDark ? _darkShadows : _lightShadows) {
      canvas.drawRRect(
        shape.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LiquidGlassShadowPainter oldDelegate) =>
      isDark != oldDelegate.isDark;
}

/// The neutral tint and rounded reflections over a live glass backdrop.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.isDark,
    required this.highContrast,
    required this.touch,
    required this.press,
    required this.child,
  });

  final bool isDark;
  final bool highContrast;
  final Offset touch;
  final double press;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _GlassBodyPainter(isDark: isDark, highContrast: highContrast),
    foregroundPainter: _GlassBevelPainter(
      isDark: isDark,
      highContrast: highContrast,
      touch: touch,
      press: press,
    ),
    child: child,
  );
}

class _GlassBodyPainter extends CustomPainter {
  const _GlassBodyPainter({required this.isDark, required this.highContrast});

  final bool isDark;
  final bool highContrast;

  static final Paint _hcPaint = Paint();
  static final Paint _paint = Paint();
  static const LinearGradient _darkGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x6606080A),
      Color(0x8007090B),
      Color(0x94030506),
      Color(0x85050709),
    ],
    stops: [0, 0.25, 0.65, 1],
  );
  static const LinearGradient _lightGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x3DFFFFFF),
      Color(0x30D3D8E0),
      Color(0x2B858E9B),
      Color(0x3DA6ADB6),
    ],
    stops: [0, 0.25, 0.65, 1],
  );

  static Size? _cachedSize;
  static bool? _cachedIsDark;
  static RRect? _cachedShape;
  static ui.Shader? _cachedShader;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (_cachedSize != size || _cachedShape == null) {
      _cachedSize = size;
      _cachedShape = RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.height / 2),
      );
      _cachedShader = null;
    }
    final shape = _cachedShape!;
    if (highContrast) {
      _hcPaint.color = isDark ? const Color(0xFF101012) : Colors.white;
      canvas.drawRRect(shape, _hcPaint);
      return;
    }

    if (_cachedIsDark != isDark || _cachedShader == null) {
      _cachedIsDark = isDark;
      _cachedShader = (isDark ? _darkGradient : _lightGradient).createShader(
        Offset.zero & size,
      );
    }
    // Smoke the sampled scene in dark mode instead of washing it with silver.
    // The translucent black tint keeps backdrop detail without a luminous bar.
    _paint.shader = _cachedShader;
    canvas.drawRRect(shape, _paint);
  }

  @override
  bool shouldRepaint(covariant _GlassBodyPainter oldDelegate) =>
      isDark != oldDelegate.isDark || highContrast != oldDelegate.highContrast;
}

class _GlassBevelPainter extends CustomPainter {
  const _GlassBevelPainter({
    required this.isDark,
    required this.highContrast,
    required this.touch,
    required this.press,
  });

  final bool isDark;
  final bool highContrast;
  final Offset touch;
  final double press;

  static final Paint _hcBorderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  static final Paint _beadPaint = Paint();
  static final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  static final Paint _pressPaint = Paint();

  static final LinearGradient _beadDark = _buildBeadGradient(isDark: true);
  static final LinearGradient _beadLight = _buildBeadGradient(isDark: false);
  static final LinearGradient _outerDark = _buildOuterGradient(isDark: true);
  static final LinearGradient _outerLight = _buildOuterGradient(isDark: false);
  static final LinearGradient _midDark = _buildMidGradient(isDark: true);
  static final LinearGradient _midLight = _buildMidGradient(isDark: false);
  static final LinearGradient _innerDark = _buildInnerGradient(isDark: true);
  static final LinearGradient _innerLight = _buildInnerGradient(isDark: false);

  static Size? _cachedSize;
  static Rect? _cachedRect;
  static RRect? _cachedShape;
  static RRect? _cachedMidShape;
  static RRect? _cachedInnerShape;
  static Path? _cachedBeadPath;

  static Size? _cachedShaderSize;
  static bool? _cachedShaderIsDark;
  static ui.Shader? _beadShader;
  static ui.Shader? _outerShader;
  static ui.Shader? _midShader;
  static ui.Shader? _innerShader;

  static LinearGradient _buildBeadGradient({required bool isDark}) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.14 : 0.62),
          Colors.white.withValues(alpha: isDark ? 0.035 : 0.20),
          Colors.white.withValues(alpha: isDark ? 0.008 : 0.015),
          Colors.black.withValues(alpha: isDark ? 0.22 : 0.10),
          Colors.white.withValues(alpha: isDark ? 0.07 : 0.45),
        ],
        stops: const [0, 0.12, 0.44, 0.76, 1],
      );

  static LinearGradient _buildOuterGradient({required bool isDark}) =>
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.30 : 0.96),
          Colors.white.withValues(alpha: isDark ? 0.075 : 0.40),
          Colors.white.withValues(alpha: isDark ? 0.02 : 0.10),
          Colors.white.withValues(alpha: isDark ? 0.17 : 0.76),
        ],
        stops: const [0, 0.22, 0.57, 1],
      );

  static LinearGradient _buildMidGradient({required bool isDark}) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: isDark ? 0.18 : 0.10),
          Colors.transparent,
          Colors.black.withValues(alpha: isDark ? 0.24 : 0.15),
        ],
        stops: const [0, 0.35, 1],
      );

  static LinearGradient _buildInnerGradient({required bool isDark}) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.085 : 0.50),
          Colors.white.withValues(alpha: isDark ? 0.012 : 0.025),
          Colors.white.withValues(alpha: isDark ? 0.05 : 0.34),
        ],
        stops: const [0, 0.52, 1],
      );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (_cachedSize != size || _cachedShape == null) {
      final rect = (Offset.zero & size).deflate(0.8);
      final shape = RRect.fromRectAndRadius(
        rect,
        Radius.circular(rect.height / 2),
      );
      final inner = shape.deflate(4.0);
      _cachedSize = size;
      _cachedRect = rect;
      _cachedShape = shape;
      _cachedMidShape = shape.deflate(2.3);
      _cachedInnerShape = shape.deflate(4.8);
      _cachedBeadPath = Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(shape)
        ..addRRect(inner);
    }
    final rect = _cachedRect!;
    final shape = _cachedShape!;
    if (highContrast) {
      _hcBorderPaint.color = isDark
          ? AppPalette.dark.ink700
          : AppPalette.light.ink700;
      canvas.drawRRect(shape, _hcBorderPaint);
      return;
    }

    if (_cachedShaderSize != size ||
        _cachedShaderIsDark != isDark ||
        _beadShader == null) {
      _cachedShaderSize = size;
      _cachedShaderIsDark = isDark;
      _beadShader = (isDark ? _beadDark : _beadLight).createShader(rect);
      _outerShader = (isDark ? _outerDark : _outerLight).createShader(rect);
      _midShader = (isDark ? _midDark : _midLight).createShader(rect);
      _innerShader = (isDark ? _innerDark : _innerLight).createShader(rect);
    }

    // A broad rounded bead carries the soft reflections. Its clear center
    // keeps the page and navigation content visible through the material.
    final bead = _cachedBeadPath!;
    _beadPaint.shader = _beadShader;
    canvas.drawPath(bead, _beadPaint);

    // Narrow alternating light and shade make the soft bead read as glass
    // thickness rather than a painted outline.
    _stroke(canvas, shape, 1.35, _outerShader!);
    _stroke(canvas, _cachedMidShape!, 0.7, _midShader!);
    _stroke(canvas, _cachedInnerShape!, 0.75, _innerShader!);

    if (press > 0) {
      // The touch reflection stays in the rim, away from text and icons.
      canvas.save();
      canvas.clipPath(bead);
      _pressPaint.shader = RadialGradient(
        colors: [
          Colors.white.withValues(
            alpha: (isDark ? 0.12 : 0.30) * press.clamp(0.0, 1.0),
          ),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: touch, radius: 100));
      canvas.drawRect(rect, _pressPaint);
      canvas.restore();
    }
  }

  void _stroke(Canvas canvas, RRect shape, double width, ui.Shader shader) {
    _strokePaint
      ..strokeWidth = width
      ..shader = shader;
    canvas.drawRRect(shape, _strokePaint);
  }

  @override
  bool shouldRepaint(covariant _GlassBevelPainter oldDelegate) =>
      isDark != oldDelegate.isDark ||
      highContrast != oldDelegate.highContrast ||
      touch != oldDelegate.touch ||
      press != oldDelegate.press;
}
