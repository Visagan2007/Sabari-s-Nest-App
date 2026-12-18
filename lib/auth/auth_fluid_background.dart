import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';

/// An organic fluid background with smooth ambient floating gradient orbs
/// that creates a living, liquid visual aesthetic.
class FluidBackground extends StatefulWidget {
  const FluidBackground({
    super.key,
    required this.child,
    this.primaryColor,
    this.secondaryColor,
    this.accentColor,
    this.blushColor,
    this.animateInTests = false,
  });

  final Widget child;
  final Color? primaryColor;
  final Color? secondaryColor;
  final Color? accentColor;
  final Color? blushColor;
  final bool animateInTests;

  @override
  State<FluidBackground> createState() => _FluidBackgroundState();
}

class _FluidBackgroundState extends State<FluidBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  bool _canAnimate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inTest = WidgetsBinding.instance.runtimeType.toString().contains(
      'Test',
    );
    _canAnimate =
        !AppMotion.reducedOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        (!inTest || widget.animateInTests) &&
        TickerMode.valuesOf(context).enabled;
    _updateAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateAnimation(state);
  }

  void _updateAnimation([AppLifecycleState? lifecycle]) {
    final state = lifecycle ?? WidgetsBinding.instance.lifecycleState;
    if (!_canAnimate || (state != null && state != AppLifecycleState.resumed)) {
      _controller.stop();
      if (!_canAnimate) _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final baseBg = isDark ? palette.surface : palette.surface50;

    return Stack(
      children: [
        // Solid background base
        Positioned.fill(child: ColoredBox(color: baseBg)),

        // Isolate the radial gradient mesh so orb ticks do not repaint foreground content.
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              isComplex: true,
              willChange: _canAnimate,
              painter: _FluidMeshPainter(
                animation: _controller,
                primaryColor: widget.primaryColor ?? palette.brand700,
                secondaryColor: widget.secondaryColor ?? palette.mint500,
                accentColor: widget.accentColor ?? palette.accentYellow,
                blushColor: widget.blushColor ?? palette.statusDanger,
                isDark: isDark,
              ),
            ),
          ),
        ),

        // Preserve the original tint independently of the filtered mesh.
        Positioned.fill(
          child: ColoredBox(
            color: (isDark ? Colors.black : Colors.white).withValues(
              alpha: 0.15,
            ),
          ),
        ),

        // Subtle geometric light vignette
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.center,
                  radius: 1.25,
                  colors: [
                    Colors.transparent,
                    (isDark ? Colors.black : Colors.white).withValues(
                      alpha: 0.35,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Child content
        Positioned.fill(child: widget.child),
      ],
    );
  }
}

