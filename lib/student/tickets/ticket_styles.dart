import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';

/// Canonical ticket category names seeded in `public.categories`.
const List<String> canonicalTicketCategories = [
  'Electrical',
  'Plumbing',
  'Wi-Fi',
  'Cleaning',
  'Food',
  'Furniture',
  'Doors & Locks',
  'Other',
];

@immutable
class TicketPreset {
  const TicketPreset({
    required this.label,
    required this.emoji,
    required this.title,
    required this.categoryKeyword,
    required this.priority,
    required this.defaultDesc,
  });

  final String label;
  final String emoji;
  final String title;
  final String categoryKeyword;
  final String priority;
  final String defaultDesc;
}

const List<TicketPreset> ticketPresets = [
  TicketPreset(
    label: 'Fan Problem',
    emoji: '⚡',
    title: 'Ceiling Fan Not Working / Slow',
    categoryKeyword: 'electrical',
    priority: 'Medium',
    defaultDesc: 'Ceiling fan is either not rotating properly or making excessive noise at speed.',
  ),
  TicketPreset(
    label: 'Light Fused',
    emoji: '💡',
    title: 'Tube Light / Bulb Fused',
    categoryKeyword: 'electrical',
    priority: 'Medium',
    defaultDesc:
        'Room light is flickering or completely dead and needs replacement.',
  ),
  TicketPreset(
    label: 'Tap Leaking',
    emoji: '🚰',
    title: 'Water Tap Leaking / Low Pressure',
    categoryKeyword: 'plumbing',
    priority: 'Medium',
    defaultDesc:
        'Washroom tap is leaking continuously or has very low water pressure.',
  ),
  TicketPreset(
    label: 'Geyser Issue',
    emoji: '🚿',
    title: 'Geyser Not Heating Water',
    categoryKeyword: 'plumbing',
    priority: 'High',
    defaultDesc: 'Water heater / geyser is not turning on or heating water.',
  ),
  TicketPreset(
    label: 'Wi-Fi Problem',
    emoji: '📶',
    title: 'Wi-Fi Disconnected / No Internet',
    categoryKeyword: 'wi-fi',
    priority: 'High',
    defaultDesc: 'Unable to connect to hostel Wi-Fi network or connection drops frequently.',
  ),
  TicketPreset(
    label: 'Room Cleaning',
    emoji: '🧹',
    title: 'Room / Washroom Cleaning Required',
    categoryKeyword: 'cleaning',
    priority: 'Low',
    defaultDesc: 'Daily sweep, mopping, and washroom sanitization requested.',
  ),
  TicketPreset(
    label: 'Door Lock',
    emoji: '🚪',
    title: 'Door Lock / Handle Jammed',
    categoryKeyword: 'doors & locks',
    priority: 'High',
    defaultDesc: 'Room door lock is difficult to turn or latch is loose.',
  ),
  TicketPreset(
    label: 'Broken Furniture',
    emoji: '🪑',
    title: 'Study Chair / Desk Damaged',
    categoryKeyword: 'furniture',
    priority: 'Low',
    defaultDesc:
        'Study table or chair leg is wobbly/broken and needs maintenance.',
  ),
];

final RegExp _nonAlphaNumLowerPattern = RegExp(r'[^a-z0-9]');

