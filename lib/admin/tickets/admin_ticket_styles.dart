import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';

const List<String> defaultTicketCategories = [
  'Plumbing',
  'Electrical',
  'Wi-Fi',
  'Cleaning',
  'Food',
  'Furniture',
  'Doors & Locks',
  'Other',
];

Color adminTicketStatusColor(AppPalette palette, String status) {
  switch (status.trim().toLowerCase()) {
    case 'open':
      return palette.statusWarning;
    case 'assigned':
    case 'in progress':
      return palette.statusInfo;
    case 'resolved':
    case 'closed':
      return palette.brand700;
    case 'rejected':
      return palette.statusDanger;
    case 'on hold':
      return palette.isDark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED);
    default:
      return palette.ink500;
  }
}

Color adminTicketPriorityColor(AppPalette palette, String priority) {
  switch (priority.trim().toLowerCase()) {
    case 'urgent':
      return palette.statusDanger;
    case 'high':
      return palette.isDark ? const Color(0xFFFDBA74) : const Color(0xFFC2410C);
    case 'medium':
      return palette.statusWarning;
    case 'low':
    default:
      return palette.ink500;
  }
}

IconData adminTicketPriorityIcon(String priority) {
  switch (priority.trim().toLowerCase()) {
    case 'urgent':
      return Icons.emergency_rounded;
    case 'high':
      return Icons.warning_amber_rounded;
    case 'medium':
      return Icons.remove_rounded;
    case 'low':
    default:
      return Icons.arrow_downward_rounded;
  }
}

IconData adminTicketCategoryIcon(String category) {
  final c = category.toLowerCase();
  if (c.contains('electric') || c.contains('fan') || c.contains('light')) {
    return Icons.bolt_rounded;
  }
  if (c.contains('plumb') ||
      c.contains('tap') ||
      c.contains('water') ||
      c.contains('geyser')) {
    return Icons.water_drop_rounded;
  }
  if (c.contains('wi-fi') || c.contains('wifi') || c.contains('internet')) {
    return Icons.wifi_rounded;
  }
  if (c.contains('clean') || c.contains('sweep') || c.contains('housekeep')) {
    return Icons.cleaning_services_rounded;
  }
  if (c.contains('furnit') ||
      c.contains('chair') ||
      c.contains('table') ||
      c.contains('bed')) {
    return Icons.chair_rounded;
  }
  if (c.contains('food') || c.contains('mess')) {
    return Icons.restaurant_rounded;
  }
  if (c.contains('door') || c.contains('lock')) return Icons.lock_rounded;
  return Icons.build_circle_rounded;
}

Color adminTicketCategoryColor(AppPalette palette, String category) {
  final c = category.toLowerCase();
  if (c.contains('electric')) return palette.statusWarning;
  if (c.contains('plumb')) return palette.statusInfo;
  if (c.contains('wi-fi') || c.contains('wifi')) {
    return palette.isDark ? const Color(0xFFC4B5FD) : const Color(0xFF7C3AED);
  }
  if (c.contains('clean')) return palette.brand700;
  if (c.contains('furnit')) {
    return palette.isDark ? const Color(0xFFFDBA74) : const Color(0xFFC2410C);
  }
  if (c.contains('food') || c.contains('mess')) {
    return palette.isDark ? const Color(0xFFF9A8D4) : const Color(0xFFBE185D);
  }
  if (c.contains('door') || c.contains('lock')) {
    return palette.isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA);
  }
  return palette.brand700;
}

String formatAdminTicketTimeAgo(DateTime date) {
  final diff = TimeService.nowUtc().difference(date);
  if (diff.inDays > 1) return '${diff.inDays}d ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inHours > 0) return '${diff.inHours}h ago';
  if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
  return 'Just now';
}