class _FluidMeshPainter extends CustomPainter {
  _FluidMeshPainter({
    required this.animation,
    required this.primaryColor,
    required this.secondaryColor,
    required this.accentColor,
    required this.blushColor,
    required this.isDark,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final Color primaryColor;
  final Color secondaryColor;
  final Color accentColor;
  final Color blushColor;
  final bool isDark;
  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final t = animation.value * 2 * math.pi;
    final w = size.width;
    final h = size.height;

    // Orb 1: Brand primary emerald - top left
    final c1 = Offset(
      w * (0.24 + 0.15 * math.sin(t)),
      h * (0.18 + 0.08 * math.cos(t * 0.8)),
    );
    final r1 = (w * 0.55) * (0.95 + 0.1 * math.sin(t * 0.7));
    _paint.shader = RadialGradient(
      colors: [
        primaryColor.withValues(alpha: isDark ? 0.35 : 0.22),
        primaryColor.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: c1, radius: r1));
    canvas.drawCircle(c1, r1, _paint);

    // Orb 2: Warm blush / rose - top right
    final c2 = Offset(
      w * (0.78 - 0.12 * math.cos(t * 0.9)),
      h * (0.28 + 0.10 * math.sin(t * 1.1)),
    );
    final r2 = (w * 0.50) * (0.92 + 0.12 * math.cos(t * 0.6));
    _paint.shader = RadialGradient(
      colors: [
        blushColor.withValues(alpha: isDark ? 0.28 : 0.16),
        blushColor.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: c2, radius: r2));
    canvas.drawCircle(c2, r2, _paint);

    // Orb 3: Accent amber - mid bottom
    final c3 = Offset(
      w * (0.45 + 0.18 * math.sin(t * 0.7 + 1.2)),
      h * (0.75 - 0.12 * math.cos(t * 0.85)),
    );
    final r3 = (w * 0.60) * (0.90 + 0.14 * math.sin(t));
    _paint.shader = RadialGradient(
      colors: [
        accentColor.withValues(alpha: isDark ? 0.22 : 0.14),
        accentColor.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: c3, radius: r3));
    canvas.drawCircle(c3, r3, _paint);

    // Orb 4: Fresh mint glow - bottom right
    final c4 = Offset(
      w * (0.82 + 0.08 * math.cos(t * 1.2)),
      h * (0.85 + 0.07 * math.sin(t * 0.9)),
    );
    final r4 = (w * 0.45) * (0.95 + 0.08 * math.cos(t * 1.3));
    _paint.shader = RadialGradient(
      colors: [
        secondaryColor.withValues(alpha: isDark ? 0.30 : 0.18),
        secondaryColor.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: c4, radius: r4));
    canvas.drawCircle(c4, r4, _paint);
  }

  @override
  bool shouldRepaint(covariant _FluidMeshPainter oldDelegate) {
    return oldDelegate.animation != animation ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.secondaryColor != secondaryColor ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.blushColor != blushColor ||
        oldDelegate.isDark != isDark;
  }
}

/// Frosted Glass card with soft specular border and ambient shadow
class FluidGlassCard extends StatelessWidget {
  const FluidGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.borderRadius = 24.0,
    this.elevation = 12.0,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double elevation;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final r = BorderRadius.circular(borderRadius);

    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: (isDark ? palette.cardColor : palette.surface0).withValues(
              alpha: isDark ? 0.88 : 0.90,
            ),
            borderRadius: r,
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.85),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.04),
                blurRadius: elevation,
                offset: const Offset(0, 6),
                spreadRadius: 0,
              ),
              BoxShadow(
                color: palette.brand700.withValues(alpha: isDark ? 0.10 : 0.03),
                blurRadius: elevation * 2,
                offset: const Offset(0, 12),
                spreadRadius: -4,
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Animated fluid text field with smooth glowing focus state and spring transitions
class FluidTextField extends StatefulWidget {
  const FluidTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.icon,
    required this.controller,
    this.isPassword = false,
    this.enabled = true,
    this.keyboardType,
    this.inputFormatters,
    this.autofillHints,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.textInputAction,
    this.onSubmitted,
    this.prefixWidget,
    this.suffixWidget,
  });

  final String label;
  final String hint;
  final IconData icon;
  final TextEditingController controller;
  final bool isPassword;
  final bool enabled;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefixWidget;
  final Widget? suffixWidget;

  @override
  State<FluidTextField> createState() => _FluidTextFieldState();
}

