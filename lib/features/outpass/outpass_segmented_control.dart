import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';

class OutpassSegmentedControl extends StatelessWidget {
  const OutpassSegmentedControl({
    super.key,
    required this.selectedTab,
    required this.isAdmin,
    required this.activeCount,
    required this.pastCount,
    required this.onTabSelected,
  });

  final int selectedTab;
  final bool isAdmin;
  final int activeCount;
  final int pastCount;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final tabCount = isAdmin ? 2 : 3;
    final visualIndex = isAdmin
        ? (selectedTab == 2 ? 1 : 0)
        : selectedTab.clamp(0, 2);
    final alignX = tabCount <= 1
        ? 0.0
        : -1.0 + (2.0 * visualIndex) / (tabCount - 1);

    return Container(
      color: palette.surface0,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.emphasized),
        curve: AppMotion.move,
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF141C18) : palette.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.05),
            width: 1,
          ),
        ),
        child: IntrinsicHeight(
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedAlign(
                    duration: AppMotion.durationOf(
                      context,
                      AppMotion.emphasized,
                    ),
                    curve: AppMotion.move,
                    alignment: AlignmentDirectional(alignX, 0.0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / tabCount,
                      heightFactor: 1.0,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: AnimatedContainer(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            gradient: isDark
                                ? const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color(0xFF26332C),
                                      Color(0xFF1A2420),
                                    ],
                                  )
                                : null,
                            color: isDark ? null : palette.surface0,
                            border: Border.all(
                              color: palette.brand700.withValues(
                                alpha: isDark ? 0.45 : 0.25,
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
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SegmentTab(
                    title: 'Active Pass',
                    icon: Icons.badge_rounded,
                    iconTurns: 0.05,
                    isActive: selectedTab == 0,
                    badgeCount: activeCount > 0 ? activeCount : null,
                    showLiveDot: activeCount > 0,
                    onTap: () => onTabSelected(0),
                  ),
                  if (!isAdmin)
                    _SegmentTab(
                      title: 'New Request',
                      icon: Icons.add_circle_outline_rounded,
                      iconTurns: 0.25,
                      isActive: selectedTab == 1,
                      onTap: () => onTabSelected(1),
                    ),
                  _SegmentTab(
                    title: 'Past History',
                    icon: Icons.history_rounded,
                    iconTurns: -0.25,
                    isActive: selectedTab == 2,
                    badgeCount: pastCount > 0 ? pastCount : null,
                    onTap: () => onTabSelected(2),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.title,
    required this.icon,
    required this.iconTurns,
    required this.isActive,
    required this.onTap,
    this.badgeCount,
    this.showLiveDot = false,
  });

  final String title;
  final IconData icon;
  final double iconTurns;
  final bool isActive;
  final int? badgeCount;
  final bool showLiveDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final baseStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();

    return Expanded(
      child: MergeSemantics(
        child: Semantics(
          selected: isActive,
          inMutuallyExclusiveGroup: true,
          child: BouncingButton(
            minTapTargetSize: const Size(48, 48),
            focusBorderRadius: BorderRadius.circular(10),
            onTap: () {
              if (!isActive) {
                unawaited(HapticFeedback.selectionClick());
                onTap();
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedRotation(
                        turns: isActive ? iconTurns : 0.0,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.emphasized,
                        ),
                        curve: AppMotion.move,
                        child: AnimatedScale(
                          scale: isActive ? 1.08 : 0.95,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.move,
                          child: Icon(
                            icon,
                            size: 14,
                            color: isActive ? palette.brand700 : palette.ink700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedDefaultTextStyle(
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.standard,
                        ),
                        curve: AppMotion.enter,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: baseStyle.copyWith(
                          fontSize: 11,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.w500,
                          letterSpacing: -0.15,
                          color: isActive ? palette.ink900 : palette.ink700,
                        ),
                        child: Text(title),
                      ),
                      if (badgeCount != null) ...[
                        const SizedBox(width: 4),
                        AnimatedContainer(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? palette.brand700
                                : palette.mint100,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color:
                                  (isActive
                                          ? palette.onBrand
                                          : palette.brand700)
                                      .withValues(alpha: 0.25),
                              width: 0.8,
                            ),
                            boxShadow: isActive
                                ? [
                                    BoxShadow(
                                      color: palette.brand700.withValues(
                                        alpha: 0.25,
                                      ),
                                      blurRadius: 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              '$badgeCount',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: isActive
                                    ? palette.onBrand
                                    : palette.brand700,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                      ] else if (showLiveDot) ...[
                        const SizedBox(width: 4),
                        Container(
                          width: 5.5,
                          height: 5.5,
                          decoration: BoxDecoration(
                            color: palette.brand700,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: palette.brand700.withValues(alpha: 0.6),
                                blurRadius: 3,
                                spreadRadius: 0.5,
                              ),
                            ],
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
    );
  }
}
