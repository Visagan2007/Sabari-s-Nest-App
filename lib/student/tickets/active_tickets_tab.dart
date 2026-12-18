import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/state/load_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../shared/widgets/loading_skeletons.dart';
import '../../shared/widgets/swipe_action_reveal.dart';
import 'ticket_card.dart';
import 'ticket_styles.dart';

class ActiveTicketsTab extends StatelessWidget {
  const ActiveTicketsTab({
    super.key,
    required this.activeTickets,
    required this.historyTickets,
    required this.showHistory,
    required this.historyState,
    required this.onToggleHistory,
    required this.onRetryHistory,
    required this.activeFilter,
    required this.onFilterChanged,
    required this.searchController,
    required this.searchQuery,
    required this.scrollController,
    required this.hasCachedSnapshot,
    required this.cancellingIds,
    required this.cancelledIds,
    required this.uncertainIds,
    required this.onOpenDetail,
    required this.onCancelTicket,
    required this.onRaiseTicket,
  });

  final List<Map<String, dynamic>> activeTickets;
  final List<Map<String, dynamic>> historyTickets;
  final bool showHistory;
  final LoadStateController historyState;
  final ValueChanged<bool> onToggleHistory;
  final Future<void> Function() onRetryHistory;
  final String activeFilter;
  final ValueChanged<String> onFilterChanged;
  final TextEditingController searchController;
  final String searchQuery;
  final ScrollController scrollController;
  final bool hasCachedSnapshot;
  final Set<String> cancellingIds;
  final Set<String> cancelledIds;
  final Set<String> uncertainIds;
  final ValueChanged<Map<String, dynamic>> onOpenDetail;
  final void Function(String ticketId, String title, String status)
  onCancelTicket;
  final VoidCallback onRaiseTicket;

  bool _matchesSearch(Map<String, dynamic> ticket) {
    if (searchQuery.isEmpty) return true;
    final catData = ticket['categories'];
    final catName = catData is Map
        ? (nonEmptyTicketText(catData['name']) ?? '')
        : '';
    final displayId = formatTicketDisplayId(ticket);
    return (ticket['title'] ?? '').toString().toLowerCase().contains(
          searchQuery,
        ) ||
        (ticket['description'] ?? '').toString().toLowerCase().contains(
          searchQuery,
        ) ||
        (ticket['location'] ?? '').toString().toLowerCase().contains(
          searchQuery,
        ) ||
        (ticket['display_id'] ?? '').toString().toLowerCase().contains(
          searchQuery,
        ) ||
        displayId.toLowerCase().contains(searchQuery) ||
        catName.toLowerCase().contains(searchQuery);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final bottomInset = MediaQuery.sizeOf(context).width >= 1000 ? 24.0 : 100.0;

    if (showHistory) {
      return _buildHistoryView(context, palette, bottomInset);
    }

    if (activeTickets.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: EdgeInsetsDirectional.fromSTEB(20, 16, 20, bottomInset),
        child: _EmptyActiveState(
          isFiltered: false,
          onResetFilters: () {},
          onRaiseTicket: onRaiseTicket,
          onViewHistory: () => onToggleHistory(true),
        ),
      );
    }

