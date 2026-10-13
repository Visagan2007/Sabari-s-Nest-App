import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../main.dart';
import 'liquid_glass_backdrop.dart';

class LiquidGlassDestination {
  const LiquidGlassDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class LiquidGlassNavigationBar extends StatefulWidget {
  const LiquidGlassNavigationBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.destinations,
  }) : assert(destinations.length >= 2),
       assert(currentIndex >= 0 && currentIndex < destinations.length);

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<LiquidGlassDestination> destinations;

  @override
  State<LiquidGlassNavigationBar> createState() =>
      _LiquidGlassNavigationBarState();
}

class _LiquidGlassNavigationBarState extends State<LiquidGlassNavigationBar>
    with TickerProviderStateMixin {
  static Future<ui.FragmentProgram>? _program;
  late final AnimationController _selection = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
    value: 1,
  );
  late final AnimationController _pressure = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 260),
  );
  late Animation<double> _position;
  ui.FragmentShader? _shader;
  Offset _touch = const Offset(180, 34);
  bool _reduceMotion = false;

  double get _target => widget.currentIndex / (widget.destinations.length - 1);

  @override
  void initState() {
    super.initState();
    _position = AlwaysStoppedAnimation(_target);
    if (ui.ImageFilter.isShaderFilterSupported) _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program = await (_program ??= ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      ));
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error) {
      debugPrint('Liquid Glass shader unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) {
      _selection.value = 1;
      _pressure.value = 0;
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassNavigationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.destinations.length != widget.destinations.length) {
      _position = Tween<double>(begin: _position.value, end: _target)
          .chain(CurveTween(curve: const Cubic(0.22, 1, 0.36, 1)))
          .animate(_selection);
      if (_reduceMotion) {
        _selection.value = 1;
      } else {
        _selection.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _selection.dispose();
    _pressure.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: isBlackAndWhiteTheme,
    builder: (context, isDark, _) {
      final highContrast = MediaQuery.highContrastOf(context);
      final accent = isDark ? ThemeColors.mint500 : ThemeColors.brand700;
      final height = math.max(
        68.0,
        44 + MediaQuery.textScalerOf(context).scale(11) * 1.2,
      );
      final radius = BorderRadius.circular(height / 2);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.45 : 0.12,
                      ),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: Listener(
                    onPointerDown: (event) {
                      setState(() => _touch = event.localPosition);
                      if (!_reduceMotion) _pressure.forward();
                    },
                    onPointerMove: (event) =>
                        setState(() => _touch = event.localPosition),
                    onPointerUp: (_) => _pressure.reverse(),
                    onPointerCancel: (_) => _pressure.reverse(),
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_selection, _pressure]),
                      builder: (context, _) {
                        final fraction = _position.value;
                        final rtl =
                            Directionality.of(context) == TextDirection.rtl;
                        final content = CustomPaint(
                          foregroundPainter: _GlassLightPainter(
                            isDark: isDark,
                            highContrast: highContrast,
                            touch: _touch,
                            press: _pressure.value,
                          ),
                          child: Container(
                            height: height,
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              color: highContrast
                                  ? (isDark
                                        ? const Color(0xFF101012)
                                        : Colors.white)
                                  : null,
                              gradient: highContrast
                                  ? null
                                  : LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: isDark
                                          ? [
                                              Colors.white.withValues(
                                                alpha: 0.075,
                                              ),
                                              Colors.black.withValues(
                                                alpha: 0.24,
                                              ),
                                            ]
                                          : [
                                              Colors.white.withValues(
                                                alpha: 0.72,
                                              ),
                                              Colors.white.withValues(
                                                alpha: 0.43,
                                              ),
                                            ],
                                    ),
                            ),
                            padding: const EdgeInsets.all(5),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                IgnorePointer(
                                  child: Align(
                                    key: const ValueKey(
                                      'liquid-glass-selection',
                                    ),
                                    alignment: AlignmentDirectional(
                                      -1 + 2 * fraction,
                                      0,
                                    ),
                                    child: FractionallySizedBox(
                                      widthFactor:
                                          1 / widget.destinations.length,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 1,
                                        ),
                                        child: Transform.scale(
                                          scaleX: 1 + _pressure.value * 0.025,
                                          scaleY: 1 - _pressure.value * 0.025,
                                          child: Container(
                                            height: height - 18,
                                            decoration: BoxDecoration(
                                              borderRadius: radius,
                                              color: highContrast
                                                  ? accent.withValues(
                                                      alpha: isDark
                                                          ? 0.18
                                                          : 0.12,
                                                    )
                                                  : Colors.white.withValues(
                                                      alpha: isDark
                                                          ? 0.10
                                                          : 0.40,
                                                    ),
                                              border: highContrast
                                                  ? Border.all(
                                                      color: accent,
                                                      width: 1.5,
                                                    )
                                                  : null,
                                              gradient: highContrast
                                                  ? null
                                                  : LinearGradient(
                                                      begin: Alignment.topLeft,
                                                      end:
                                                          Alignment.bottomRight,
                                                      colors: [
                                                        Colors.white.withValues(
                                                          alpha: isDark
                                                              ? 0.18
                                                              : 0.68,
                                                        ),
                                                        Colors.white.withValues(
                                                          alpha: isDark
                                                              ? 0.11
                                                              : 0.32,
                                                        ),
                                                      ],
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (
                                      var index = 0;
                                      index < widget.destinations.length;
                                      index++
                                    )
                                      Expanded(
                                        child: _GlassTab(
                                          key: ValueKey(
                                            'liquid-glass-tab-$index',
                                          ),
                                          destination:
                                              widget.destinations[index],
                                          selected:
                                              widget.currentIndex == index,
                                          accent: accent,
                                          reduceMotion: _reduceMotion,
                                          onTap: () => widget.onTap(index),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                        if (highContrast) return content;
                        if (_shader != null &&
                            ui.ImageFilter.isShaderFilterSupported) {
                          return LiquidGlassBackdrop(
                            shader: _shader!,
                            pixelRatio: MediaQuery.devicePixelRatioOf(context),
                            lensFraction: rtl ? 1 - fraction : fraction,
                            destinationCount: widget.destinations.length,
                            touch: _touch,
                            press: _pressure.value,
                            child: content,
                          );
                        }
                        return BackdropFilter(
                          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: content,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _GlassLightPainter extends CustomPainter {
  const _GlassLightPainter({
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
    final rect = (Offset.zero & size).deflate(0.5);
    final shape = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height / 2),
    );
    final colors = highContrast
        ? [ThemeColors.ink700, ThemeColors.ink700]
        : [
            Colors.white.withValues(
              alpha: (isDark ? 0.26 : 0.90) + press * 0.08,
            ),
            Colors.white.withValues(alpha: isDark ? 0.06 : 0.16),
            Colors.white.withValues(alpha: isDark ? 0.12 : 0.56),
          ];
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highContrast ? 1.5 : 0.8
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
          stops: highContrast ? null : const [0, 0.55, 1],
        ).createShader(rect),
    );
    if (highContrast) return;
    final innerRect = rect.deflate(1.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, Radius.circular(innerRect.height / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: isDark ? 0.06 : 0.22),
            Colors.transparent,
          ],
        ).createShader(rect),
    );
    if (press > 0) {
      canvas.save();
      canvas.clipRRect(shape);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: 0.11 * press),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: touch, radius: 95)),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _GlassLightPainter oldDelegate) =>
      isDark != oldDelegate.isDark ||
      highContrast != oldDelegate.highContrast ||
      touch != oldDelegate.touch ||
      press != oldDelegate.press;
}

class _GlassTab extends StatefulWidget {
  const _GlassTab({
    super.key,
    required this.destination,
    required this.selected,
    required this.accent,
    required this.reduceMotion,
    required this.onTap,
  });
  final LiquidGlassDestination destination;
  final bool selected;
  final Color accent;
  final bool reduceMotion;
  final VoidCallback onTap;
  @override
  State<_GlassTab> createState() => _GlassTabState();
}

class _GlassTabState extends State<_GlassTab> {
  bool _focused = false;
  bool _pressed = false;
  @override
  Widget build(BuildContext context) {
    final color = widget.selected
        ? widget.accent
        : (ThemeColors.isDark
              ? const Color(0xFFE5E5EA)
              : const Color(0xFF3A3A3C));
    return Semantics(
      label: widget.destination.label,
      button: true,
      selected: widget.selected,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: widget.destination.label,
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onFocusChange: (value) => setState(() => _focused = value),
            onHighlightChanged: (value) => setState(() => _pressed = value),
            borderRadius: BorderRadius.circular(28),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            focusColor: Colors.transparent,
            hoverColor: Colors.white.withValues(alpha: 0.06),
            child: Container(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: _focused ? widget.accent : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: AnimatedScale(
                scale: _pressed ? 0.95 : 1,
                duration: widget.reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      widget.selected
                          ? widget.destination.selectedIcon
                          : widget.destination.icon,
                      size: 22,
                      color: color,
                    ),
                    const SizedBox(height: 3),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        widget.destination.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          height: 1.2,
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
