import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import 'ticket_styles.dart';

class TicketCard extends StatelessWidget {
  const TicketCard({
    super.key,
    required this.ticket,
    required this.canCancel,
    required this.isCancelling,
    required this.isUncertain,
    required this.onOpenDetail,
    this.onCancel,
  });

  final Map<String, dynamic> ticket;
  final bool canCancel;
  final bool isCancelling;
  final bool isUncertain;
  final VoidCallback onOpenDetail;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final status = nonEmptyTicketText(ticket['status']) ?? 'Open';
    final priority = nonEmptyTicketText(ticket['priority']) ?? 'Medium';
    final s = status.toLowerCase();
    final p = priority.toLowerCase();
    final title = nonEmptyTicketText(ticket['title']) ?? 'Maintenance Request';
    final desc = nonEmptyTicketText(ticket['description']) ?? '';
    final loc = nonEmptyTicketText(ticket['location']) ?? 'Hostel';
    final displayId = formatTicketDisplayId(ticket);
    final timeAgo = formatTicketTimeAgo(ticket['created_at']);

    final catData = ticket['categories'];
    final catName = catData is Map
        ? (nonEmptyTicketText(catData['name']) ?? 'Maintenance')
        : 'Maintenance';
    final catIcon = ticketCategoryIcon(catName);
    final catColor = ticketCategoryColor(palette, catName);
    final statusColor = ticketStatusColor(palette, status);
    final priorityColor = ticketPriorityColor(palette, priority);

    final statusIcon = switch (s) {
      'resolved' || 'closed' => Icons.check_circle_rounded,
      'in progress' || 'assigned' => Icons.construction_rounded,
      'on hold' => Icons.pause_circle_outline_rounded,
      'rejected' => Icons.cancel_rounded,
      _ => Icons.hourglass_empty_rounded,
    };

    return Container(
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: p == 'urgent'
              ? palette.statusDanger.withValues(alpha: 0.45)
              : palette.borderCard,
          width: p == 'urgent' ? 1.4 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tappable card body kept separate from footer buttons so screen
          // readers focus the summary and each action independently.
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onOpenDetail,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: catColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(catIcon, size: 18, color: catColor),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    displayId,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5,
                                      color: palette.ink700,
                                    ),
                                  ),
                                  Text(
                                    '• $catName',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: palette.ink500,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.schedule_rounded,
                                        size: 11,
                                        color: palette.ink500,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          timeAgo,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.ink500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.location_on_outlined,
                                        size: 11,
                                        color: palette.ink500,
                                      ),
                                      const SizedBox(width: 2),
                                      Flexible(
                                        child: Text(
                                          loc,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: palette.ink500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: priorityColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: priorityColor.withValues(alpha: 0.3),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (p == 'urgent')
                                Container(
                                  width: 5,
                                  height: 5,
                                  margin: const EdgeInsetsDirectional.only(
                                    end: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: priorityColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              Text(
                                priority,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: priorityColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                        letterSpacing: -0.2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        desc,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.ink500,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    TicketProgressPipeline(status: status),
                  ],
                ),
              ),
            ),
          ),

          // Footer: Status Pill + Independent Action Buttons
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 12, 12),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(statusIcon, size: 13, color: statusColor),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            status,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      if (canCancel)
                        TextButton(
                          onPressed: (isCancelling || isUncertain)
                              ? null
                              : onCancel,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            foregroundColor: palette.statusDanger,
                          ),
                          child: Text(
                            isCancelling ? 'Cancelling…' : 'Cancel',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: onOpenDetail,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          foregroundColor: palette.brand700,
                        ),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                        label: const Text('View Details'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TicketProgressPipeline extends StatelessWidget {
  const TicketProgressPipeline({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final s = status.trim().toLowerCase();
    final isOnHold = s == 'on hold';
    final isRejected = s == 'rejected';
    final isClosedOrResolved = s == 'resolved' || s == 'closed';
    final step2Active =
        s == 'in progress' || s == 'assigned' || isClosedOrResolved;
    final step3Active = isClosedOrResolved;

    final activeColor = isClosedOrResolved
        ? ticketStatusColor(palette, 'Resolved')
        : palette.brand700;
    final middleColor = isOnHold
        ? ticketStatusColor(palette, 'On Hold')
        : (isRejected ? palette.statusDanger : activeColor);
    final middleLabel = isOnHold
        ? 'On Hold'
        : (isRejected ? 'Rejected' : 'In Progress');
    final middleIcon = isOnHold
        ? Icons.pause_rounded
        : (isRejected ? Icons.close_rounded : Icons.check);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        color: palette.surface0,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.borderCard.withValues(alpha: 0.7)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact =
              constraints.maxWidth <
              MediaQuery.textScalerOf(context).scale(260);
          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PipelineStep(
                  label: 'Logged',
                  isDone: true,
                  activeColor: activeColor,
                ),
                const SizedBox(height: 6),
                _PipelineStep(
                  label: middleLabel,
                  isDone: step2Active || isOnHold || isRejected,
                  activeColor: middleColor,
                  icon: middleIcon,
                ),
                if (!isRejected) ...[
                  const SizedBox(height: 6),
                  _PipelineStep(
                    label: 'Resolved',
                    isDone: step3Active,
                    activeColor: activeColor,
                  ),
                ],
              ],
            );
          }

          return Row(
            children: [
              Flexible(
                flex: 3,
                child: _PipelineStep(
                  label: 'Logged',
                  isDone: true,
                  activeColor: activeColor,
                ),
              ),
              Expanded(
                child: Container(
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  color: (step2Active || isOnHold || isRejected)
                      ? middleColor
                      : palette.borderCard,
                ),
              ),
              Flexible(
                flex: 3,
                child: _PipelineStep(
                  label: middleLabel,
                  isDone: step2Active || isOnHold || isRejected,
                  activeColor: middleColor,
                  icon: middleIcon,
                ),
              ),
              if (!isRejected) ...[
                Expanded(
                  child: Container(
                    height: 2,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    color: step3Active ? activeColor : palette.borderCard,
                  ),
                ),
                Flexible(
                  flex: 3,
                  child: _PipelineStep(
                    label: 'Resolved',
                    isDone: step3Active,
                    activeColor: activeColor,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _PipelineStep extends StatelessWidget {
  const _PipelineStep({
    required this.label,
    required this.isDone,
    required this.activeColor,
    this.icon = Icons.check,
  });

  final String label;
  final bool isDone;
  final Color activeColor;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: isDone ? activeColor : Colors.transparent,
            shape: BoxShape.circle,
            border: Border.all(
              color: isDone ? activeColor : palette.ink500,
              width: 1.5,
            ),
          ),
          child: isDone
              ? Icon(
                  icon,
                  size: 9,
                  color: palette.isDark
                      ? const Color(0xFF0F1A13)
                      : Colors.white,
                )
              : null,
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: isDone ? FontWeight.bold : FontWeight.normal,
              color: isDone ? palette.ink900 : palette.ink500,
            ),
          ),
        ),
      ],
    );
  }
}
