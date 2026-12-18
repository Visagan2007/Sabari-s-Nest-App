import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';

class TicketsSegmentedControl extends StatelessWidget {
  const TicketsSegmentedControl({
    super.key,
    required this.selectedTab,
    required this.activeCount,
    required this.onTabSelected,
  });

  final int selectedTab;
  final int? activeCount;
  final ValueChanged<int> onTabSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return Container(
      color: palette.surface0,
      padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 8),
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.standard),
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
                    alignment: selectedTab == 0
                        ? AlignmentDirectional.centerStart
                        : AlignmentDirectional.centerEnd,
                    child: FractionallySizedBox(
                      widthFactor: 0.5,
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
                            color: isDark ? null : Colors.white,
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
                  _TicketsSegmentTab(
                    title: 'Active Complaints',
                    icon: Icons.pending_actions_rounded,
                    iconTurns: 0.05,
                    isActive: selectedTab == 0,
                    badgeCount: (activeCount ?? 0) > 0 ? activeCount : null,
                    onTap: () => _select(0),
                  ),
                  _TicketsSegmentTab(
                    title: 'Raise Ticket',
                    icon: Icons.add_circle_outline_rounded,
                    iconTurns: 0.25,
                    isActive: selectedTab == 1,
                    onTap: () => _select(1),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _select(int index) {
    if (selectedTab == index) return;
    unawaited(HapticFeedback.selectionClick());
    onTabSelected(index);
  }
}

class _TicketsSegmentTab extends StatelessWidget {
  const _TicketsSegmentTab({
    required this.title,
    required this.icon,
    required this.iconTurns,
    required this.isActive,
    required this.onTap,
    this.badgeCount,
  });

  final String title;
  final IconData icon;
  final double iconTurns;
  final bool isActive;
  final int? badgeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final baseStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    final semanticLabel = badgeCount == null ? title : '$title, $badgeCount';

    return Expanded(
      child: BouncingButton(
        minTapTargetSize: const Size(48, 48),
        focusBorderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Semantics(
          selected: isActive,
          inMutuallyExclusiveGroup: true,
          label: semanticLabel,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 2,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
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
                              color: isActive
                                  ? palette.brand700
                                  : palette.ink700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: AnimatedDefaultTextStyle(
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.enter,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            style: baseStyle.copyWith(
                              fontSize: 11.5,
                              fontWeight: isActive
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              letterSpacing: -0.15,
                              color: isActive
                                  ? (isDark ? Colors.white : palette.ink900)
                                  : palette.ink700,
                            ),
                            child: Text(title),
                          ),
                        ),
                      ],
                    ),
                    if (badgeCount != null)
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
                          color: isActive ? palette.brand700 : palette.mint100,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (isActive ? Colors.white : palette.brand700)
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
