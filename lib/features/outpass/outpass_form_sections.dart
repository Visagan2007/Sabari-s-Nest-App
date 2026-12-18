import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';

@immutable
class OutpassLeaveTypeOption {
  const OutpassLeaveTypeOption({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
}

const List<OutpassLeaveTypeOption> outpassLeaveTypes = [
  OutpassLeaveTypeOption(
    title: 'Day Out',
    subtitle: 'Return same day before 9:00 PM',
    icon: Icons.wb_sunny_rounded,
    color: Color(0xFF10B981),
  ),
  OutpassLeaveTypeOption(
    title: 'Night Out',
    subtitle: 'Overnight stay outside hostel',
    icon: Icons.nightlight_round,
    color: Color(0xFF6366F1),
  ),
  OutpassLeaveTypeOption(
    title: 'Weekend',
    subtitle: 'Trip home or multi-day leave',
    icon: Icons.weekend_rounded,
    color: Color(0xFFF59E0B),
  ),
  OutpassLeaveTypeOption(
    title: 'Emergency',
    subtitle: 'Urgent medical or family need',
    icon: Icons.emergency_rounded,
    color: Color(0xFFEF4444),
  ),
  OutpassLeaveTypeOption(
    title: 'Late Curfew',
    subtitle: 'Extended entry beyond 9:00 PM',
    icon: Icons.more_time_rounded,
    color: Color(0xFF8B5CF6),
  ),
];

const List<({String name, IconData icon})> outpassQuickDestinations = [
  (name: 'Home', icon: Icons.home_rounded),
  (name: 'City Mall', icon: Icons.local_mall_rounded),
  (name: 'Library / Campus', icon: Icons.school_rounded),
  (name: 'Hospital / Clinic', icon: Icons.local_hospital_rounded),
  (name: 'Railway Station', icon: Icons.train_rounded),
  (name: 'Nearby Cafe', icon: Icons.local_cafe_rounded),
];

const List<String> outpassQuickPurposes = [
  'Family Visit',
  'Shopping',
  'Medical Checkup',
  'Project Work',
  'Personal Work',
];

class OutpassSectionTitle extends StatelessWidget {
  const OutpassSectionTitle({
    super.key,
    required this.icon,
    required this.title,
    this.badge,
    this.badgeColor,
  });

  final IconData icon;
  final String title;
  final String? badge;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final effectiveBadgeColor = badgeColor ?? palette.brand700;

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: palette.brand700),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: palette.ink900,
                  ),
                ),
              ),
            ],
          ),
          if (badge != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: effectiveBadgeColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                badge!,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: effectiveBadgeColor,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class OutpassLeaveTypeSelector extends StatelessWidget {
  const OutpassLeaveTypeSelector({
    super.key,
    required this.selectedLeaveType,
    required this.enabled,
    required this.onSelected,
  });

  final String selectedLeaveType;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return Column(
      children: outpassLeaveTypes.map((meta) {
        final isSelected = selectedLeaveType == meta.title;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: MergeSemantics(
            child: Semantics(
              selected: isSelected,
              inMutuallyExclusiveGroup: true,
              child: BouncingButton(
                onTap: enabled
                    ? () {
                        unawaited(HapticFeedback.selectionClick());
                        onSelected(meta.title);
                      }
                    : null,
                child: AnimatedContainer(
                  duration: AppMotion.durationOf(context, AppMotion.standard),
                  curve: AppMotion.enter,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? (isDark
                              ? meta.color.withValues(alpha: 0.18)
                              : meta.color.withValues(alpha: 0.1))
                        : (isDark
                              ? const Color(0xFF141C18)
                              : palette.surface50),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? meta.color.withValues(alpha: 0.8)
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : palette.borderCard),
                      width: isSelected ? 1.4 : 1.0,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: meta.color.withValues(alpha: 0.15),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      AnimatedScale(
                        scale: isSelected ? 1.1 : 1.0,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.standard,
                        ),
                        curve: AppMotion.move,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: meta.color.withValues(
                              alpha: isSelected ? 0.25 : 0.12,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(meta.icon, size: 18, color: meta.color),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              meta.title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.w600,
                                color: palette.ink900,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              meta.subtitle,
                              style: TextStyle(
                                fontSize: 11,
                                color: isSelected
                                    ? palette.ink900
                                    : palette.ink700,
                                fontWeight: isSelected
                                    ? FontWeight.w500
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedContainer(
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.standard,
                        ),
                        curve: AppMotion.enter,
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: isSelected ? meta.color : Colors.transparent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected ? meta.color : palette.ink500,
                            width: isSelected ? 2 : 1.5,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(
                                Icons.check,
                                size: 12,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class OutpassDestinationField extends StatelessWidget {
  const OutpassDestinationField({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : palette.borderCard;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final hasText = value.text.isNotEmpty;
        return TextField(
          controller: controller,
          enabled: enabled,
          style: TextStyle(color: palette.ink900, fontSize: 14),
          decoration: InputDecoration(
            hintText: 'e.g. Phoenix Marketcity, Home, Apollo Hospital...',
            hintStyle: TextStyle(color: palette.ink500, fontSize: 13),
            prefixIcon: Icon(
              Icons.pin_drop_rounded,
              color: palette.brand700,
              size: 20,
            ),
            suffixIcon: hasText
                ? MotionPress(
                    enabled: enabled,
                    child: IconButton(
                      tooltip: 'Clear destination',
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      color: palette.ink700,
                      onPressed: enabled
                          ? () {
                              unawaited(HapticFeedback.lightImpact());
                              controller.clear();
                            }
                          : null,
                    ),
                  )
                : null,
            filled: true,
            fillColor: isDark ? const Color(0xFF141C18) : palette.surface50,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: borderColor),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: borderColor),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: palette.brand700, width: 1.5),
            ),
          ),
        );
      },
    );
  }
}

class OutpassQuickDestinationChips extends StatelessWidget {
  const OutpassQuickDestinationChips({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final current = value.text.trim().toLowerCase();
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: outpassQuickDestinations.map((dest) {
              final isCurrent = current == dest.name.toLowerCase();
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: MergeSemantics(
                  child: Semantics(
                    selected: isCurrent,
                    child: BouncingButton(
                      onTap: enabled
                          ? () {
                              unawaited(HapticFeedback.selectionClick());
                              controller.text = dest.name;
                            }
                          : null,
                      child: AnimatedContainer(
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.micro,
                        ),
                        curve: AppMotion.enter,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? palette.brand700
                              : (isDark
                                    ? const Color(0xFF1A2420)
                                    : palette.surface100),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isCurrent
                                ? palette.brand700
                                : (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : palette.borderCard),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              dest.icon,
                              size: 13,
                              color: isCurrent
                                  ? palette.onBrand
                                  : palette.brand700,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              dest.name,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isCurrent
                                    ? palette.onBrand
                                    : palette.ink700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }
}

class OutpassPurposeField extends StatelessWidget {
  const OutpassPurposeField({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.1)
        : palette.borderCard;

    return TextField(
      controller: controller,
      enabled: enabled,
      maxLines: 2,
      style: TextStyle(color: palette.ink900, fontSize: 13.5),
      decoration: InputDecoration(
        hintText: 'Brief explanation for warden approval (e.g. buying books, family dinner)...',
        hintStyle: TextStyle(color: palette.ink500, fontSize: 12.5),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Icon(
            Icons.edit_note_rounded,
            color: palette.brand700,
            size: 22,
          ),
        ),
        filled: true,
        fillColor: isDark ? const Color(0xFF141C18) : palette.surface50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: palette.brand700, width: 1.5),
        ),
      ),
    );
  }
}

class OutpassQuickPurposeTags extends StatelessWidget {
  const OutpassQuickPurposeTags({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final current = value.text.trim();
        return Wrap(
          spacing: 6,
          runSpacing: 6,
          children: outpassQuickPurposes.map((purpose) {
            final isCurrent = current == purpose;
            return MergeSemantics(
              child: Semantics(
                selected: isCurrent,
                child: BouncingButton(
                  onTap: enabled
                      ? () {
                          unawaited(HapticFeedback.selectionClick());
                          controller.text = purpose;
                        }
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? palette.brand700
                          : (isDark
                                ? const Color(0xFF1A2420)
                                : palette.surface100),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isCurrent
                            ? palette.brand700
                            : (isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : palette.borderCard),
                      ),
                    ),
                    child: Text(
                      purpose,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isCurrent ? palette.onBrand : palette.ink700,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class OutpassItineraryCard extends StatelessWidget {
  const OutpassItineraryCard({
    super.key,
    required this.depDateStr,
    required this.depTimeStr,
    required this.retDateStr,
    required this.retTimeStr,
    required this.durationStr,
    required this.isDurationValid,
    required this.enabled,
    required this.onPickDepartureDate,
    required this.onPickDepartureTime,
    required this.onPickReturnDate,
    required this.onPickReturnTime,
  });

  final String depDateStr;
  final String depTimeStr;
  final String retDateStr;
  final String retTimeStr;
  final String durationStr;
  final bool isDurationValid;
  final bool enabled;
  final VoidCallback onPickDepartureDate;
  final VoidCallback onPickDepartureTime;
  final VoidCallback onPickReturnDate;
  final VoidCallback onPickReturnTime;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : palette.surface50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDurationValid
              ? (isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : palette.borderCard)
              : palette.statusDanger.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTimelineStep(
            context: context,
            palette: palette,
            isDark: isDark,
            stepName: 'Departure',
            sublabel: 'Exit Gate',
            icon: Icons.flight_takeoff_rounded,
            iconColor: palette.brand700,
            dateStr: depDateStr,
            timeStr: depTimeStr,
            onDateTap: enabled ? onPickDepartureDate : null,
            onTimeTap: enabled ? onPickDepartureTime : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              thickness: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : palette.borderCard,
            ),
          ),
          _buildTimelineStep(
            context: context,
            palette: palette,
            isDark: isDark,
            stepName: 'Return Curfew',
            sublabel: 'Hostel Entry',
            icon: Icons.flight_land_rounded,
            iconColor: palette.statusWarning,
            dateStr: retDateStr,
            timeStr: retTimeStr,
            onDateTap: enabled ? onPickReturnDate : null,
            onTimeTap: enabled ? onPickReturnTime : null,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
            decoration: BoxDecoration(
              color: isDurationValid
                  ? (isDark
                        ? const Color(0xFF1B2820)
                        : palette.mint100.withValues(alpha: 0.7))
                  : palette.pink100,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDurationValid
                    ? palette.brand700.withValues(alpha: 0.25)
                    : palette.statusDanger.withValues(alpha: 0.4),
              ),
            ),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isDurationValid
                            ? Icons.timelapse_rounded
                            : Icons.warning_amber_rounded,
                        size: 15,
                        color: isDurationValid
                            ? palette.brand700
                            : palette.statusDanger,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Trip Duration',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: palette.ink700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: isDurationValid
                          ? (isDark
                                ? const Color(0xFF263D30)
                                : palette.brand700.withValues(alpha: 0.12))
                          : palette.statusDanger.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isDurationValid
                          ? durationStr
                          : 'Return must be after departure',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: isDurationValid
                            ? palette.brand700
                            : palette.statusDanger,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineStep({
    required BuildContext context,
    required AppPalette palette,
    required bool isDark,
    required String stepName,
    required String sublabel,
    required IconData icon,
    required Color iconColor,
    required String dateStr,
    required String timeStr,
    required VoidCallback? onDateTap,
    required VoidCallback? onTimeTap,
  }) {
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    final dateButton = BouncingButton(
      semanticLabel: '$stepName date, $dateStr',
      excludeChildSemantics: true,
      onTap: onDateTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1C2721) : palette.surface0,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : palette.borderCard,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_today_rounded, size: 13, color: iconColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                dateStr,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );

    final timeButton = BouncingButton(
      semanticLabel: '$stepName time, $timeStr',
      excludeChildSemantics: true,
      onTap: onTimeTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1C2721) : palette.surface0,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : palette.borderCard,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.access_time_rounded, size: 13, color: iconColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                timeStr,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: isDark ? 0.2 : 0.12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: iconColor.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                stepName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E2822) : palette.surface100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sublabel,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: palette.ink700,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            if (largeText || constraints.maxWidth < 240) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [dateButton, const SizedBox(height: 8), timeButton],
              );
            }
            return Row(
              children: [
                Expanded(flex: 3, child: dateButton),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: timeButton),
              ],
            );
          },
        ),
      ],
    );
  }
}

class OutpassTimingPresets extends StatelessWidget {
  const OutpassTimingPresets({
    super.key,
    required this.canUseTodayNinePm,
    required this.enabled,
    required this.onSelectNinePm,
    required this.onSelectOvernight,
    required this.onSelectWeekend,
  });

  final bool canUseTodayNinePm;
  final bool enabled;
  final VoidCallback onSelectNinePm;
  final VoidCallback onSelectOvernight;
  final VoidCallback onSelectWeekend;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _PresetChip(
            label: canUseTodayNinePm ? '⚡ Today 9 PM' : '⚡ Tomorrow 9 PM',
            enabled: enabled,
            onTap: onSelectNinePm,
          ),
          const SizedBox(width: 6),
          _PresetChip(
            label: '🌙 Overnight',
            enabled: enabled,
            onTap: onSelectOvernight,
          ),
          const SizedBox(width: 6),
          _PresetChip(
            label: '🗓️ Weekend Trip',
            enabled: enabled,
            onTap: onSelectWeekend,
          ),
        ],
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return BouncingButton(
      onTap: enabled
          ? () {
              unawaited(HapticFeedback.selectionClick());
              onTap();
            }
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1A2420) : palette.surface100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : palette.borderCard,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: palette.ink700,
          ),
        ),
      ),
    );
  }
}
