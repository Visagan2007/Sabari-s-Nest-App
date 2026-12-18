import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_avatar.dart';
import 'admin_ticket_styles.dart';

class AdminTicketCard extends StatelessWidget {
  const AdminTicketCard({
    super.key,
    required this.ticket,
    required this.canQuickUpdate,
    required this.onOpenDetail,
    required this.onCallStudent,
    required this.onQuickUpdateStatus,
  });

  final Map<String, dynamic> ticket;
  final bool canQuickUpdate;
  final VoidCallback onOpenDetail;
  final ValueChanged<String?> onCallStudent;
  final ValueChanged<String> onQuickUpdateStatus;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final status = ticket['status']?.toString() ?? 'Open';
    final priority = ticket['priority']?.toString() ?? 'Medium';
    final displayId = ticket['display_id']?.toString() ?? 'TKT-0000';
    final title = ticket['title']?.toString() ?? 'Untitled Request';
    final location = ticket['location']?.toString().trim();

    final profile = ticket['profiles'] is Map
        ? ticket['profiles'] as Map
        : null;
    final category = ticket['categories'] is Map
        ? ticket['categories'] as Map
        : null;

    final studentName = profile?['name']?.toString().trim().isNotEmpty == true
        ? profile!['name'].toString().trim()
        : 'Student';
    final studentRoom = profile?['room_no']?.toString().trim();
    final studentPhone = profile?['phone']?.toString().trim();
    final studentAvatar = profile?['avatar_url']?.toString();

    final catName = category?['name']?.toString().trim().isNotEmpty == true
        ? category!['name'].toString().trim()
        : 'General';
    final createdAt = DateTime.tryParse(ticket['created_at']?.toString() ?? '');
    final timeAgo = createdAt != null
        ? formatAdminTicketTimeAgo(createdAt)
        : '';

    final priorityColor = adminTicketPriorityColor(palette, priority);
    final statusColor = adminTicketStatusColor(palette, status);
    final catColor = adminTicketCategoryColor(palette, catName);

    final isOverdue =
        createdAt != null &&
        TimeService.nowUtc().difference(createdAt).inHours > 24 &&
        status.trim().toLowerCase() == 'open';

    return Container(
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isOverdue
              ? palette.statusDanger.withValues(alpha: 0.4)
              : palette.borderCard,
          width: isOverdue ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.25 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Kept separate from footer actions so card navigation never merges
          // or collides with inner Call and status menu semantics.
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onOpenDetail,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: catColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  adminTicketCategoryIcon(catName),
                                  size: 14,
                                  color: catColor,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                displayId,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  color: palette.ink900,
                                  fontSize: 13,
                                ),
                              ),
                              if (isOverdue) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.statusDanger.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.timer_outlined,
                                        size: 10,
                                        color: palette.statusDanger,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        'OVERDUE',
                                        style: TextStyle(
                                          color: palette.statusDanger,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: priorityColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: priorityColor.withValues(alpha: 0.25),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  adminTicketPriorityIcon(priority),
                                  size: 11,
                                  color: priorityColor,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  priority.toUpperCase(),
                                  style: TextStyle(
                                    color: priorityColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                        height: 1.25,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              if (location != null && location.isNotEmpty) ...[
                                Icon(
                                  Icons.location_on_outlined,
                                  size: 12,
                                  color: palette.ink500,
                                ),
                                const SizedBox(width: 3),
                                Flexible(
                                  flex: 2,
                                  child: Text(
                                    location,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: palette.ink500,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '•',
                                  style: TextStyle(
                                    color: palette.ink300,
                                    fontSize: 10,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: Text(
                                  catName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: catColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeAgo,
                          style: TextStyle(fontSize: 11, color: palette.ink500),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(color: palette.borderCard, height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: onOpenDetail,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              AppAvatar(
                                imageUrl: studentAvatar,
                                name: studentName,
                                radius: 14,
                                backgroundColor: palette.brand700.withValues(
                                  alpha: 0.15,
                                ),
                                foregroundColor: palette.brand700,
                                fontSize: 11,
                                fallback: 'S',
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      studentName,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: palette.ink900,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      studentRoom != null &&
                                              studentRoom.isNotEmpty
                                          ? 'Room $studentRoom'
                                          : 'No room assigned',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: palette.ink500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (studentPhone != null && studentPhone.isNotEmpty)
                    MotionPress(
                      child: IconButton(
                        icon: Icon(
                          Icons.phone_outlined,
                          size: 18,
                          color: palette.brand700,
                        ),
                        tooltip: 'Call $studentName',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => onCallStudent(studentPhone),
                      ),
                    ),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.55,
                    ),
                    child: _QuickStatusDropdown(
                      displayId: displayId,
                      currentStatus: status,
                      statusColor: statusColor,
                      enabled: canQuickUpdate,
                      onSelected: onQuickUpdateStatus,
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
}

class _QuickStatusDropdown extends StatelessWidget {
  const _QuickStatusDropdown({
    required this.displayId,
    required this.currentStatus,
    required this.statusColor,
    required this.enabled,
    required this.onSelected,
  });

  final String displayId;
  final String currentStatus;
  final Color statusColor;
  final bool enabled;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return PopupMenuButton<String>(
      tooltip: 'Change status for $displayId',
      offset: const Offset(0, 36),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      enabled: enabled,
      onSelected: onSelected,
      itemBuilder: (context) => [
        _item(
          'Open',
          Icons.hourglass_top_rounded,
          adminTicketStatusColor(palette, 'Open'),
        ),
        _item(
          'Assigned',
          Icons.assignment_ind_rounded,
          adminTicketStatusColor(palette, 'Assigned'),
        ),
        _item(
          'In Progress',
          Icons.engineering_rounded,
          adminTicketStatusColor(palette, 'In Progress'),
        ),
        _item(
          'On Hold',
          Icons.pause_circle_rounded,
          adminTicketStatusColor(palette, 'On Hold'),
        ),
        _item(
          'Resolved',
          Icons.check_circle_rounded,
          adminTicketStatusColor(palette, 'Resolved'),
        ),
        _item(
          'Closed',
          Icons.cancel_rounded,
          adminTicketStatusColor(palette, 'Closed'),
        ),
        _item(
          'Rejected',
          Icons.block_rounded,
          adminTicketStatusColor(palette, 'Rejected'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Semantics(
            button: true,
            enabled: enabled,
            label:
                'Change status for $displayId, current status $currentStatus',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: statusColor.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      currentStatus,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: statusColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.arrow_drop_down, size: 14, color: statusColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _item(String status, IconData icon, Color color) {
    return PopupMenuItem<String>(
      value: status,
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Text(
            status,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
