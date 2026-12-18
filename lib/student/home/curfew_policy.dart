import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';

/// Shared curfew schedule and resident-facing copy across student screens.
abstract final class StudentCurfew {
  static const int hour = 21;
  static const int minute = 30;
  static const String timeLabel = '9:30 PM';
  static const String profileWindowLabel = 'Curfew Window: $timeLabel';
  static const String sosNotice =
      'Gate curfew is $timeLabel. Transit delay? Call warden desk immediately.';
}

@immutable
class HomeCurfewBadgeData {
  const HomeCurfewBadgeData({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData icon;

  factory HomeCurfewBadgeData.forTime(DateTime now, AppPalette palette) {
    final curfewTarget = TimeService.istWallClock(
      now.year,
      now.month,
      now.day,
      StudentCurfew.hour,
      StudentCurfew.minute,
    );
    if (!now.isAfter(curfewTarget)) {
      final diff = curfewTarget.difference(now);
      if (diff.inHours < 2) {
        final minutes = diff.inMinutes;
        final text = minutes >= 60
            ? 'Curfew in 1h ${minutes % 60}m'
            : 'Curfew in ${minutes}m';
        return HomeCurfewBadgeData(
          label: text,
          backgroundColor: palette.warningBg,
          foregroundColor: palette.statusWarning,
          icon: Icons.warning_amber_rounded,
        );
      }
      return HomeCurfewBadgeData(
        label: 'Curfew: ${StudentCurfew.timeLabel}',
        backgroundColor: palette.surfaceContainer,
        foregroundColor: palette.ink700,
        icon: Icons.nightlight_round,
      );
    }
    return HomeCurfewBadgeData(
      label: 'Curfew Active (${StudentCurfew.timeLabel})',
      backgroundColor: palette.pink100,
      foregroundColor: palette.statusDanger,
      icon: Icons.lock_clock,
    );
  }
}
