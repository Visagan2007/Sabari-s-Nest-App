import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/bouncing_button.dart';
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

  static String? _nonEmptyText(Object? value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  void _toggleExpanded() {
    unawaited(HapticFeedback.selectionClick());
    setState(() => _isExpanded = !_isExpanded);
  }

  void _copyToken(String token) {
    unawaited(Clipboard.setData(ClipboardData(text: token)));
    unawaited(HapticFeedback.lightImpact());
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Copied pass token $token')));
  }

  @override
  Widget build(BuildContext context) {
    final op = widget.outpass;
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    final rawProfiles = op['profiles'];
    final profile = rawProfiles is Map ? rawProfiles : null;
    final leaveType = _nonEmptyText(op['leave_type']) ?? 'Day Out';
    final destination = _nonEmptyText(op['destination']) ?? '—';
    final purpose = _nonEmptyText(op['purpose']) ?? '';
    final studentName = _nonEmptyText(profile?['name']);
    final roomNo = _nonEmptyText(profile?['room_no']);
    final status = (_nonEmptyText(op['status']) ?? 'pending').toLowerCase();

    // Dates & Times
    final depParsed = TimeService.parseIst(op['departure_time']);
    final retParsed = TimeService.parseIst(op['return_time']);
    final depDate = depParsed != null ? _dateFormat.format(depParsed) : '—';
    final depTime = depParsed != null ? formatOutpassTime(depParsed) : '—';
    final retDate = retParsed != null ? _dateFormat.format(retParsed) : '—';
    final retTime = retParsed != null ? formatOutpassTime(retParsed) : '—';

    final outpassId = shortOutpassId(op['id']);
    final token = '#OUT-$outpassId';

    final (
      Color statusColor,
      Color statusBg,
      String statusLabel,
      IconData statusIcon,
    ) = switch (status) {
      'approved' => (
        palette.statusInfo,
        isDark ? const Color(0xFF162A34) : const Color(0xFFE0F2FE),
        'Approved',
        Icons.verified_rounded,
      ),
      'rejected' => (
        palette.statusDanger,
        palette.pink100,
        'Rejected',
        Icons.cancel_rounded,
      ),
      'expired' => (
        palette.statusWarning,
        palette.warningBg,
        'Expired',
        Icons.timer_off_outlined,
      ),
      'completed' => (
        palette.brand700,
        palette.mint100,
        'Completed',
        Icons.check_circle_rounded,
      ),
      _ => (
        palette.statusWarning,
        palette.warningBg,
        'Pending',
        Icons.hourglass_top_rounded,
      ),
    };

    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    return FrostedGlassCard(
      useBlur: false,
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      child: MotionPress(
        enabled: widget.actions == null,
        child: Semantics(
          container: true,
          expanded: _isExpanded,
          onTap: _toggleExpanded,
          onTapHint: _isExpanded
              ? 'Collapse outpass details'
              : 'Show outpass details',
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            excludeFromSemantics: true,
            onTap: _toggleExpanded,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(
                    palette: palette,
                    largeText: largeText,
                    studentName: studentName,
                    roomNo: roomNo,
                    leaveType: leaveType,
                    statusColor: statusColor,
                    statusBg: statusBg,
                    statusLabel: statusLabel,
                    statusIcon: statusIcon,
                  ),
                  const SizedBox(height: 12),
                  _buildScheduleBox(
                    palette: palette,
                    isDark: isDark,
                    largeText: largeText,
                    depDate: depDate,
                    depTime: depTime,
                    retDate: retDate,
                    retTime: retTime,
                  ),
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
                                    : palette.borderCard,
                                height: 1,
                              ),
                              const SizedBox(height: 12),
                              _buildDetailTiles(
                                palette: palette,
                                isDark: isDark,
                                largeText: largeText,
                                destination: destination,
                                purpose: purpose,
                              ),
                              if (widget.actions != null) ...[
                                const SizedBox(height: 12),
                                widget.actions!,
                              ],
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 4),
                  _buildFooter(palette: palette, isDark: isDark, token: token),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({
    required AppPalette palette,
    required bool largeText,
    required String? studentName,
    required String? roomNo,
    required String leaveType,
    required Color statusColor,
    required Color statusBg,
    required String statusLabel,
    required IconData statusIcon,
  }) {
    final avatar = Container(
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
    );

    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          studentName ?? leaveType,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: palette.ink900,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 4,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (roomNo != null) ...[
              Text(
                'Room $roomNo',
                style: TextStyle(
                  color: palette.ink700,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text('•', style: TextStyle(color: palette.ink700, fontSize: 11)),
            ],
            Text(
              leaveType,
              style: TextStyle(
                color: palette.brand700,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );

    final statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: statusBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: statusColor.withValues(alpha: 0.3), width: 1),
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
          Flexible(
            child: Text(
              statusLabel,
              style: TextStyle(
                color: statusColor,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (largeText || constraints.maxWidth < 260) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  avatar,
                  const SizedBox(width: 10),
                  Expanded(child: titleColumn),
                ],
              ),
              const SizedBox(height: 8),
              statusBadge,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            avatar,
            const SizedBox(width: 10),
            Expanded(flex: 2, child: titleColumn),
            const SizedBox(width: 8),
            Flexible(child: statusBadge),
          ],
        );
      },
    );
  }

  Widget _buildScheduleBox({
    required AppPalette palette,
    required bool isDark,
    required bool largeText,
    required String depDate,
    required String depTime,
    required String retDate,
    required String retTime,
  }) {
    final departureCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.arrow_upward_rounded, size: 12, color: palette.brand700),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                'Departure',
                style: TextStyle(
                  fontSize: 10.5,
                  color: palette.ink700,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
            color: palette.ink900,
          ),
        ),
        Text(depTime, style: TextStyle(fontSize: 11, color: palette.ink700)),
      ],
    );

    final arrowBadge = Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2823) : palette.mint100,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.arrow_forward_rounded,
        size: 14,
        color: palette.brand700,
      ),
    );

    Widget buildReturnCol(CrossAxisAlignment alignment) {
      final isEnd = alignment == CrossAxisAlignment.end;
      return Column(
        crossAxisAlignment: alignment,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: isEnd
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              if (!isEnd) ...[
                Icon(
                  Icons.arrow_downward_rounded,
                  size: 12,
                  color: palette.statusWarning,
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  'Return',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.ink700,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isEnd) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_downward_rounded,
                  size: 12,
                  color: palette.statusWarning,
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            retDate,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: palette.ink900,
            ),
          ),
          Text(retTime, style: TextStyle(fontSize: 11, color: palette.ink700)),
        ],
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : palette.surface100.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.black.withValues(alpha: 0.03),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (largeText || constraints.maxWidth < 250) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                departureCol,
                const SizedBox(height: 8),
                buildReturnCol(CrossAxisAlignment.start),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: departureCol),
              const SizedBox(width: 8),
              arrowBadge,
              const SizedBox(width: 8),
              Expanded(child: buildReturnCol(CrossAxisAlignment.end)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDetailTiles({
    required AppPalette palette,
    required bool isDark,
    required bool largeText,
    required String destination,
    required String purpose,
  }) {
    final destTile = _buildDetailTile(
      palette: palette,
      isDark: isDark,
      icon: Icons.location_on_rounded,
      iconColor: palette.brand700,
      label: 'Destination',
      value: destination,
    );
    final purposeTile = _buildDetailTile(
      palette: palette,
      isDark: isDark,
      icon: Icons.info_outline_rounded,
      iconColor: palette.statusWarning,
      label: 'Purpose',
      value: purpose.isNotEmpty ? purpose : 'Not specified',
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (largeText || constraints.maxWidth < 280) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [destTile, const SizedBox(height: 8), purposeTile],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: destTile),
            const SizedBox(width: 10),
            Expanded(child: purposeTile),
          ],
        );
      },
    );
  }

  Widget _buildFooter({
    required AppPalette palette,
    required bool isDark,
    required String token,
  }) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          BouncingButton(
            semanticLabel: 'Copy pass token $token',
            excludeChildSemantics: true,
            minTapTargetSize: const Size(48, 48),
            focusBorderRadius: BorderRadius.circular(8),
            onTap: () => _copyToken(token),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF141C18) : palette.surface100,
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
                    color: palette.brand700,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      token,
                      style: TextStyle(
                        color: palette.brand700,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.copy_rounded, size: 10, color: palette.ink700),
                ],
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _isExpanded ? 'Less' : 'Details',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.ink700,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: _isExpanded ? 0.5 : 0.0,
                duration: AppMotion.durationOf(context, AppMotion.standard),
                curve: AppMotion.move,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: palette.ink700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailTile({
    required AppPalette palette,
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161F1A) : palette.surface50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: iconColor),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.ink700,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
              color: palette.ink900,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