    final filtered = <Map<String, dynamic>>[];
    var openCount = 0;
    var inProgressCount = 0;
    var onHoldCount = 0;
    var urgentCount = 0;
    for (final ticket in activeTickets) {
      final status = (ticket['status'] ?? '').toString().trim().toLowerCase();
      final priority = (ticket['priority'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      final isOpen = status == 'open';
      final isInProgress = status == 'in progress' || status == 'assigned';
      final isOnHold = status == 'on hold';
      final isUrgent = priority == 'urgent';
      if (isOpen) openCount++;
      if (isInProgress) inProgressCount++;
      if (isOnHold) onHoldCount++;
      if (isUrgent) urgentCount++;

      if (activeFilter == 'Open' && !isOpen) continue;
      if (activeFilter == 'In Progress' && !isInProgress) continue;
      if (activeFilter == 'On Hold' && !isOnHold) continue;
      if (activeFilter == 'Urgent' && !isUrgent) continue;

      if (!_matchesSearch(ticket)) continue;
      filtered.add(ticket);
    }

    return CustomScrollView(
      controller: scrollController,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(20, 16, 20, bottomInset),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MotionEntrance(
                      index: 0,
                      child: _ActiveStatsBar(
                        open: openCount,
                        inProgress: inProgressCount,
                        urgent: urgentCount,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
              PinnedHeaderSliver(
                child: Container(
                  color: palette.surface,
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    children: [
                      _TicketSearchField(
                        controller: searchController,
                        searchQuery: searchQuery,
                      ),
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        child: Row(
                          children: [
                            _TicketFilterChip(
                              label: 'All (${activeTickets.length})',
                              isSelected: activeFilter == 'All',
                              onTap: () => onFilterChanged('All'),
                            ),
                            const SizedBox(width: 8),
                            _TicketFilterChip(
                              label: 'Queued ($openCount)',
                              isSelected: activeFilter == 'Open',
                              onTap: () => onFilterChanged('Open'),
                            ),
                            const SizedBox(width: 8),
                            _TicketFilterChip(
                              label: 'In Progress ($inProgressCount)',
                              isSelected: activeFilter == 'In Progress',
                              onTap: () => onFilterChanged('In Progress'),
                            ),
                            if (onHoldCount > 0) ...[
                              const SizedBox(width: 8),
                              _TicketFilterChip(
                                label: 'On Hold ($onHoldCount)',
                                isSelected: activeFilter == 'On Hold',
                                onTap: () => onFilterChanged('On Hold'),
                                isWarning: true,
                              ),
                            ],
                            if (urgentCount > 0) ...[
                              const SizedBox(width: 8),
                              _TicketFilterChip(
                                label: 'Urgent ($urgentCount)',
                                isSelected: activeFilter == 'Urgent',
                                onTap: () => onFilterChanged('Urgent'),
                                isDanger: true,
                              ),
                            ],
                            const SizedBox(width: 8),
                            _TicketFilterChip(
                              label: 'Past History',
                              isSelected: false,
                              onTap: () => onToggleHistory(true),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (filtered.isEmpty)
                SliverToBoxAdapter(
                  child: _EmptyActiveState(
                    isFiltered: true,
                    onResetFilters: () {
                      searchController.clear();
                      onFilterChanged('All');
                    },
                    onRaiseTicket: onRaiseTicket,
                    onViewHistory: () => onToggleHistory(true),
                  ),
                ),
              MotionSliverList<Map<String, dynamic>>(
                items: filtered,
                itemKey: (ticket) =>
                    nonEmptyTicketText(ticket['id']) ??
                    nonEmptyTicketText(ticket['display_id']) ??
                    '${nonEmptyTicketText(ticket['created_at']) ?? ''}-${nonEmptyTicketText(ticket['title']) ?? ''}',
                itemBuilder: (context, ticket, index) {
                  final ticketId = nonEmptyTicketText(ticket['id']);
                  final status = nonEmptyTicketText(ticket['status']) ?? 'Open';
                  final title =
                      nonEmptyTicketText(ticket['title']) ??
                      'Maintenance Request';
                  final isOpen = status.toLowerCase() == 'open';
                  final canCancel =
                      ticketId != null &&
                      isOpen &&
                      !hasCachedSnapshot &&
                      !cancelledIds.contains(ticketId);

                  final itemKey =
                      ticketId ??
                      nonEmptyTicketText(ticket['display_id']) ??
                      '${nonEmptyTicketText(ticket['created_at']) ?? ''}-${nonEmptyTicketText(ticket['title']) ?? ''}-$index';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwipeActionReveal(
                        key: ValueKey('student-ticket-actions-$itemKey'),
                        onAction: () => onOpenDetail(ticket),
                        child: TicketCard(
                          ticket: ticket,
                          canCancel: canCancel,
                          isCancelling:
                              ticketId != null &&
                              cancellingIds.contains(ticketId),
                          isUncertain:
                              ticketId != null &&
                              uncertainIds.contains(ticketId),
                          onOpenDetail: () => onOpenDetail(ticket),
                          onCancel: canCancel
                              ? () => onCancelTicket(ticketId, title, status)
                              : null,
                        ),
                      ),
                      if (index < filtered.length - 1)
                        const SizedBox(height: 14),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryView(
    BuildContext context,
    AppPalette palette,
    double bottomInset,
  ) {
    final filtered = historyTickets.where(_matchesSearch).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => onToggleHistory(false),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: palette.brand700,
                  ),
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: const Text('Back to Active'),
                ),
                Text(
                  'Past Tickets',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: palette.ink900,
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 12),
          child: _TicketSearchField(
            controller: searchController,
            searchQuery: searchQuery,
          ),
        ),
        Expanded(
          child: LoadStateView(
            state: historyState,
            onRetry: onRetryHistory,
            loadingLabel: 'Loading past tickets…',
            loadingSkeleton: const AppLoadingSkeleton.tickets(),
            empty: AppEmptyState(
              title: 'No past tickets yet',
              message:
                  'Resolved, closed, and rejected tickets will appear here.',
              onAction: () async => onToggleHistory(false),
              actionLabel: 'Back to Active',
            ),
            child: filtered.isEmpty
                ? SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsetsDirectional.fromSTEB(
                      20,
                      12,
                      20,
                      bottomInset,
                    ),
                    child: _EmptyActiveState(
                      isFiltered: true,
                      onResetFilters: searchController.clear,
                      onRaiseTicket: onRaiseTicket,
                      onViewHistory: () {},
                    ),
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: EdgeInsetsDirectional.fromSTEB(
                      20,
                      4,
                      20,
                      bottomInset,
                    ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, index) {
                      final ticket = filtered[index];
                      return TicketCard(
                        ticket: ticket,
                        canCancel: false,
                        isCancelling: false,
                        isUncertain: false,
                        onOpenDetail: () => onOpenDetail(ticket),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _TicketSearchField extends StatelessWidget {
  const _TicketSearchField({
    required this.controller,
    required this.searchQuery,
  });

  final TextEditingController controller;
  final String searchQuery;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surface0,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.borderCard),
        ),
        child: TextField(
          controller: controller,
          style: TextStyle(fontSize: 13, color: palette.ink900),
          textAlignVertical: TextAlignVertical.center,
          decoration: InputDecoration(
            hintText: 'Search complaints by title, ID, category, or room...',
            hintStyle: TextStyle(fontSize: 12.5, color: palette.ink500),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: palette.ink500,
            ),
            suffixIcon: searchQuery.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    onPressed: controller.clear,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: palette.ink500,
                  )
                : null,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActiveStatsBar extends StatelessWidget {
  const _ActiveStatsBar({
    required this.open,
    required this.inProgress,
    required this.urgent,
  });

  final int open;
  final int inProgress;
  final int urgent;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final openColor = ticketStatusColor(palette, 'Open');
    final progressColor = ticketStatusColor(palette, 'In Progress');
    final urgentColor = ticketPriorityColor(palette, 'Urgent');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderCard),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact =
              constraints.maxWidth <
              MediaQuery.textScalerOf(context).scale(260);
          if (isCompact) {
            return Wrap(
              spacing: 16,
              runSpacing: 12,
              children: [
                _StatItem(
                  label: 'Queued',
                  value: '$open',
                  color: openColor,
                  icon: Icons.hourglass_top_rounded,
                ),
                _StatItem(
                  label: 'In Progress',
                  value: '$inProgress',
                  color: progressColor,
                  icon: Icons.construction_rounded,
                ),
                _StatItem(
                  label: 'Urgent',
                  value: '$urgent',
                  color: urgentColor,
                  icon: Icons.priority_high_rounded,
                ),
              ],
            );
          }
          return IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: _StatItem(
                    label: 'Queued',
                    value: '$open',
                    color: openColor,
                    icon: Icons.hourglass_top_rounded,
                  ),
                ),
                Container(width: 1, color: palette.borderCard),
                Expanded(
                  child: _StatItem(
                    label: 'In Progress',
                    value: '$inProgress',
                    color: progressColor,
                    icon: Icons.construction_rounded,
                  ),
                ),
                Container(width: 1, color: palette.borderCard),
                Expanded(
                  child: _StatItem(
                    label: 'Urgent',
                    value: '$urgent',
                    color: urgentColor,
                    icon: Icons.priority_high_rounded,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                  height: 1.1,
                ),
              ),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  color: palette.ink500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TicketFilterChip extends StatelessWidget {
  const _TicketFilterChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.isDanger = false,
    this.isWarning = false,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final bool isDanger;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final activeColor = isDanger
        ? palette.statusDanger
        : (isWarning
              ? ticketStatusColor(palette, 'On Hold')
              : palette.brand700);

    return BouncingButton(
      minTapTargetSize: const Size(48, 48),
      focusBorderRadius: BorderRadius.circular(20),
      onTap: () {
        unawaited(HapticFeedback.selectionClick());
        onTap();
      },
      child: Semantics(
        selected: isSelected,
        inMutuallyExclusiveGroup: true,
        label: label,
        child: ExcludeSemantics(
          child: AnimatedContainer(
            duration: AppMotion.durationOf(context, AppMotion.micro),
            curve: AppMotion.enter,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? activeColor.withValues(alpha: 0.15)
                  : palette.surface0,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isSelected ? activeColor : palette.borderCard,
                width: isSelected ? 1.2 : 1.0,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? activeColor : palette.ink700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyActiveState extends StatelessWidget {
  const _EmptyActiveState({
    required this.isFiltered,
    required this.onResetFilters,
    required this.onRaiseTicket,
    required this.onViewHistory,
  });

  final bool isFiltered;
  final VoidCallback onResetFilters;
  final VoidCallback onRaiseTicket;
  final VoidCallback onViewHistory;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final okColor = ticketStatusColor(palette, 'Resolved');
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(28),
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.surface0,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.borderCard),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: (isFiltered ? palette.ink500 : okColor).withValues(
                alpha: 0.12,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isFiltered ? Icons.search_off_rounded : Icons.task_alt_rounded,
              size: 40,
              color: isFiltered ? palette.ink500 : okColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isFiltered
                ? 'No complaints match your filters'
                : 'All clear! No active complaints',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: palette.ink900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Try adjusting your search terms or clearing status filters.'
                : 'Everything in your room is running smoothly. Something broken? Tap below to raise a quick ticket.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: palette.ink500,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          if (isFiltered)
            MotionPress(
              enabled: true,
              child: TextButton(
                onPressed: onResetFilters,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('Reset Filters'),
              ),
            )
          else ...[
            BouncingButton(
              semanticLabel: 'Raise a Maintenance Ticket',
              excludeChildSemantics: true,
              minTapTargetSize: const Size(48, 48),
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                onRaiseTicket();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: palette.isDark
                        ? const [Color(0xFF2E7D32), Color(0xFF1B5E20)]
                        : [AppColors.brand700, const Color(0xFF2E7D32)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: palette.brand700.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Raise a Maintenance Ticket',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onViewHistory,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: palette.brand700,
              ),
              icon: const Icon(Icons.history_rounded, size: 18),
              label: const Text('View Past Tickets'),
            ),
          ],
        ],
      ),
    );
  }
}
