import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show BindingBase;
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

/// Scoped adaptive color tokens attached via [ThemeData.extensions] so
/// [AnimatedTheme] smoothly interpolates colors across brightness transitions.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.isDark,
    required this.surface,
    required this.surface0,
    required this.surfaceContainer,
    required this.surface50,
    required this.surface100,
    required this.brand700,
    required this.onBrand,
    required this.brand600,
    required this.brand100,
    required this.mint500,
    required this.mint100,
    required this.pink100,
    required this.statusDanger,
    required this.statusWarning,
    required this.warningBg,
    required this.accentYellow,
    required this.statusInfo,
    required this.tertiary,
    required this.borderCard,
    required this.ink900,
    required this.ink700,
    required this.ink500,
    required this.ink300,
    required this.cardColor,
  });

  final bool isDark;
  final Color surface;
  final Color surface0;
  final Color surfaceContainer;
  final Color surface50;
  final Color surface100;
  final Color brand700;
  final Color onBrand;
  final Color brand600;
  final Color brand100;
  final Color mint500;
  final Color mint100;
  final Color pink100;
  final Color statusDanger;
  final Color statusWarning;
  final Color warningBg;
  final Color accentYellow;
  final Color statusInfo;
  final Color tertiary;
  final Color borderCard;
  final Color ink900;
  final Color ink700;
  final Color ink500;
  final Color ink300;
  final Color cardColor;

  static const AppPalette light = AppPalette(
    isDark: false,
    surface: AppColors.surface,
    surface0: AppColors.surface0,
    surfaceContainer: AppColors.surfaceContainer,
    surface50: AppColors.surface50,
    surface100: AppColors.surface100,
    brand700: AppColors.brand700,
    onBrand: Colors.white,
    brand600: AppColors.brand600,
    brand100: AppColors.brand100,
    mint500: AppColors.mint500,
    mint100: AppColors.mint100,
    pink100: AppColors.pink100,
    statusDanger: AppColors.statusDanger,
    statusWarning: AppColors.statusWarning,
    warningBg: AppColors.warningBg,
    accentYellow: AppColors.accentYellow,
    statusInfo: AppColors.statusInfo,
    tertiary: AppColors.tertiary,
    borderCard: AppColors.borderCard,
    ink900: AppColors.ink900,
    ink700: AppColors.ink700,
    ink500: AppColors.ink500,
    ink300: AppColors.ink300,
    cardColor: Colors.white,
  );

  static const AppPalette dark = AppPalette(
    isDark: true,
    surface: Color(0xFF131514),
    surface0: Color(0xFF171C19),
    surfaceContainer: Color(0xFF2B3A33),
    surface50: Color(0xFF1E2924),
    surface100: Color(0xFF24312B),
    brand700: Color(0xFF81C784),
    onBrand: Color(0xFF183D34),
    brand600: Color(0xFF66BB6A),
    brand100: Color(0xFF152420),
    mint500: Color(0xFF81C784),
    mint100: Color(0xFF182A24),
    pink100: Color(0xFF3E1C1F),
    statusDanger: Color(0xFFF28B82),
    statusWarning: Color(0xFFFFCA28),
    warningBg: Color(0xFF332A1C),
    accentYellow: Color(0xFFFFD54F),
    statusInfo: Color(0xFF64B5F6),
    tertiary: Color(0xFFF28B82),
    borderCard: Color(0x1FFFFFFF),
    ink900: Color(0xFFE6EBE8),
    ink700: Color(0xFFC5CCC8),
    ink500: Color(0xFFAAB2AE),
    ink300: Color(0xFF9CA6A1),
    cardColor: Color(0xFF19221E),
  );

  static AppPalette? maybeOf(BuildContext context) =>
      Theme.of(context).extension<AppPalette>();

  /// Resolves the scoped palette from [Theme.of], falling back cleanly when a
  /// test or host widget omits [buildAppTheme].
  static AppPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppPalette>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppPalette copyWith({
    bool? isDark,
    Color? surface,
    Color? surface0,
    Color? surfaceContainer,
    Color? surface50,
    Color? surface100,
    Color? brand700,
    Color? onBrand,
    Color? brand600,
    Color? brand100,
    Color? mint500,
    Color? mint100,
    Color? pink100,
    Color? statusDanger,
    Color? statusWarning,
    Color? warningBg,
    Color? accentYellow,
    Color? statusInfo,
    Color? tertiary,
    Color? borderCard,
    Color? ink900,
    Color? ink700,
    Color? ink500,
    Color? ink300,
    Color? cardColor,
  }) => AppPalette(
    isDark: isDark ?? this.isDark,
    surface: surface ?? this.surface,
    surface0: surface0 ?? this.surface0,
    surfaceContainer: surfaceContainer ?? this.surfaceContainer,
    surface50: surface50 ?? this.surface50,
    surface100: surface100 ?? this.surface100,
    brand700: brand700 ?? this.brand700,
    onBrand: onBrand ?? this.onBrand,
    brand600: brand600 ?? this.brand600,
    brand100: brand100 ?? this.brand100,
    mint500: mint500 ?? this.mint500,
    mint100: mint100 ?? this.mint100,
    pink100: pink100 ?? this.pink100,
    statusDanger: statusDanger ?? this.statusDanger,
    statusWarning: statusWarning ?? this.statusWarning,
    warningBg: warningBg ?? this.warningBg,
    accentYellow: accentYellow ?? this.accentYellow,
    statusInfo: statusInfo ?? this.statusInfo,
    tertiary: tertiary ?? this.tertiary,
    borderCard: borderCard ?? this.borderCard,
    ink900: ink900 ?? this.ink900,
    ink700: ink700 ?? this.ink700,
    ink500: ink500 ?? this.ink500,
    ink300: ink300 ?? this.ink300,
    cardColor: cardColor ?? this.cardColor,
  );

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      surface: Color.lerp(surface, other.surface, t)!,
      surface0: Color.lerp(surface0, other.surface0, t)!,
      surfaceContainer: Color.lerp(
        surfaceContainer,
        other.surfaceContainer,
        t,
      )!,
      surface50: Color.lerp(surface50, other.surface50, t)!,
      surface100: Color.lerp(surface100, other.surface100, t)!,
      brand700: Color.lerp(brand700, other.brand700, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      brand600: Color.lerp(brand600, other.brand600, t)!,
      brand100: Color.lerp(brand100, other.brand100, t)!,
      mint500: Color.lerp(mint500, other.mint500, t)!,
      mint100: Color.lerp(mint100, other.mint100, t)!,
      pink100: Color.lerp(pink100, other.pink100, t)!,
      statusDanger: Color.lerp(statusDanger, other.statusDanger, t)!,
      statusWarning: Color.lerp(statusWarning, other.statusWarning, t)!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      accentYellow: Color.lerp(accentYellow, other.accentYellow, t)!,
      statusInfo: Color.lerp(statusInfo, other.statusInfo, t)!,
      tertiary: Color.lerp(tertiary, other.tertiary, t)!,
      borderCard: Color.lerp(borderCard, other.borderCard, t)!,
      ink900: Color.lerp(ink900, other.ink900, t)!,
      ink700: Color.lerp(ink700, other.ink700, t)!,
      ink500: Color.lerp(ink500, other.ink500, t)!,
      ink300: Color.lerp(ink300, other.ink300, t)!,
      cardColor: Color.lerp(cardColor, other.cardColor, t)!,
    );
  }
}

