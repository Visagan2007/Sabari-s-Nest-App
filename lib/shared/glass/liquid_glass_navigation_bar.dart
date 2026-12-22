import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import 'liquid_glass_backdrop.dart';
import 'liquid_glass_bubble.dart';
import 'liquid_glass_settings.dart';
import 'liquid_glass_surface.dart';

export 'liquid_glass_settings.dart' show LiquidGlassSettings;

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
    this.onReselect,
    this.glass = const LiquidGlassSettings(),
  }) : assert(destinations.length >= 2),
       assert(currentIndex >= 0 && currentIndex < destinations.length);

  final int currentIndex;
  final ValueChanged<int> onTap;
  final VoidCallback? onReselect;
  final List<LiquidGlassDestination> destinations;
  final LiquidGlassSettings glass;

  @override
  State<LiquidGlassNavigationBar> createState() =>
      _LiquidGlassNavigationBarState();
}

class _LiquidGlassNavigationBarState extends State<LiquidGlassNavigationBar>
    with TickerProviderStateMixin {
  static ui.FragmentProgram? _program;
  late final AnimationController _selection = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );
  late final AnimationController _dragGlass = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final AnimationController _edgeRefraction = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 100),
    reverseDuration: const Duration(milliseconds: 160),
  );
  late final Listenable _barAnimation = Listenable.merge([
    _selection,
    _dragGlass,
    _edgeRefraction,
    _dragFraction,
  ]);
  late Animation<double> _position;
  ui.FragmentShader? _shader;
  ui.ImageFilter? _cachedBarBlurFilter;
  double? _cachedBarBlurSigma;
  ui.ImageFilter? _cachedPillBlurFilter;
  double? _cachedPillBlurSigma;
  bool _reduceMotion = false;
  final _gestureKey = GlobalKey();
  final Set<int> _downPointers = <int>{};
  int? _activePointer;
  bool _dragAllowed = false;
  final ValueNotifier<double?> _dragFraction = ValueNotifier<double?>(null);
  final ValueNotifier<int?> _dragIndex = ValueNotifier<int?>(null);
  TextDirection? _dragDirection;

  double get _target => widget.currentIndex / (widget.destinations.length - 1);
  @override
  void initState() {
    super.initState();
    _position = _selection;
    if (ui.ImageFilter.isShaderFilterSupported) _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      final program =
          _program ??
          await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
      _program = program;
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error) {
      _program = null;
      debugPrint('Liquid Glass shader unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        AppMotion.reducedOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_dragFraction.value != null &&
        _dragDirection != Directionality.of(context)) {
      final fraction = _dragFraction.value!;
      _dragFraction.value = null;
      _dragIndex.value = null;
      _dragAllowed = false;
      _activePointer = null;
      _releaseDragGlass();
      _releaseEdgeRefraction();
      _animateTo(_target, from: fraction);
    }
    if (_reduceMotion) {
      _selection.value = _target;
      _dragGlass.value = 0;
      _edgeRefraction.value = 0;
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassNavigationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.destinations.length != widget.destinations.length &&
        _dragFraction.value != null) {
      final fraction = _dragFraction.value!;
      _dragFraction.value = null;
      _dragIndex.value = null;
      _dragAllowed = false;
      _activePointer = null;
      _releaseDragGlass();
      _releaseEdgeRefraction();
      _animateTo(_target, from: fraction);
      return;
    }
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.destinations.length != widget.destinations.length) {
      if (_dragFraction.value == null) _animateTo(_target);
    }
  }

  void _animateTo(double target, {double? from}) {
    final start = from ?? _selection.value;
    final velocity = from == null ? _selection.velocity.clamp(-6.0, 6.0) : 0.0;
    _selection.stop();
    _selection.value = start;
    if (_reduceMotion) {
      _selection.value = target;
    } else {
      _selection.animateWith(
        SpringSimulation(
          const SpringDescription(mass: 1, stiffness: 440, damping: 34),
          start,
          target,
          velocity,
          tolerance: const Tolerance(distance: 0.0001, velocity: 0.001),
        ),
      );
    }
  }

  void _activate(int index) {
    if (index == widget.currentIndex) {
      (widget.onReselect ?? () => widget.onTap(index))();
      return;
    }
    HapticFeedback.selectionClick();
    widget.onTap(index);
  }

  double? _fractionAt(Offset position) {
    final renderObject = _gestureKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final contentWidth = math.max(1.0, renderObject.size.width - 10);
    final tabWidth = contentWidth / widget.destinations.length;
    final physical =
        ((position.dx - 5 - tabWidth / 2) / (contentWidth - tabWidth)).clamp(
          0.0,
          1.0,
        );
    return Directionality.of(context) == TextDirection.rtl
        ? 1 - physical
        : physical;
  }

  Offset? _barLocal(Offset globalPosition) {
    final renderObject = _gestureKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.globalToLocal(globalPosition);
  }

  void _prepareDrag(DragDownDetails details) {
    if (_downPointers.length > 1 || _dragFraction.value != null) return;
    final box = _gestureKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final position = box.globalToLocal(details.globalPosition);
    final fraction = _fractionAt(position);
    if (fraction == null) return;
    final index = (fraction * (widget.destinations.length - 1)).round();
    // Eligibility belongs to the tab pressed, even if the finger later crosses
    // the selected tab before the drag recognizer accepts the gesture.
    _dragAllowed =
        (Offset.zero & box.size).deflate(5).contains(position) &&
        index == widget.currentIndex;
    if (_dragAllowed && !_reduceMotion) _dragGlass.forward();
  }

  void _startDrag(DragStartDetails details) {
    if (!mounted || !_dragAllowed) return;
    _selection.stop();
    if (!_reduceMotion) {
      _dragGlass.forward();
      _edgeRefraction.forward();
    }
    _dragDirection = Directionality.of(context);
    final local = _barLocal(details.globalPosition);
    if (local != null) _updateDrag(local);
  }

  void _updateDrag(Offset position) {
    if (!mounted) return;
    final fraction = _fractionAt(position);
    if (fraction == null) return;
    final index = (fraction * (widget.destinations.length - 1)).round();
    final currentVisualIndex = _dragIndex.value ?? widget.currentIndex;
    if (index != currentVisualIndex) {
      HapticFeedback.selectionClick();
      _dragIndex.value = index;
    }
    _dragFraction.value = fraction;
  }

  void _finishDrag({bool cancelled = false}) {
    _dragAllowed = false;
    _activePointer = null;
    if (!mounted) return;
    final fraction = _dragFraction.value;
    if (fraction == null) {
      _releaseDragGlass();
      _releaseEdgeRefraction();
      return;
    }
    final index = _dragIndex.value ?? widget.currentIndex;
    _dragFraction.value = null;
    _dragIndex.value = null;
    _releaseDragGlass();
    _releaseEdgeRefraction();
    _animateTo(
      cancelled ? _target : index / (widget.destinations.length - 1),
      from: fraction,
    );
    if (!cancelled && index != widget.currentIndex) widget.onTap(index);
  }

  void _releaseDragGlass() {
    if (!mounted) return;
    if (_reduceMotion) {
      _dragGlass.value = 0;
    } else {
      _dragGlass.reverse();
    }
  }

  void _releaseEdgeRefraction() {
    if (!mounted) return;
    if (_reduceMotion) {
      _edgeRefraction.value = 0;
    } else {
      _edgeRefraction.reverse();
    }
  }

  ui.ImageFilter _pillBlurFilter(double sigma) {
    // Quantize to 0.02 sigma steps (1.2 at rest is exact) so steady and slow
    // frames reuse a cached ImageFilter wrapper instead of allocating per frame.
    final quantized = math.max(0.01, (sigma * 50).round() / 50.0);
    if (_cachedPillBlurFilter != null && _cachedPillBlurSigma == quantized) {
      return _cachedPillBlurFilter!;
    }
    _cachedPillBlurSigma = quantized;
    return _cachedPillBlurFilter = ui.ImageFilter.blur(
      sigmaX: quantized,
      sigmaY: quantized,
    );
  }

  @override
  void dispose() {
    _downPointers.clear();
    _dragFraction.dispose();
    _dragIndex.dispose();
    _selection.dispose();
    _dragGlass.dispose();
    _edgeRefraction.dispose();
    _shader?.dispose();
    _cachedBarBlurFilter = null;
    _cachedBarBlurSigma = null;
    _cachedPillBlurFilter = null;
    _cachedPillBlurSigma = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: isBlackAndWhiteTheme,
    builder: (context, notifierDark, _) {
      final theme = Theme.of(context);
      final paletteExtension = theme.extension<AppPalette>();
      final isDark =
          paletteExtension?.isDark ??
          (theme.brightness == Brightness.dark || notifierDark);
      final palette =
          paletteExtension ?? (isDark ? AppPalette.dark : AppPalette.light);
      final highContrast = MediaQuery.highContrastOf(context);
      final accent = isDark ? palette.mint500 : palette.brand700;
      const overhang = 8.0;
      final labelHeight = MediaQuery.textScalerOf(context).scale(11) * 1.2;
      final height = math.max(68.0, 48 + labelHeight);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onHorizontalDragDown: _prepareDrag,
                onHorizontalDragStart: _startDrag,
                onHorizontalDragUpdate: (details) {
                  if (_dragFraction.value != null) {
                    final local = _barLocal(details.globalPosition);
                    if (local != null) _updateDrag(local);
                  }
                },
                onHorizontalDragEnd: (_) => _finishDrag(),
                onHorizontalDragCancel: () => _finishDrag(cancelled: true),
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) {
                    _downPointers.add(event.pointer);
                    _activePointer ??= event.pointer;
                  },
                  onPointerUp: (event) {
                    _downPointers.remove(event.pointer);
                    if (_activePointer != event.pointer) return;
                    _activePointer = null;
                    _dragAllowed = false;
                    _releaseDragGlass();
                  },
                  onPointerCancel: (event) {
                    _downPointers.remove(event.pointer);
                    if (_activePointer != event.pointer) return;
                    _activePointer = null;
                    _finishDrag(cancelled: true);
                  },
                  child: AnimatedBuilder(
                    animation: _barAnimation,
                    child: ValueListenableBuilder<int?>(
                      valueListenable: _dragIndex,
                      builder: (context, dragIndex, _) => Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (
                            var index = 0;
                            index < widget.destinations.length;
                            index++
                          )
                            Expanded(
                              child: _GlassTab(
                                key: ValueKey('liquid-glass-tab-$index'),
                                destination: widget.destinations[index],
                                selected:
                                    (dragIndex ?? widget.currentIndex) == index,
                                isDark: isDark,
                                accent: accent,
                                reduceMotion: _reduceMotion,
                                onTap: () => _activate(index),
                              ),
                            ),
                        ],
                      ),
                    ),
                    builder: (context, tabs) => LayoutBuilder(
                      builder: (context, constraints) {
                        final activeDragFraction = _dragFraction.value;
                        final fraction = activeDragFraction ?? _position.value;
                        final pixelRatio = MediaQuery.devicePixelRatioOf(
                          context,
                        );
                        final drag = highContrast || _reduceMotion
                            ? 0.0
                            : Curves.easeOutCubic.transform(_dragGlass.value);
                        final rtl =
                            Directionality.of(context) == TextDirection.rtl;
                        final physicalFraction = rtl ? 1 - fraction : fraction;
                        final lane =
                            (constraints.maxWidth - 10) /
                            widget.destinations.length;
                        final idleWidth = math.min(46.0, lane - 8);
                        final lensWidth = idleWidth * (1 + drag * 0.52);
                        final lensHeight = 32.0 * (1 + drag * 0.75);
                        final center =
                            5 +
                            lane / 2 +
                            lane *
                                (widget.destinations.length - 1) *
                                physicalFraction;
                        final lensCenter = center.clamp(
                          math.max(lensWidth / 2 - 10, 0.0),
                          math.min(
                            constraints.maxWidth - lensWidth / 2 + 10,
                            constraints.maxWidth,
                          ),
                        );
                        final lensBounds = Rect.fromCenter(
                          center: Offset(
                            lensCenter.toDouble(),
                            overhang +
                                (height - labelHeight - 6) / 2 +
                                drag * 6,
                          ),
                          width: lensWidth,
                          height: lensHeight,
                        );
                        Widget bar = LiquidGlassSurface(
                          isDark: isDark,
                          highContrast: highContrast,
                          touch: Offset.zero,
                          press: 0,
                          child: SizedBox(key: _gestureKey, height: height),
                        );
                        if (!highContrast) {
                          if (_shader != null &&
                              ui.ImageFilter.isShaderFilterSupported) {
                            bar = LiquidGlassBackdrop(
                              shader: _shader!,
                              pixelRatio: pixelRatio,
                              lensFraction: physicalFraction,
                              destinationCount: widget.destinations.length,
                              selectionLens: false,
                              touch: Offset.zero,
                              press: 0,
                              drag: drag,
                              settings: widget.glass,
                              child: bar,
                            );
                          } else if (widget.glass.blurSigma > 0) {
                            final sigma = widget.glass.blurSigma;
                            if (_cachedBarBlurFilter == null ||
                                _cachedBarBlurSigma != sigma) {
                              _cachedBarBlurSigma = sigma;
                              _cachedBarBlurFilter = ui.ImageFilter.blur(
                                sigmaX: sigma,
                                sigmaY: sigma,
                              );
                            }
                            bar = BackdropFilter(
                              filter: _cachedBarBlurFilter!,
                              child: bar,
                            );
                          }
                        }
                        final pillBlurSigma = 1.2 * (1 - drag);
                        final pillFill = ColoredBox(
                          color:
                              (isDark
                                      ? Colors.white
                                      : Color.lerp(
                                          Colors.white,
                                          Colors.black,
                                          drag,
                                        )!)
                                  .withValues(
                                    alpha: isDark
                                        ? 0.035 + 0.02 * drag
                                        : 0.07 + 0.04 * drag,
                                  ),
                        );
                        return SizedBox(
                          height: height + overhang * 2,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                top: overhang,
                                left: 0,
                                right: 0,
                                height: height,
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: LiquidGlassShadowPainter(
                                      isDark: isDark,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        height / 2,
                                      ),
                                      child: bar,
                                    ),
                                  ),
                                ),
                              ),
                              if (!highContrast)
                                Positioned.fromRect(
                                  key: const ValueKey('liquid-glass-pill-fill'),
                                  rect: lensBounds,
                                  child: IgnorePointer(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                        lensHeight / 2,
                                      ),
                                      child: pillBlurSigma > 0.001
                                          ? BackdropFilter(
                                              filter: _pillBlurFilter(
                                                pillBlurSigma,
                                              ),
                                              child: pillFill,
                                            )
                                          : pillFill,
                                    ),
                                  ),
                                ),
                              Positioned(
                                key: const ValueKey('liquid-glass-actions'),
                                top: overhang + 5,
                                left: 5,
                                right: 5,
                                height: height - 10,
                                child: tabs!,
                              ),
                              Positioned.fromRect(
                                key: const ValueKey('liquid-glass-selection'),
                                rect: lensBounds,
                                child: IgnorePointer(
                                  child: LiquidGlassBubbleBackdrop(
                                    pixelRatio: pixelRatio,
                                    lift: drag,
                                    refraction: highContrast || _reduceMotion
                                        ? 0
                                        : Curves.easeOut.transform(
                                            _edgeRefraction.value,
                                          ),
                                    motion:
                                        _reduceMotion ||
                                            activeDragFraction != null
                                        ? 0
                                        : ((rtl ? -1 : 1) *
                                                  _selection.velocity *
                                                  0.14)
                                              .clamp(-1.0, 1.0),
                                    child: LiquidGlassSelectionLens(
                                      height: lensHeight,
                                      isDark: isDark,
                                      highContrast: highContrast,
                                      accent: accent,
                                      drag: drag,
                                      frosted: !ui
                                          .ImageFilter
                                          .isShaderFilterSupported,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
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

class _GlassTab extends StatefulWidget {
  const _GlassTab({
    super.key,
    required this.destination,
    required this.selected,
    required this.isDark,
    required this.accent,
    required this.reduceMotion,
    required this.onTap,
  });
  final LiquidGlassDestination destination;
  final bool selected;
  final bool isDark;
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
        : (widget.isDark ? const Color(0xFFE5E5EA) : const Color(0xFF3A3A3C));
    return Semantics(
      container: true,
      label: widget.destination.label,
      button: true,
      enabled: true,
      selected: widget.selected,
      inMutuallyExclusiveGroup: true,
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
              child: ExcludeSemantics(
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
                      const SizedBox(height: 6),
                      Flexible(
                        fit: FlexFit.loose,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              widget.destination.label,
                              maxLines: 1,
                              softWrap: false,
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
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
