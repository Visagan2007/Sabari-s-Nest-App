import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Keep wheel, touch, and keyboard scrolling without desktop scrollbar chrome.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// One set of Material defaults for both resident and staff workflows.
/// Roboto is bundled with the app, so web and native use the same text metrics.
ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final primary = dark ? const Color(0xFF81C784) : AppColors.brand700;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.brand700,
        brightness: brightness,
        primary: primary,
        onPrimary: dark ? const Color(0xFF183D34) : Colors.white,
        surface: dark ? const Color(0xFF131514) : AppColors.surface0,
        onSurface: dark ? const Color(0xFFE0E0E0) : AppColors.ink900,
      ).copyWith(
        surfaceContainerLowest: dark
            ? const Color(0xFF19221E)
            : AppColors.surface0,
        outlineVariant: dark
            ? Colors.white.withValues(alpha: 0.12)
            : AppColors.borderCard,
        onSurfaceVariant: dark ? const Color(0xFFBDBDBD) : AppColors.ink500,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF131514) : AppColors.surface,
    pageTransitionsTheme: AppMotion.pageTransitions,
    scrollbarTheme: const ScrollbarThemeData(
      thumbVisibility: WidgetStatePropertyAll(false),
      trackVisibility: WidgetStatePropertyAll(false),
      thickness: WidgetStatePropertyAll(0),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        color: scheme.onSurface,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// The default light palette. Use [ThemeColors] for adaptive colors.
class AppColors {
  static const Color surface = Color(0xFFFCF9F8);
  static const Color surface0 = Color(0xFFFFFFFF);
  static const Color surfaceContainer = Color(0xFFF0EDED);
  static const Color surface50 = Color(0xFFF8FAF9);
  static const Color surface100 = Color(0xFFF1F5F3);

  static const Color brand700 = Color(0xFF3A655B);
  static const Color brand600 = Color(0xFF4C786D);
  static const Color brand100 = Color(0xFFDDEBE7);

  static const Color mint500 = Color(0xFF83BBAE);
  static const Color mint100 = Color(0xFFE8F3F0);

  static const Color pink100 = Color(0xFFFCE8E9);
  static const Color statusDanger = Color(0xFFA94B4B);
  static const Color statusWarning = Color(0xFF8A6513);
  static const Color warningBg = Color(0xFFFEF7E8);

  static const Color accentYellow = Color(0xFFE5A92A);
  static const Color statusInfo = Color(0xFF3F6D85);
  static const Color tertiary = Color(0xFF67383B);
  static const Color borderCard = Color(0xFFE6ECE9);

  static const Color ink900 = Color(0xFF202020);
  static const Color ink700 = Color(0xFF3F4542);
  static const Color ink500 = Color(0xFF6E7672);
  static const Color ink300 = Color(0xFFB8BFBC);
}

/// Effective brightness, including when the app follows the device theme.
final ValueNotifier<bool> isBlackAndWhiteTheme = ValueNotifier<bool>(
  WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.dark,
);

/// The user's selected theme mode.
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier<ThemeMode>(
  ThemeMode.system,
);

class ThemeColors {
  static bool get isDark => isBlackAndWhiteTheme.value;

  static Color get surface =>
      isDark ? const Color(0xFF131514) : AppColors.surface;
  static Color get surface0 =>
      isDark ? const Color(0xFF131514) : AppColors.surface0;
  static Color get surfaceContainer =>
      isDark ? const Color(0xFF19221E) : AppColors.surfaceContainer;
  static Color get surface50 =>
      isDark ? const Color(0xFF19221E) : AppColors.surface50;
  static Color get surface100 =>
      isDark ? const Color(0xFF19221E) : AppColors.surface100;

  static Color get brand700 =>
      isDark ? const Color(0xFF81C784) : AppColors.brand700;
  static Color get onBrand => isDark ? const Color(0xFF183D34) : Colors.white;
  static Color get brand600 =>
      isDark ? const Color(0xFF66BB6A) : AppColors.brand600;
  static Color get brand100 =>
      isDark ? const Color(0xFF121A18) : AppColors.brand100;

  static Color get mint500 =>
      isDark ? const Color(0xFF81C784) : AppColors.mint500;
  static Color get mint100 =>
      isDark ? const Color(0xFF121A18) : AppColors.mint100;

  static Color get pink100 =>
      isDark ? const Color(0xFF3E1C1F) : AppColors.pink100;

  static Color get statusDanger =>
      isDark ? const Color(0xFFEF5350) : AppColors.statusDanger;
  static Color get statusWarning =>
      isDark ? const Color(0xFFFFCA28) : AppColors.statusWarning;
  static Color get warningBg =>
      isDark ? const Color(0xFF332A1C) : AppColors.warningBg;

  static Color get accentYellow =>
      isDark ? const Color(0xFFFFD54F) : AppColors.accentYellow;
  static Color get statusInfo =>
      isDark ? const Color(0xFF64B5F6) : AppColors.statusInfo;

  static Color get tertiary =>
      isDark ? const Color(0xFFE57373) : AppColors.tertiary;
  static Color get borderCard =>
      isDark ? Colors.white.withValues(alpha: 0.12) : AppColors.borderCard;

  static Color get ink900 =>
      isDark ? const Color(0xFFE0E0E0) : AppColors.ink900;
  static Color get ink700 =>
      isDark ? const Color(0xFFBDBDBD) : AppColors.ink700;
  static Color get ink500 =>
      isDark ? const Color(0xFF9E9E9E) : AppColors.ink500;
  static Color get ink300 =>
      isDark ? const Color(0xFF757575) : AppColors.ink300;

  static Color get cardColor => isDark ? const Color(0xFF19221E) : Colors.white;
}