/// One set of Material defaults for both resident and staff workflows.
/// Roboto is bundled with the app, so web and native use the same text metrics.
ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final palette = dark ? AppPalette.dark : AppPalette.light;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.brand700,
        brightness: brightness,
        primary: palette.brand700,
        onPrimary: palette.onBrand,
        surface: dark ? palette.surface : AppColors.surface0,
        onSurface: palette.ink900,
      ).copyWith(
        surfaceContainerLowest: palette.cardColor,
        surfaceContainerLow: palette.surface50,
        surfaceContainer: palette.surface100,
        surfaceContainerHigh: palette.surfaceContainer,
        outlineVariant: palette.borderCard,
        onSurfaceVariant: palette.ink500,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Roboto',
    colorScheme: scheme,
    cardColor: palette.cardColor,
    scaffoldBackgroundColor: palette.surface,
    extensions: <ThemeExtension<dynamic>>[palette],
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

/// The default light palette. Use [AppPalette.of] or [ThemeColors] for adaptive colors.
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

bool _initialPlatformDarkBrightness() {
  if (BindingBase.debugBindingType() != null) {
    try {
      return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark;
    } catch (_) {
      return false;
    }
  }
  try {
    return PlatformDispatcher.instance.platformBrightness == Brightness.dark;
  } catch (_) {
    return false;
  }
}

/// Effective brightness, including when the app follows the device theme.
final ValueNotifier<bool> isBlackAndWhiteTheme = ValueNotifier<bool>(
  _initialPlatformDarkBrightness(),
);

/// The user's selected theme mode.
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier<ThemeMode>(
  ThemeMode.system,
);

class ThemeColors {
  static bool get isDark => isBlackAndWhiteTheme.value;
  static AppPalette get _current => isDark ? AppPalette.dark : AppPalette.light;

  static Color get surface => _current.surface;
  static Color get surface0 => _current.surface0;
  static Color get surfaceContainer => _current.surfaceContainer;
  static Color get surface50 => _current.surface50;
  static Color get surface100 => _current.surface100;

  static Color get brand700 => _current.brand700;
  static Color get onBrand => _current.onBrand;
  static Color get brand600 => _current.brand600;
  static Color get brand100 => _current.brand100;

  static Color get mint500 => _current.mint500;
  static Color get mint100 => _current.mint100;

  static Color get pink100 => _current.pink100;

  static Color get statusDanger => _current.statusDanger;
  static Color get statusWarning => _current.statusWarning;
  static Color get warningBg => _current.warningBg;

  static Color get accentYellow => _current.accentYellow;
  static Color get statusInfo => _current.statusInfo;

  static Color get tertiary => _current.tertiary;
  static Color get borderCard => _current.borderCard;

  static Color get ink900 => _current.ink900;
  static Color get ink700 => _current.ink700;
  static Color get ink500 => _current.ink500;
  static Color get ink300 => _current.ink300;

  static Color get cardColor => _current.cardColor;
}
