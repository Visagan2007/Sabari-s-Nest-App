import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';
import '../../core/theme/app_theme.dart';

class FrostedGlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;
  final Color? color;
  final Gradient? gradient;
  final BoxBorder? border;
  final List<BoxShadow>? boxShadow;
  final double? width;
  final double? height;
  final Clip clipBehavior;

  /// H1 Fix: Set to false when used inside scrollable lists to skip the
  /// expensive BackdropFilter GPU operation. Defaults to true for hero cards.
  final bool useBlur;

  const FrostedGlassCard({
    super.key,
    required this.child,
    this.borderRadius = 16,
    this.padding,
    this.margin,
    this.blur = 10,
    this.color,
    this.gradient,
    this.border,
    this.boxShadow,
    this.width,
    this.height,
    this.clipBehavior = Clip.antiAlias,
    this.useBlur = true,
  }) : assert(borderRadius >= 0),
       assert(blur >= 0);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: isBlackAndWhiteTheme,
      builder: (context, notifierDark, _) {
        final theme = Theme.of(context);
        final paletteExtension = theme.extension<AppPalette>();
        final isDark =
            paletteExtension?.isDark ??
            (theme.brightness == Brightness.dark || notifierDark);
        final palette =
            paletteExtension ?? (isDark ? AppPalette.dark : AppPalette.light);

        final Color? effectiveColor =
            color ??
            (gradient != null
                ? null
                : (isDark
                      ? palette.cardColor
                      : Colors.white.withValues(alpha: 0.65)));

        final effectiveBorder =
            border ??
            Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.55),
              width: 1.0,
            );

        final effectiveShadow =
            boxShadow ??
            [
              BoxShadow(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.35)
                    : palette.brand700.withValues(alpha: 0.08),
                blurRadius: 16,
                spreadRadius: 0,
                offset: const Offset(0, 4),
              ),
            ];

        // Skip BackdropFilter when blur is disabled, zero, unclipped, or opaque.
        final bool shouldBlur =
            useBlur &&
            blur > 0 &&
            clipBehavior != Clip.none &&
            (effectiveColor == null || effectiveColor.a < 1.0);

        final innerContainer = AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.emphasized),
          curve: AppMotion.move,
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: effectiveColor,
            gradient: gradient,
            borderRadius: BorderRadius.circular(borderRadius),
            border: effectiveBorder,
          ),
          child: child,
        );

        return AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.emphasized),
          curve: AppMotion.move,
          width: width,
          height: height,
          margin: margin,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            boxShadow: effectiveShadow,
          ),
          child: shouldBlur
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  clipBehavior: clipBehavior,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                    child: innerContainer,
                  ),
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  clipBehavior: clipBehavior,
                  child: innerContainer,
                ),
        );
      },
    );
  }
}