class _FluidTextFieldState extends State<FluidTextField>
    with SingleTickerProviderStateMixin {
  late final FocusNode _focusNode;
  late final AnimationController _animController;
  late final Animation<double> _focusCurve;
  bool _isPasswordVisible = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _focusCurve = _animController.drive(CurveTween(curve: Curves.easeOutCubic));
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) {
      _animController.forward();
    } else {
      _animController.reverse();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animController.duration = AppMotion.durationOf(
      context,
      const Duration(milliseconds: 240),
    );
    if (AppMotion.reducedOf(context) ||
        !TickerMode.valuesOf(context).enabled ||
        !widget.enabled) {
      _animController.value = _focusNode.hasFocus ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final hintColor = isDark ? palette.ink500 : const Color(0xFF59615D);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: AnimatedBuilder(
            animation: _focusCurve,
            builder: (context, child) {
              final activeColor = Color.lerp(
                palette.ink700,
                palette.brand700,
                _focusCurve.value,
              )!;
              return Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: activeColor,
                  letterSpacing: 0.1,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 7),
        AnimatedBuilder(
          animation: _focusCurve,
          builder: (context, _) {
            final focusVal = _focusCurve.value;
            final borderColor = Color.lerp(
              palette.surfaceContainer,
              palette.brand700,
              focusVal,
            )!;
            final bgColor = Color.lerp(
              palette.surface50,
              isDark ? palette.surface100 : palette.surface0,
              focusVal,
            )!;

            return Transform.translate(
              offset: Offset(0, -1.2 * focusVal),
              child: Container(
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: borderColor,
                    width: 1.2 + (0.6 * focusVal),
                  ),
                  boxShadow: [
                    if (focusVal > 0.01)
                      BoxShadow(
                        color: palette.brand700.withValues(
                          alpha: 0.16 * focusVal,
                        ),
                        blurRadius: 10 * focusVal,
                        offset: Offset(0, 3 * focusVal),
                        spreadRadius: 0.5 * focusVal,
                      ),
                  ],
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 2,
                ),
                child: Row(
                  children: [
                    if (widget.prefixWidget != null) ...[
                      widget.prefixWidget!,
                      const SizedBox(width: 8),
                    ] else ...[
                      Icon(
                        widget.icon,
                        size: 20,
                        color: Color.lerp(
                          isDark ? palette.ink500 : palette.ink700,
                          palette.brand700,
                          focusVal,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Semantics(
                        label: widget.label,
                        child: TextField(
                          controller: widget.controller,
                          focusNode: _focusNode,
                          enabled: widget.enabled,
                          obscureText: widget.isPassword && !_isPasswordVisible,
                          keyboardType: widget.keyboardType,
                          inputFormatters: widget.inputFormatters,
                          autofillHints: widget.autofillHints,
                          autocorrect: widget.autocorrect,
                          enableSuggestions: widget.enableSuggestions,
                          textInputAction: widget.textInputAction,
                          onSubmitted: widget.onSubmitted,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.ink900,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText: widget.hint,
                            hintStyle: TextStyle(
                              color: hintColor,
                              fontWeight: FontWeight.normal,
                              fontSize: 14,
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.isPassword) ...[
                      MotionPress(
                        enabled: widget.enabled,
                        child: IconButton(
                          iconSize: 20,
                          splashRadius: 20,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                          ),
                          tooltip: _isPasswordVisible
                              ? 'Hide password'
                              : 'Show password',
                          icon: AnimatedSwitcher(
                            duration: AppMotion.durationOf(
                              context,
                              const Duration(milliseconds: 200),
                            ),
                            transitionBuilder: (child, anim) =>
                                ScaleTransition(scale: anim, child: child),
                            child: Icon(
                              _isPasswordVisible
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              key: ValueKey(_isPasswordVisible),
                              color: _isPasswordVisible
                                  ? palette.brand700
                                  : (isDark ? palette.ink500 : palette.ink700),
                            ),
                          ),
                          onPressed: widget.enabled
                              ? () {
                                  setState(() {
                                    _isPasswordVisible = !_isPasswordVisible;
                                  });
                                }
                              : null,
                        ),
                      ),
                    ] else if (widget.suffixWidget != null) ...[
                      widget.suffixWidget!,
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Interactive fluid role toggle matching the modern Outpass switch visual & animation
class FluidRoleToggle extends StatelessWidget {
  const FluidRoleToggle({
    super.key,
    required this.isFirstSelected,
    required this.firstLabel,
    required this.firstIcon,
    required this.secondLabel,
    required this.secondIcon,
    required this.onChanged,
    this.firstBadge,
    this.secondBadge,
    this.enabled = true,
    this.height = 48.0,
  });

  final bool isFirstSelected;
  final String firstLabel;
  final IconData firstIcon;
  final String secondLabel;
  final IconData secondIcon;
  final ValueChanged<bool> onChanged;
  final String? firstBadge;
  final String? secondBadge;
  final bool enabled;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final textScaler = MediaQuery.textScalerOf(context);
    final finalHeight = (textScaler.scale(14) * 2.4 + 10).clamp(
      height,
      double.infinity,
    );

    return AnimatedContainer(
      duration: AppMotion.durationOf(context, AppMotion.emphasized),
      curve: AppMotion.move,
      height: finalHeight,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? palette.surface0 : palette.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
          width: 1,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabWidth = constraints.maxWidth / 2;
          final pillWidth = (tabWidth - 2).clamp(0.0, double.infinity);
          return Stack(
            children: [
              // Sliding highlighted indicator pill
              AnimatedPositionedDirectional(
                duration: AppMotion.durationOf(context, AppMotion.emphasized),
                curve: AppMotion.move,
                start: (isFirstSelected ? 0 : tabWidth) + 1,
                top: 1,
                bottom: 1,
                width: pillWidth,
                child: AnimatedContainer(
                  duration: AppMotion.durationOf(context, AppMotion.standard),
                  curve: AppMotion.enter,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: isDark
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [palette.surface100, palette.cardColor],
                          )
                        : null,
                    color: isDark ? null : palette.surface0,
                    border: Border.all(
                      color: palette.brand700.withValues(
                        alpha: isDark ? 0.45 : 0.28,
                      ),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.45 : 0.08,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),

              // Interactive tab options with coordinated icon turns & scale
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTab(
                    context: context,
                    palette: palette,
                    isSelected: isFirstSelected,
                    label: firstLabel,
                    icon: firstIcon,
                    iconTurns: 0.04,
                    badgeText: firstBadge,
                    onTap: enabled
                        ? () {
                            if (!isFirstSelected) {
                              HapticFeedback.selectionClick();
                              onChanged(true);
                            }
                          }
                        : null,
                  ),
                  _buildTab(
                    context: context,
                    palette: palette,
                    isSelected: !isFirstSelected,
                    label: secondLabel,
                    icon: secondIcon,
                    iconTurns: -0.04,
                    badgeText: secondBadge,
                    onTap: enabled
                        ? () {
                            if (isFirstSelected) {
                              HapticFeedback.selectionClick();
                              onChanged(false);
                            }
                          }
                        : null,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTab({
    required BuildContext context,
    required AppPalette palette,
    required bool isSelected,
    required String label,
    required IconData icon,
    required double iconTurns,
    required String? badgeText,
    required VoidCallback? onTap,
  }) {
    final isDark = palette.isDark;
    return Expanded(
      child: Semantics(
        container: true,
        button: true,
        selected: isSelected,
        inMutuallyExclusiveGroup: true,
        enabled: enabled,
        child: Material(
          color: Colors.transparent,
          child: MotionPress(
            enabled: enabled,
            child: InkWell(
              borderRadius: BorderRadius.circular(11),
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedRotation(
                          turns: isSelected ? iconTurns : 0.0,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.emphasized,
                          ),
                          curve: AppMotion.move,
                          child: AnimatedScale(
                            scale: isSelected ? 1.08 : 0.95,
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.move,
                            child: Icon(
                              icon,
                              size: 16,
                              color: isSelected
                                  ? palette.brand700
                                  : (isDark ? palette.ink500 : palette.ink700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        AnimatedDefaultTextStyle(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          style: TextStyle(
                            fontFamily: 'Roboto',
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.w500,
                            letterSpacing: -0.15,
                            color: isSelected ? palette.ink900 : palette.ink700,
                          ),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (badgeText != null && badgeText.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          AnimatedContainer(
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.enter,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? palette.brand700
                                  : palette.mint100,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isSelected
                                    ? Colors.white.withValues(alpha: 0.3)
                                    : Colors.transparent,
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              badgeText,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isSelected
                                    ? palette.onBrand
                                    : palette.brand700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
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

/// Fluid primary gradient CTA button with spring press & fluid spinner
class FluidSubmitButton extends StatelessWidget {
  const FluidSubmitButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isLoading = false,
    this.height = 54.0,
    this.gradientColors,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;
  final double height;
  final List<Color>? gradientColors;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final textScaler = MediaQuery.textScalerOf(context);
    final finalHeight = (textScaler.scale(16) * 2.4 + 8).clamp(
      height,
      double.infinity,
    );
    final canPress = onPressed != null && !isLoading;

    final colors =
        gradientColors ??
        (isDark
            ? [palette.brand600, palette.brand700]
            : const [Color(0xFF2E534A), AppColors.brand700, Color(0xFF4C786D)]);
    final activeForeground = gradientColors == null
        ? palette.onBrand
        : (ThemeData.estimateBrightnessForColor(colors.first) == Brightness.dark
              ? Colors.white
              : palette.ink900);
    final showDisabledSurface = onPressed == null && !isLoading;
    final foregroundColor = showDisabledSurface
        ? palette.ink700
        : activeForeground;

    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: double.infinity,
        minHeight: finalHeight,
      ),
      child: MotionPress(
        enabled: canPress,
        child: AnimatedContainer(
          duration: AppMotion.durationOf(
            context,
            const Duration(milliseconds: 240),
          ),
          decoration: BoxDecoration(
            gradient: !showDisabledSurface
                ? LinearGradient(
                    colors: colors,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: showDisabledSurface ? palette.surfaceContainer : null,
            borderRadius: BorderRadius.circular(16),
            boxShadow: canPress
                ? [
                    BoxShadow(
                      color: palette.brand700.withValues(alpha: 0.32),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: ElevatedButton(
            onPressed: canPress ? onPressed : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              disabledBackgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              minimumSize: Size(double.infinity, finalHeight),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: MotionSwitcher(
              retainOutgoing: false,
              child: isLoading
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: MotionProgress(
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          semanticsLabel: '$label in progress',
                          valueColor: AlwaysStoppedAnimation<Color>(
                            foregroundColor,
                          ),
                        ),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        Flexible(
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: foregroundColor,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Icon(icon, color: foregroundColor, size: 20),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