String? nonEmptyTicketText(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

Map<String, dynamic>? matchPresetCategory(
  TicketPreset preset,
  List<Map<String, dynamic>> categories,
) {
  final keyword = preset.categoryKeyword.toLowerCase();
  final compactKeyword = keyword.replaceAll(_nonAlphaNumLowerPattern, '');
  for (final cat in categories) {
    final name = (cat['name'] ?? '').toString().trim().toLowerCase();
    if (name == keyword) return cat;
  }
  for (final cat in categories) {
    final name = (cat['name'] ?? '').toString().trim().toLowerCase();
    final compactName = name.replaceAll(_nonAlphaNumLowerPattern, '');
    if (name.contains(keyword) ||
        (compactKeyword.isNotEmpty && compactName.contains(compactKeyword))) {
      return cat;
    }
  }
  return null;
}

String formatTicketDisplayId(Map<String, dynamic> ticket) {
  final rawDisplayId = nonEmptyTicketText(ticket['display_id']);
  if (rawDisplayId != null) return rawDisplayId;
  final rawId = nonEmptyTicketText(ticket['id']) ?? '';
  if (rawId.isNotEmpty) {
    final prefix = rawId.substring(0, rawId.length < 6 ? rawId.length : 6);
    return 'TKT-${prefix.toUpperCase()}';
  }
  return 'TKT-0000';
}

String formatTicketTimeAgo(Object? rawCreatedAt) {
  final createdIst = TimeService.parseIst(rawCreatedAt);
  if (createdIst == null) return 'Time unavailable';
  final diff = TimeService.now().difference(createdIst);
  if (diff.isNegative) return 'Just now';
  if (diff.inDays > 1) return '${diff.inDays}d ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inHours > 0) return '${diff.inHours}h ago';
  if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
  return 'Just now';
}

IconData ticketCategoryIcon(String? categoryName) {
  final name = (categoryName ?? '').toLowerCase();
  if (name.contains('electr') ||
      name.contains('power') ||
      name.contains('light')) {
    return Icons.bolt_rounded;
  }
  if (name.contains('plumb') ||
      name.contains('water') ||
      name.contains('tap')) {
    return Icons.water_drop_rounded;
  }
  if (name.contains('wi-fi') ||
      name.contains('wifi') ||
      name.contains('internet') ||
      name.contains('network')) {
    return Icons.wifi_rounded;
  }
  if (name.contains('clean') ||
      name.contains('house') ||
      name.contains('sweep')) {
    return Icons.cleaning_services_rounded;
  }
  if (name.contains('furnit') ||
      name.contains('chair') ||
      name.contains('desk') ||
      name.contains('bed')) {
    return Icons.chair_rounded;
  }
  if (name.contains('mess') ||
      name.contains('food') ||
      name.contains('dining')) {
    return Icons.restaurant_rounded;
  }
  if (name.contains('secu') ||
      name.contains('door') ||
      name.contains('lock') ||
      name.contains('gate')) {
    return Icons.shield_rounded;
  }
  if (name.contains('room')) {
    return Icons.swap_horiz_rounded;
  }
  return Icons.handyman_rounded;
}

Color ticketCategoryColor(AppPalette palette, String? categoryName) {
  final name = (categoryName ?? '').toLowerCase();
  final dark = palette.isDark;
  if (name.contains('electr') || name.contains('power')) {
    return dark ? const Color(0xFFFBBF24) : const Color(0xFF92400E);
  }
  if (name.contains('plumb') || name.contains('water')) {
    return dark ? const Color(0xFF38BDF8) : const Color(0xFF0369A1);
  }
  if (name.contains('wi-fi') ||
      name.contains('wifi') ||
      name.contains('internet')) {
    return dark ? const Color(0xFFA78BFA) : const Color(0xFF6D28D9);
  }
  if (name.contains('clean') || name.contains('house')) {
    return dark ? const Color(0xFF34D399) : const Color(0xFF047857);
  }
  if (name.contains('furnit')) {
    return dark ? const Color(0xFFF59E0B) : const Color(0xFF92400E);
  }
  if (name.contains('mess') || name.contains('food')) {
    return dark ? const Color(0xFFFB923C) : const Color(0xFF9A3412);
  }
  if (name.contains('secu') || name.contains('door') || name.contains('lock')) {
    return dark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA);
  }
  if (name.contains('room')) {
    return dark ? const Color(0xFF22D3EE) : const Color(0xFF0E7490);
  }
  return dark ? const Color(0xFFD1D5DB) : const Color(0xFF374151);
}

Color ticketStatusColor(AppPalette palette, String status) {
  final dark = palette.isDark;
  switch (status.trim().toLowerCase()) {
    case 'open':
      return dark ? palette.statusWarning : const Color(0xFF92400E);
    case 'assigned':
    case 'in progress':
      return dark ? palette.statusInfo : const Color(0xFF0369A1);
    case 'resolved':
    case 'closed':
      return dark ? palette.brand700 : const Color(0xFF047857);
    case 'rejected':
      return palette.statusDanger;
    case 'on hold':
      return dark ? const Color(0xFFFB923C) : const Color(0xFF9A3412);
    default:
      return palette.ink700;
  }
}

Color ticketPriorityColor(AppPalette palette, String priority) {
  final dark = palette.isDark;
  switch (priority.trim().toLowerCase()) {
    case 'urgent':
      return palette.statusDanger;
    case 'high':
      return dark ? const Color(0xFFFB923C) : const Color(0xFF9A3412);
    case 'medium':
      return dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
    case 'low':
    default:
      return dark ? const Color(0xFF34D399) : const Color(0xFF047857);
  }
}
