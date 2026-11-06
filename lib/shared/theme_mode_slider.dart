import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/motion.dart';
import '../core/app_theme.dart';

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
    if (AppMotion.reducedOf(context)) _animController.value = 1;
  }

  @override
  void didUpdateWidget(ThemeModeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentMode != _activeMode) {
      final startVal = _slideAnimation.value;
      final endVal = _modeToValue(widget.currentMode);

      _slideAnimation = Tween<double>(
        begin: startVal,
        end: endVal,
      ).chain(CurveTween(curve: AppMotion.move)).animate(_animController);
      if (AppMotion.reducedOf(context)) {
        _animController.value = 1;
      } else {
        _animController.forward(from: 0.0);
      }
      _activeMode = widget.currentMode;
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _selectMode(ThemeMode mode) {
    if (_activeMode == mode) return;

    HapticFeedback.selectionClick();

    final startVal = _slideAnimation.value;
    final endVal = _modeToValue(mode);

    _slideAnimation = Tween<double>(
      begin: startVal,
      end: endVal,
    ).chain(CurveTween(curve: AppMotion.move)).animate(_animController);
    if (AppMotion.reducedOf(context)) {
      _animController.value = 1;
    } else {
      _animController.forward(from: 0.0);
    }

    setState(() {
      _activeMode = mode;
    });

    widget.onModeChanged?.call(mode);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeColors.isDark;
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
                  color: ThemeColors.ink900,
                ),
              ),
            ),
            const SizedBox(width: 8),
            MotionSwitcher(child: _buildStatusBadge(_activeMode, isDark)),
          ],
        ),
        const SizedBox(height: 12),

        // Slider Container
        AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.standard),
          curve: AppMotion.move,
          height: stackLabels ? 32 + labelSize * 2.4 : 46,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF141C18) : ThemeColors.surface100,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05),
              width: 1,
            ),
          ),
          child: Stack(
            children: [
              // Controller-Driven Sliding Pill with Physics Overshoot
              AnimatedBuilder(
                animation: _slideAnimation,
                builder: (context, _) {
                  // _slideAnimation.value ranges from 0.0 to 2.0
                  // Alignment X ranges from -1.0 to 1.0
                  final alignX = _slideAnimation.value - 1.0;

                  return Align(
                    alignment: Alignment(alignX, 0.0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / 3,
                      heightFactor: 1.0,
                      child: Padding(
                        padding: const EdgeInsets.all(4.0),
                        child: AnimatedContainer(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          decoration: _getIndicatorDecoration(
                            _activeMode,
                            isDark,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),

              // Interactive Segment Options (Clean, Direct Tap)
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
                    ),
                    _buildTabItem(
                      title: 'Dark',
                      mode: ThemeMode.dark,
                      icon: Icons.nightlight_round,
                      activeColor: const Color(0xFF81C784),
                      turns: -0.06,
                    ),
                    _buildTabItem(
                      title: 'System',
                      mode: ThemeMode.system,
                      icon: Icons.brightness_auto_rounded,
                      activeColor: ThemeColors.brand700,
                      turns: 0.5,
                    ),
                  ],
                ),
              ),
            ],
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
        textColor = const Color(0xFF66BB6A);
        label = 'Dark';
        icon = Icons.nightlight_round;
        break;
      case ThemeMode.system:
        badgeColor = isDark ? const Color(0xFF19252B) : const Color(0xFFE0F2FE);
        textColor = const Color(0xFF0284C7);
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

  BoxDecoration _getIndicatorDecoration(ThemeMode mode, bool isDark) {
    final borderRadius = BorderRadius.circular(10);

    if (mode == ThemeMode.dark) {
      return BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            isDark ? const Color(0xFF26332C) : const Color(0xFF2A3630),
            isDark ? const Color(0xFF1A2420) : const Color(0xFF1D2622),
          ],
        ),
        border: Border.all(
          color: const Color(0xFF81C784).withValues(alpha: 0.4),
          width: 1.2,
        ),
        boxShadow: [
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
        ],
      );
    } else if (mode == ThemeMode.light) {
      return BoxDecoration(
        borderRadius: borderRadius,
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
    } else {
      // System
      return BoxDecoration(
        borderRadius: borderRadius,
        color: isDark ? const Color(0xFF242E28) : Colors.white,
        border: Border.all(
          color: ThemeColors.brand700.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
          BoxShadow(
            color: ThemeColors.brand700.withValues(alpha: 0.15),
            blurRadius: 6,
            spreadRadius: 0.5,
          ),
        ],
      );
    }
  }

  Widget _buildTabItem({
    required String title,
    required ThemeMode mode,
    required IconData icon,
    required Color activeColor,
    required double turns,
  }) {
    final isSelected = _activeMode == mode;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: MotionPress(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            onTap: () => _selectMode(mode),
            child: AnimatedOpacity(
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.enter,
              opacity: isSelected ? 1.0 : 0.6,
              child: Center(
                child: Flex(
                  direction: MediaQuery.textScalerOf(context).scale(12) > 16
                      ? Axis.vertical
                      : Axis.horizontal,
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
                          color: isSelected ? activeColor : ThemeColors.ink500,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: MediaQuery.textScalerOf(context).scale(12) > 16
                          ? 0
                          : 6,
                      height: MediaQuery.textScalerOf(context).scale(12) > 16
                          ? 4
                          : 0,
                    ),

                    // Animated Label with Dynamic Contrast
                    Flexible(
                      child: AnimatedDefaultTextStyle(
                        curve: AppMotion.enter,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.standard,
                        ),
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.w500,
                          fontSize: 12,
                          color: isSelected
                              ? (ThemeColors.isDark
                                    ? Colors.white
                                    : ThemeColors.ink900)
                              : ThemeColors.ink500,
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
    );
  }
}
