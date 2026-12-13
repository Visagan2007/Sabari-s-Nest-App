import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';

import 'package:flutter/services.dart';

import '../../../shared/widgets/app_state_widgets.dart';

import '../../../core/theme/app_theme.dart';

/// Colours resolved once per theme change instead of on every getter call
/// (each `ThemeColors.x` getter re-evaluates `isDark` through the platform
/// dispatcher).
@immutable
class PaymentsPalette {
  const PaymentsPalette._({
    required this.isDark,
    required this.surface,
    required this.surface0,
    required this.surface100,
    required this.card,
    required this.cardBorder,
    required this.cardShadow,
    required this.brand,
    required this.mint100,
    required this.mint500,
    required this.pink100,
    required this.danger,
    required this.warning,
    required this.info,
    required this.ink900,
    required this.ink700,
    required this.ink500,
    required this.ink300,
    required this.border,
  });

  factory PaymentsPalette.resolve() {
    final dark = ThemeColors.isDark;
    return PaymentsPalette._(
      isDark: dark,
      surface: ThemeColors.surface,
      surface0: ThemeColors.surface0,
      surface100: ThemeColors.surface100,
      // Opaque equivalent of the old FrostedGlassCard fill (white @ 65 % over
      // the page colour). The page behind these cards is a flat colour, so the
      // BackdropFilter blur was visually a no-op but cost a full-screen
      // backdrop read + Gaussian pass per card, per frame, while scrolling.
      card: dark ? const Color(0xFF19221E) : const Color(0xFFFEFDFC),
      cardBorder: dark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.white.withValues(alpha: 0.55),
      cardShadow: dark
          ? Colors.black.withValues(alpha: 0.35)
          : AppColors.brand700.withValues(alpha: 0.08),
      brand: ThemeColors.brand700,
      mint100: ThemeColors.mint100,
      mint500: ThemeColors.mint500,
      pink100: ThemeColors.pink100,
      danger: ThemeColors.statusDanger,
      warning: ThemeColors.statusWarning,
      info: ThemeColors.statusInfo,
      ink900: ThemeColors.ink900,
      ink700: ThemeColors.ink700,
      ink500: ThemeColors.ink500,
      ink300: ThemeColors.ink300,
      border: ThemeColors.borderCard,
    );
  }

  final bool isDark;
  final Color surface;
  final Color surface0;
  final Color surface100;
  final Color card;
  final Color cardBorder;
  final Color cardShadow;
  final Color brand;
  final Color mint100;
  final Color mint500;
  final Color pink100;
  final Color danger;
  final Color warning;
  final Color info;
  final Color ink900;
  final Color ink700;
  final Color ink500;
  final Color ink300;
  final Color border;

  /// Tinted icon-tile background for success / danger states.
  Color successTile() => isDark ? const Color(0xFF1E3526) : mint100;
  Color dangerTile() => isDark ? const Color(0xFF331E1E) : pink100;
}

/// Provides [PaymentsPalette] to the payments subtree. Using an
/// InheritedWidget (rather than reading globals) guarantees that even `const`
/// sub-widgets rebuild when the theme flips.
class PaymentsTheme extends InheritedWidget {
  const PaymentsTheme({super.key, required this.palette, required super.child});

  final PaymentsPalette palette;

  static PaymentsPalette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaymentsTheme>()?.palette ??
      PaymentsPalette.resolve();

  @override
  bool updateShouldNotify(PaymentsTheme oldWidget) =>
      oldWidget.palette.isDark != palette.isDark;
}

/// Lightweight replacement for `FrostedGlassCard` inside scroll views:
/// one DecoratedBox, no BackdropFilter, no ClipRRect, no ValueListenableBuilder,
/// no AnimatedContainer pair.
class PaymentCard extends StatelessWidget {
  const PaymentCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 16,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: p.cardBorder),
        boxShadow: [
          BoxShadow(
            color: p.cardShadow,
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Small rounded status pill (e.g. SECURED, PAID, DUE).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.fontSize = 9.5,
  });

  final String label;
  final Color color;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.durationOf(context, AppMotion.micro),
      curve: AppMotion.enter,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

void showPaymentSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
}

/// Copies [text] and confirms it — the old `_copyToClipboard` ignored its
/// `label` and gave the user no feedback at all.
Future<void> copyWithFeedback(
  BuildContext context,
  String text,
  String label,
) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    unawaited(HapticFeedback.selectionClick());
    showPaymentSnack(context, '$label copied');
  } on PlatformException catch (error) {
    if (context.mounted) {
      showAppFailure(
        context,
        error,
        fallback: "Couldn't copy $label. Please try again.",
      );
    }
  } on MissingPluginException {
    if (context.mounted) {
      showPaymentSnack(context, 'Clipboard is unavailable on this device.');
    }
  }
}
