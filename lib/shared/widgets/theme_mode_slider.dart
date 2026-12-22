import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';

class ThemeModeSlider extends StatefulWidget {
  final ThemeMode currentMode;
  final ValueChanged<ThemeMode>? onModeChanged;

  const ThemeModeSlider({
    super.key,
    required this.currentMode,
    this.onModeChanged,
  });

  @override
  State<ThemeModeSlider> createState() => _ThemeModeSliderState();
}

class _ThemeModeSliderState extends State<ThemeModeSlider>
    with SingleTickerProviderStateMixin {
  late ThemeMode _activeMode;
  late AnimationController _animController;
  late Animation<double> _slideAnimation;
  final ValueNotifier<double?> _dragValue = ValueNotifier<double?>(null);
  late final Listenable _indicatorListenable = Listenable.merge([
    _animController,
    _dragValue,
  ]);
  TextDirection? _dragDirection;

  double _modeToValue(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 0.0;
      case ThemeMode.dark:
        return 1.0;
      case ThemeMode.system:
        return 2.0;
    }
  }

  ThemeMode _valueToMode(int index) {
    switch (index) {
      case 0:
        return ThemeMode.light;
      case 1:
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  void initState() {
    super.initState();
    _activeMode = widget.currentMode;
    final initialVal = _modeToValue(_activeMode);

    _animController = AnimationController(
      vsync: this,
      duration: AppMotion.emphasized,
    );

    _slideAnimation = Tween<double>(
      begin: initialVal,
      end: initialVal,
    ).chain(CurveTween(curve: AppMotion.move)).animate(_animController);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animController.duration = AppMotion.durationOf(
      context,
      AppMotion.emphasized,
    );
    if (_dragValue.value != null &&
        _dragDirection != Directionality.of(context)) {
      _dragValue.value = null;
    }
    if (AppMotion.reducedOf(context)) _animController.value = 1;
  }

  void _animateTo(double startVal, double endVal) {
    _slideAnimation = Tween<double>(
      begin: startVal,
      end: endVal,
    ).chain(CurveTween(curve: AppMotion.move)).animate(_animController);
    if (AppMotion.reducedOf(context)) {
      _animController.value = 1;
    } else {
      _animController.forward(from: 0.0);
    }
  }

  @override
  void didUpdateWidget(ThemeModeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onModeChanged == null && _dragValue.value != null) {
      _dragValue.value = null;
    }
    if (widget.currentMode != _activeMode) {
      _animateTo(_slideAnimation.value, _modeToValue(widget.currentMode));
      _activeMode = widget.currentMode;
    }
  }

  @override
  void dispose() {
    _dragValue.dispose();
    _animController.dispose();
    super.dispose();
  }

  void _selectMode(ThemeMode mode) {
    if (widget.onModeChanged == null || _activeMode == mode) return;

    HapticFeedback.selectionClick();
    _animateTo(_slideAnimation.value, _modeToValue(mode));

    setState(() {
      _activeMode = mode;
    });

    widget.onModeChanged!(mode);
  }

  void _handleDragEnd(DragEndDetails details, bool isRtl) {
    final dragVal = _dragValue.value;
    if (dragVal == null) return;
    _dragValue.value = null;

    final sign = isRtl ? -1.0 : 1.0;
    final velocityBoost = ((details.primaryVelocity ?? 0) * sign / 1000).clamp(
      -0.45,
      0.45,
    );
    final targetIndex = (dragVal + velocityBoost).round().clamp(0, 2);
    final targetMode = _valueToMode(targetIndex);
    _animateTo(dragVal, _modeToValue(targetMode));

    if (widget.onModeChanged != null && targetMode != _activeMode) {
      HapticFeedback.selectionClick();
      setState(() {
        _activeMode = targetMode;
      });
      widget.onModeChanged!(targetMode);
    }
  }

  void _handleDragCancel() {
    final dragVal = _dragValue.value;
    if (dragVal == null) return;
    _dragValue.value = null;
    _animateTo(dragVal, _modeToValue(_activeMode));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final enabled = widget.onModeChanged != null;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final labelSize = MediaQuery.textScalerOf(context).scale(12);
    final stackLabels = labelSize > 16;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header with Animated Mode Status Badge
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'App Theme Mode',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: palette.ink900,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ExcludeSemantics(
              child: MotionSwitcher(
                child: _buildStatusBadge(_activeMode, isDark),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Slider Container
        AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.standard),
          curve: AppMotion.move,
          height: stackLabels ? math.max(50.0, 34 + labelSize * 2.4) : 50.0,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF141C18) : palette.surface100,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05),
              width: 1,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: !enabled
                  ? null
                  : (_) {
                      _animController.stop();
                      _dragDirection = Directionality.of(context);
                      _dragValue.value = _slideAnimation.value;
                    },
              onHorizontalDragUpdate: !enabled
                  ? null
                  : (details) {
                      final current = _dragValue.value;
                      if (current == null || constraints.maxWidth <= 0) return;
                      final laneWidth = constraints.maxWidth / 3;
                      final sign = isRtl ? -1.0 : 1.0;
                      _dragValue.value =
                          (current + details.delta.dx * sign / laneWidth).clamp(
                            0.0,
                            2.0,
                          );
                    },
              onHorizontalDragEnd: !enabled
                  ? null
                  : (details) => _handleDragEnd(details, isRtl),
              onHorizontalDragCancel: !enabled ? null : _handleDragCancel,
              child: Stack(
                children: [
                  // Controller-Driven Sliding Pill
                  AnimatedBuilder(
                    animation: _indicatorListenable,
                    builder: (context, _) {
                      final value = _dragValue.value ?? _slideAnimation.value;
                      final alignX = value - 1.0;
                      final previewMode = _valueToMode(
                        value.round().clamp(0, 2),
                      );

                      return Align(
                        alignment: AlignmentDirectional(alignX, 0.0),
                        child: FractionallySizedBox(
                          widthFactor: 1 / 3,
                          heightFactor: 1.0,
                          child: Padding(
                            padding: const EdgeInsets.all(4.0),
                            child: AnimatedContainer(
                              duration: _dragValue.value != null
                                  ? Duration.zero
                                  : AppMotion.durationOf(
                                      context,
                                      AppMotion.standard,
                                    ),
                              curve: AppMotion.enter,
                              decoration: _getIndicatorDecoration(
                                previewMode,
                                isDark,
                                palette,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),

                  // Interactive Segment Options
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildTabItem(
                          title: 'Light',
                          mode: ThemeMode.light,
                          icon: Icons.wb_sunny_rounded,
                          activeColor: const Color(0xFFF59E0B),
                          turns: 0.25,
                          enabled: enabled,
                          isDark: isDark,
                          palette: palette,
                          stackLabels: stackLabels,
                        ),
                        _buildTabItem(
                          title: 'Dark',
                          mode: ThemeMode.dark,
                          icon: Icons.nightlight_round,
                          activeColor: const Color(0xFF81C784),
                          turns: -0.06,
                          enabled: enabled,
                          isDark: isDark,
                          palette: palette,
                          stackLabels: stackLabels,
                        ),
                        _buildTabItem(
                          title: 'System',
                          mode: ThemeMode.system,
                          icon: Icons.brightness_auto_rounded,
                          activeColor: palette.brand700,
                          turns: 0.5,
                          enabled: enabled,
                          isDark: isDark,
                          palette: palette,
                          stackLabels: stackLabels,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(ThemeMode mode, bool isDark) {
    Color badgeColor;
    Color textColor;
    String label;
    IconData icon;

    switch (mode) {
      case ThemeMode.light:
        badgeColor = const Color(0xFFFEF3C7);
        textColor = const Color(0xFFB45309);
        label = 'Light';
        icon = Icons.wb_sunny_rounded;
        break;
      case ThemeMode.dark:
        badgeColor = isDark ? const Color(0xFF1E2D25) : const Color(0xFFE8F5E9);
        textColor = isDark ? const Color(0xFF81C784) : const Color(0xFF2E7D32);
        label = 'Dark';
        icon = Icons.nightlight_round;
        break;
      case ThemeMode.system:
        badgeColor = isDark ? const Color(0xFF19252B) : const Color(0xFFE0F2FE);
        textColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0369A1);
        label = 'System';
        icon = Icons.brightness_auto_rounded;
        break;
    }

    return Container(
      key: ValueKey(mode),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: textColor.withValues(alpha: 0.2), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: textColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }

  static const BorderRadius _indicatorRadius = BorderRadius.all(
    Radius.circular(10),
  );
  static const LinearGradient _darkGradientDarkTheme = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF26332C), Color(0xFF1A2420)],
  );
  static const LinearGradient _darkGradientLightTheme = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF2A3630), Color(0xFF1D2622)],
  );
  static final Border _darkBorder = Border.all(
    color: const Color(0xFF81C784).withValues(alpha: 0.4),
    width: 1.2,
  );
  static final List<BoxShadow> _darkShadows = [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.45),
      blurRadius: 8,
      offset: const Offset(0, 2),
    ),
    BoxShadow(
      color: const Color(0xFF81C784).withValues(alpha: 0.18),
      blurRadius: 6,
      spreadRadius: 0.5,
    ),
  ];
  static final BoxDecoration _darkDecorationDarkTheme = BoxDecoration(
    borderRadius: _indicatorRadius,
    gradient: _darkGradientDarkTheme,
    border: _darkBorder,
    boxShadow: _darkShadows,
  );
  static final BoxDecoration _darkDecorationLightTheme = BoxDecoration(
    borderRadius: _indicatorRadius,
    gradient: _darkGradientLightTheme,
    border: _darkBorder,
    boxShadow: _darkShadows,
  );
  static final BoxDecoration _lightDecoration = BoxDecoration(
    borderRadius: _indicatorRadius,
    color: Colors.white,
    border: Border.all(
      color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
      width: 1.2,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.08),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
      BoxShadow(
        color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
        blurRadius: 6,
        spreadRadius: 0.5,
      ),
    ],
  );
  static final BoxShadow _systemBaseShadowDark = BoxShadow(
    color: Colors.black.withValues(alpha: 0.35),
    blurRadius: 8,
    offset: const Offset(0, 2),
  );
  static final BoxShadow _systemBaseShadowLight = BoxShadow(
    color: Colors.black.withValues(alpha: 0.08),
    blurRadius: 8,
    offset: const Offset(0, 2),
  );
  static final BoxDecoration _systemDecorationDarkDefault =
      _buildSystemDecoration(true, AppPalette.dark.brand700);
  static final BoxDecoration _systemDecorationLightDefault =
      _buildSystemDecoration(false, AppPalette.light.brand700);

  bool? _cachedSystemIsDark;
  Color? _cachedSystemBrand700;
  BoxDecoration? _cachedSystemDecoration;

  static BoxDecoration _buildSystemDecoration(bool isDark, Color brand700) =>
      BoxDecoration(
        borderRadius: _indicatorRadius,
        color: isDark ? const Color(0xFF242E28) : Colors.white,
        border: Border.all(color: brand700.withValues(alpha: 0.35), width: 1.2),
        boxShadow: [
          isDark ? _systemBaseShadowDark : _systemBaseShadowLight,
          BoxShadow(
            color: brand700.withValues(alpha: 0.15),
            blurRadius: 6,
            spreadRadius: 0.5,
          ),
        ],
      );

  BoxDecoration _getIndicatorDecoration(
    ThemeMode mode,
    bool isDark,
    AppPalette palette,
  ) {
    if (mode == ThemeMode.dark) {
      return isDark ? _darkDecorationDarkTheme : _darkDecorationLightTheme;
    }
    if (mode == ThemeMode.light) {
      return _lightDecoration;
    }
    final brand700 = palette.brand700;
    if (isDark && brand700 == AppPalette.dark.brand700) {
      return _systemDecorationDarkDefault;
    }
    if (!isDark && brand700 == AppPalette.light.brand700) {
      return _systemDecorationLightDefault;
    }
    if (_cachedSystemDecoration != null &&
        _cachedSystemIsDark == isDark &&
        _cachedSystemBrand700 == brand700) {
      return _cachedSystemDecoration!;
    }
    _cachedSystemIsDark = isDark;
    _cachedSystemBrand700 = brand700;
    return _cachedSystemDecoration = _buildSystemDecoration(isDark, brand700);
  }

  Widget _buildTabItem({
    required String title,
    required ThemeMode mode,
    required IconData icon,
    required Color activeColor,
    required double turns,
    required bool enabled,
    required bool isDark,
    required AppPalette palette,
    required bool stackLabels,
  }) {
    final isSelected = _activeMode == mode;
    final pillIsDark =
        mode == ThemeMode.dark || (mode == ThemeMode.system && isDark);
    final selectedTextColor = pillIsDark
        ? Colors.white
        : AppPalette.light.ink900;
    final baseStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();

    return Expanded(
      child: MergeSemantics(
        child: Semantics(
          button: true,
          enabled: enabled,
          selected: isSelected,
          inMutuallyExclusiveGroup: true,
          child: Material(
            color: Colors.transparent,
            child: MotionPress(
              enabled: enabled,
              child: InkWell(
                borderRadius: _indicatorRadius,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                hoverColor: Colors.transparent,
                onTap: enabled ? () => _selectMode(mode) : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(
                    child: Flex(
                      direction: stackLabels ? Axis.vertical : Axis.horizontal,
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Animated Icon with Rotation & Spring Scale Pop
                        AnimatedRotation(
                          turns: isSelected ? turns : 0.0,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.emphasized,
                          ),
                          curve: AppMotion.move,
                          child: AnimatedScale(
                            scale: isSelected ? 1.15 : 0.95,
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.move,
                            child: Icon(
                              icon,
                              size: 16,
                              color: isSelected ? activeColor : palette.ink500,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: stackLabels ? 0 : 6,
                          height: stackLabels ? 4 : 0,
                        ),

                        // Animated Label with Dynamic Contrast
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            curve: AppMotion.enter,
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            style: baseStyle.copyWith(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              fontSize: 12,
                              color: isSelected
                                  ? selectedTextColor
                                  : palette.ink500,
                            ),
                            child: Text(
                              title,
                              maxLines: 2,
                              textAlign: TextAlign.center,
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
      ),
    );
  }
}
