import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'admin_ticket_styles.dart';

class AdminTicketStatsOverview extends StatelessWidget {
  const AdminTicketStatsOverview({
    super.key,
    required this.openCount,
    required this.inProgressCount,
    required this.urgentCount,
    required this.statsAvailable,
    required this.statusFilter,
    required this.onToggleStatus,
  });

  final int openCount;
  final int inProgressCount;
  final int urgentCount;
  final bool statsAvailable;
  final String statusFilter;
  final ValueChanged<String> onToggleStatus;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _MetricCard(
            title: 'Open Issues',
            count: openCount,
            subtext: 'Needs triage',
            icon: Icons.pending_actions_rounded,
            color: palette.statusWarning,
            statsAvailable: statsAvailable,
            isActive: statusFilter == 'Open',
            onTap: () =>
                onToggleStatus(statusFilter == 'Open' ? 'All' : 'Open'),
          ),
          const SizedBox(width: 12),
          _MetricCard(
            title: 'In Progress',
            count: inProgressCount,
            subtext: 'Active repairs',
            icon: Icons.engineering_rounded,
            color: palette.statusInfo,
            statsAvailable: statsAvailable,
            isActive: statusFilter == 'In Progress',
            onTap: () => onToggleStatus(
              statusFilter == 'In Progress' ? 'All' : 'In Progress',
            ),
          ),
          const SizedBox(width: 12),
          _MetricCard(
            title: 'Urgent & High',
            count: urgentCount,
            subtext: 'Immediate action',
            icon: Icons.emergency_rounded,
            color: palette.statusDanger,
            statsAvailable: statsAvailable,
            hasPulseDot: urgentCount > 0,
            isActive: statusFilter == 'Urgent',
            onTap: () =>
                onToggleStatus(statusFilter == 'Urgent' ? 'All' : 'Urgent'),
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.title,
    required this.count,
    required this.subtext,
    required this.icon,
    required this.color,
    required this.statsAvailable,
    required this.onTap,
    this.isActive = false,
    this.hasPulseDot = false,
  });

  final String title;
  final int count;
  final String subtext;
  final IconData icon;
  final Color color;
  final bool statsAvailable;
  final VoidCallback onTap;
  final bool isActive;
  final bool hasPulseDot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      semanticLabel:
          '$title: ${statsAvailable ? count : 'unavailable'}. $subtext',
      excludeChildSemantics: true,
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.standard),
        curve: AppMotion.enter,
        width: 155,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isActive ? color.withValues(alpha: 0.08) : palette.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isActive ? color : palette.borderCard,
            width: isActive ? 1.8 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: palette.isDark ? 0.2 : 0.03,
              ),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 16, color: color),
                ),
                if (hasPulseDot)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            MotionSwitcher(
              retainOutgoing: false,
              child: Text(
                key: ValueKey('$statsAvailable-$count'),
                statsAvailable ? count.toString() : '—',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.ink700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtext,
              style: TextStyle(fontSize: 10, color: palette.ink500),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminTicketSearchBar extends StatelessWidget {
  const AdminTicketSearchBar({
    super.key,
    required this.controller,
    required this.hasQuery,
  });

  final TextEditingController controller;
  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.15 : 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        style: TextStyle(color: palette.ink900, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search by ticket ID, resident, room, or issue...',
          hintStyle: TextStyle(color: palette.ink500, fontSize: 13),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: palette.ink500,
            size: 20,
          ),
          suffixIcon: hasQuery
              ? MotionPress(
                  child: IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    color: palette.ink500,
                    onPressed: controller.clear,
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
      ),
    );
  }
}

class AdminTicketFilterDropdowns extends StatelessWidget {
  const AdminTicketFilterDropdowns({
    super.key,
    required this.statusFilter,
    required this.categoryFilter,
    required this.categories,
    required this.openCount,
    required this.inProgressCount,
    required this.urgentCount,
    required this.onStatusChanged,
    required this.onCategoryChanged,
  });

