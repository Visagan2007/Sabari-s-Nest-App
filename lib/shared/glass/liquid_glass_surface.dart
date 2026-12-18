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

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.save();
    // An ordinary box shadow also paints under its translucent child, where
    // BackdropFilter would sample it as part of the scene and muddy the glass.
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(80))
        ..addRRect(shape),
    );
    for (final shadow in [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.46 : 0.20),
        blurRadius: 26,
        spreadRadius: -3,
        offset: const Offset(0, 10),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.12),
        blurRadius: 4,
        spreadRadius: -1,
        offset: const Offset(0, 3),
      ),
    ]) {
      canvas.drawRRect(
        shape.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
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

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    if (highContrast) {
      canvas.drawRRect(
        shape,
        Paint()..color = isDark ? const Color(0xFF101012) : Colors.white,
      );
      return;
    }

    // Smoke the sampled scene in dark mode instead of washing it with silver.
    // The translucent black tint keeps backdrop detail without a luminous bar.
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [
                  Color(0x6606080A),
                  Color(0x8007090B),
                  Color(0x94030506),
                  Color(0x85050709),
                ]
              : const [
                  Color(0x3DFFFFFF),
                  Color(0x30D3D8E0),
                  Color(0x2B858E9B),
                  Color(0x3DA6ADB6),
                ],
          stops: const [0, 0.25, 0.65, 1],
        ).createShader(rect),
    );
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

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = (Offset.zero & size).deflate(0.8);
    final shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height / 2),
    );
    if (highContrast) {
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = isDark ? AppPalette.dark.ink700 : AppPalette.light.ink700,
      );
      return;
    }

    // A broad rounded bead carries the soft reflections. Its clear center
    // keeps the page and navigation content visible through the material.
    final inner = shape.deflate(4.0);
    final bead = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(shape)
      ..addRRect(inner);
    canvas.drawPath(
      bead,
      Paint()
        ..shader = LinearGradient(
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
        ).createShader(rect),
    );

    // Narrow alternating light and shade make the soft bead read as glass
    // thickness rather than a painted outline.
    _stroke(
      canvas,
      shape,
      1.35,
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
      ),
      rect,
    );
    _stroke(
      canvas,
      shape.deflate(2.3),
      0.7,
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: isDark ? 0.18 : 0.10),
          Colors.transparent,
          Colors.black.withValues(alpha: isDark ? 0.24 : 0.15),
        ],
        stops: const [0, 0.35, 1],
      ),
      rect,
    );
    _stroke(
      canvas,
      shape.deflate(4.8),
      0.75,
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.085 : 0.50),
          Colors.white.withValues(alpha: isDark ? 0.012 : 0.025),
          Colors.white.withValues(alpha: isDark ? 0.05 : 0.34),
        ],
        stops: const [0, 0.52, 1],
      ),
      rect,
    );

    if (press > 0) {
      // The touch reflection stays in the rim, away from text and icons.
      canvas.save();
      canvas.clipPath(bead);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(
                alpha: (isDark ? 0.12 : 0.30) * press.clamp(0.0, 1.0),
              ),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: touch, radius: 100)),
      );
      canvas.restore();
    }
  }

  void _stroke(
    Canvas canvas,
    RRect shape,
    double width,
    Gradient gradient,
    Rect bounds,
  ) {
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = gradient.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassBevelPainter oldDelegate) =>
      isDark != oldDelegate.isDark ||
      highContrast != oldDelegate.highContrast ||
      touch != oldDelegate.touch ||
      press != oldDelegate.press;
}
