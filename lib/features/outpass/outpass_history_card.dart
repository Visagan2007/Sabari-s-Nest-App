import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart' show ThemeColors;
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../core/services/time_service.dart';
import 'outpass_format.dart';

class OutpassHistoryCard extends StatefulWidget {
  final Map<String, dynamic> outpass;
  final Widget? actions;

  const OutpassHistoryCard({super.key, required this.outpass, this.actions});

  @override
  State<OutpassHistoryCard> createState() => _OutpassHistoryCardState();
}

class _OutpassHistoryCardState extends State<OutpassHistoryCard> {
  static final _dateFormat = DateFormat('dd MMM yyyy');

  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final op = widget.outpass;
    final isDark = ThemeColors.isDark;
    final leaveType = op['leave_type'] as String? ?? 'Day Out';
    final destination = op['destination'] as String? ?? '—';
    final purpose = op['purpose'] as String? ?? '';
    final studentName = op['profiles']?['name'] as String?;
    final roomNo = op['profiles']?['room_no'] as String?;
    final status = (op['status'] as String? ?? 'pending').toLowerCase();

    // Dates & Times
    final depRaw = op['departure_time'];
    final retRaw = op['return_time'];
    final depParsed = depRaw != null
        ? TimeService.parseIst(depRaw.toString())
        : null;
    final retParsed = retRaw != null
        ? TimeService.parseIst(retRaw.toString())
        : null;
    final depDate = depParsed != null ? _dateFormat.format(depParsed) : '—';
    final depTime = depParsed != null ? formatOutpassTime(depParsed) : '—';
    final retDate = retParsed != null ? _dateFormat.format(retParsed) : '—';
    final retTime = retParsed != null ? formatOutpassTime(retParsed) : '—';

    final outpassId = shortOutpassId(op['id']);
    final token = '#OUT-$outpassId';

    // Status config with vibrant badges
    final Color statusColor;
    final Color statusBg;
    final String statusLabel;
    final IconData statusIcon;

    switch (status) {
      case 'approved':
        statusColor = const Color(0xFF0284C7);
        statusBg = isDark ? const Color(0xFF162A34) : const Color(0xFFE0F2FE);
        statusLabel = 'Approved';
        statusIcon = Icons.verified_rounded;
        break;
      case 'rejected':
        statusColor = ThemeColors.statusDanger;
        statusBg = isDark ? const Color(0xFF331A1C) : const Color(0xFFFEE2E2);
        statusLabel = 'Rejected';
        statusIcon = Icons.cancel_rounded;
        break;
      case 'expired':
        statusColor = ThemeColors.statusWarning;
        statusBg = isDark ? const Color(0xFF332A1C) : ThemeColors.warningBg;
        statusLabel = 'Expired';
        statusIcon = Icons.timer_off_outlined;
        break;
      case 'completed':
        statusColor = isDark ? const Color(0xFF81C784) : ThemeColors.brand700;
        statusBg = isDark ? const Color(0xFF1E2D25) : const Color(0xFFE8F5E9);
        statusLabel = 'Completed';
        statusIcon = Icons.check_circle_rounded;
        break;
      default:
        statusColor = ThemeColors.statusWarning;
        statusBg = isDark ? const Color(0xFF332A1C) : ThemeColors.warningBg;
        statusLabel = 'Pending';
        statusIcon = Icons.hourglass_top_rounded;
    }

    return FrostedGlassCard(
      useBlur: false,
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      child: MotionPress(
        enabled: widget.actions == null,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _isExpanded = !_isExpanded);
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: Avatar/Icon + Title + Status Pill
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Leading Status Icon Circle
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: statusBg,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.25),
                          width: 1,
                        ),
                      ),
                      child: Icon(statusIcon, color: statusColor, size: 18),
                    ),
                    const SizedBox(width: 10),

                    // Title & Room/LeaveType Subtitle
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            studentName ?? leaveType,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: ThemeColors.ink900,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (roomNo != null) ...[
                                Text(
                                  'Room $roomNo',
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  ' • ',
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                              Text(
                                leaveType,
                                style: TextStyle(
                                  color: ThemeColors.brand700,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Status Badge Chip
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3.5,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.3),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: statusColor.withValues(alpha: 0.08),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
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
                          const SizedBox(width: 5),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Middle Box: Travel Schedule
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.03)
                        : ThemeColors.surface100.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : Colors.black.withValues(alpha: 0.03),
                    ),
                  ),
                  child: Row(
                    children: [
                      // Out Date & Time
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 12,
                                  color: ThemeColors.brand700,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Departure',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: ThemeColors.ink500,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              depDate,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            Text(
                              depTime,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Connecting Arrow
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E2823)
                              : ThemeColors.mint100,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 14,
                          color: ThemeColors.brand700,
                        ),
                      ),

                      // Return Date & Time
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  'Return',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: ThemeColors.ink500,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 12,
                                  color: ThemeColors.statusWarning,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              retDate,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            Text(
                              retTime,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Expandable Details Section with AnimatedSize
                AnimatedSize(
                  duration: AppMotion.durationOf(context, AppMotion.standard),
                  curve: AppMotion.enter,
                  child: _isExpanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 12),
                            Divider(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : ThemeColors.borderCard,
                              height: 1,
                            ),
                            const SizedBox(height: 12),

                            // Destination & Purpose Tiles
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _buildDetailTile(
                                    icon: Icons.location_on_rounded,
                                    iconColor: ThemeColors.brand700,
                                    label: 'Destination',
                                    value: destination,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _buildDetailTile(
                                    icon: Icons.info_outline_rounded,
                                    iconColor: ThemeColors.accentYellow,
                                    label: 'Purpose',
                                    value: purpose.isNotEmpty
                                        ? purpose
                                        : 'Not specified',
                                  ),
                                ),
                              ],
                            ),

                            if (widget.actions != null) ...[
                              const SizedBox(height: 12),
                              widget.actions!,
                            ],
                          ],
                        )
                      : const SizedBox.shrink(),
                ),

                const SizedBox(height: 10),

                // Footer: Monospace Token & Expand Toggle
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Token with Copy Action
                    GestureDetector(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: token));
                        HapticFeedback.lightImpact();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF141C18)
                              : ThemeColors.surface100,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.04),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.confirmation_number_outlined,
                              size: 11,
                              color: ThemeColors.brand700,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              token,
                              style: TextStyle(
                                color: ThemeColors.brand700,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.copy_rounded,
                              size: 10,
                              color: ThemeColors.ink500,
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Expand / Collapse Indicator with Smooth Rotation
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isExpanded ? 'Less' : 'Details',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: ThemeColors.ink500,
                          ),
                        ),
                        const SizedBox(width: 2),
                        AnimatedRotation(
                          turns: _isExpanded ? 0.5 : 0.0,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.move,
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetailTile({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: ThemeColors.isDark
            ? const Color(0xFF161F1A)
            : ThemeColors.surface50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: iconColor),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: ThemeColors.ink500,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ThemeColors.ink900,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