  final String statusFilter;
  final String categoryFilter;
  final List<String> categories;
  final int openCount;
  final int inProgressCount;
  final int urgentCount;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<String> onCategoryChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final effectiveCategories = categories.contains('All')
        ? categories
        : ['All', ...categories];
    final effectiveStatus =
        const [
          'All',
          'Open',
          'In Progress',
          'Urgent',
          'On Hold',
        ].contains(statusFilter)
        ? statusFilter
        : 'All';
    final statusFiltered = effectiveStatus != 'All';
    final categoryFiltered = categoryFilter != 'All';
    final selectedCategory = effectiveCategories.contains(categoryFilter)
        ? categoryFilter
        : 'All';

    return Row(
      children: [
        Expanded(
          child: Semantics(
            label: 'Filter by ticket status',
            value: effectiveStatus,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: statusFiltered
                        ? palette.brand700
                        : palette.borderCard,
                    width: statusFiltered ? 1.5 : 1.0,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: effectiveStatus,
                    isExpanded: true,
                    dropdownColor: palette.surface0,
                    borderRadius: BorderRadius.circular(12),
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: palette.ink500,
                      size: 20,
                    ),
                    style: TextStyle(
                      color: palette.ink900,
                      fontSize: 13,
                      fontWeight: statusFiltered
                          ? FontWeight.bold
                          : FontWeight.w600,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'All',
                        child: Row(
                          children: [
                            Icon(
                              Icons.filter_list_rounded,
                              size: 16,
                              color: palette.brand700,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'All Active',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _statusItem(
                        value: 'Open',
                        color: palette.statusWarning,
                        label: 'Open ($openCount)',
                      ),
                      _statusItem(
                        value: 'In Progress',
                        color: palette.statusInfo,
                        label: 'In Progress ($inProgressCount)',
                      ),
                      _statusItem(
                        value: 'Urgent',
                        color: palette.statusDanger,
                        label: 'Urgent Only ($urgentCount)',
                      ),
                      _statusItem(
                        value: 'On Hold',
                        color: adminTicketStatusColor(palette, 'On Hold'),
                        label: 'On Hold',
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        HapticFeedback.selectionClick();
                        onStatusChanged(val);
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            label: 'Filter by ticket category',
            value: selectedCategory,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: categoryFiltered
                        ? palette.brand700
                        : palette.borderCard,
                    width: categoryFiltered ? 1.5 : 1.0,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: selectedCategory,
                    isExpanded: true,
                    dropdownColor: palette.surface0,
                    borderRadius: BorderRadius.circular(12),
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: palette.ink500,
                      size: 20,
                    ),
                    style: TextStyle(
                      color: palette.ink900,
                      fontSize: 13,
                      fontWeight: categoryFiltered
                          ? FontWeight.bold
                          : FontWeight.w600,
                    ),
                    items: effectiveCategories.map((cat) {
                      final isAll = cat == 'All';
                      final catColor = adminTicketCategoryColor(palette, cat);
                      final icon = isAll
                          ? Icons.category_rounded
                          : adminTicketCategoryIcon(cat);
                      return DropdownMenuItem<String>(
                        value: cat,
                        child: Row(
                          children: [
                            Icon(
                              icon,
                              size: 16,
                              color: isAll ? palette.brand700 : catColor,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isAll ? 'All Categories' : cat,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        HapticFeedback.selectionClick();
                        onCategoryChanged(val);
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  DropdownMenuItem<String> _statusItem({
    required String value,
    required Color color,
    required String label,
  }) {
    return DropdownMenuItem(
      value: value,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}

class AdminTicketResultsHeader extends StatelessWidget {
  const AdminTicketResultsHeader({
    super.key,
    required this.count,
    required this.hasMore,
    required this.hasActiveFilters,
    required this.onResetFilters,
  });

  final int count;
  final bool hasMore;
  final bool hasActiveFilters;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            '$count ${count == 1 ? 'ticket' : 'tickets'} loaded${hasMore ? ' · more available' : ''}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: palette.ink700,
            ),
          ),
        ),
        if (hasActiveFilters)
          TextButton(
            onPressed: onResetFilters,
            style: TextButton.styleFrom(
              foregroundColor: palette.brand700,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text(
              'Reset filters',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }
}
