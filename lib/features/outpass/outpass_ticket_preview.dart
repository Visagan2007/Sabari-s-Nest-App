import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'outpass_format.dart';
import 'outpass_painters.dart';

class OutpassActiveBlockedCard extends StatelessWidget {
  const OutpassActiveBlockedCard({
    super.key,
    required this.activePass,
    required this.isLoading,
    required this.enabled,
    this.onViewActivePass,
    this.onWithdraw,
  });

  static final _shortDateFormatter = DateFormat('EEE, dd MMM');

  final Map<String, dynamic> activePass;
  final bool isLoading;
  final bool enabled;
  final VoidCallback? onViewActivePass;
  final ValueChanged<String>? onWithdraw;

  static String? _nonEmptyText(Object? value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    final status = (_nonEmptyText(activePass['status']) ?? 'pending')
        .toLowerCase();
    final destination = _nonEmptyText(activePass['destination']) ?? '—';
    final leaveType = _nonEmptyText(activePass['leave_type']) ?? 'Day Out';
    final passId = _nonEmptyText(activePass['id']);
    final token = '#OUT-${shortOutpassId(passId)}';

    final depParsed = TimeService.parseIst(activePass['departure_time']);
    final retParsed = TimeService.parseIst(activePass['return_time']);
    final depStr = depParsed != null
        ? _shortDateFormatter.format(depParsed)
        : '—';
    final retStr = retParsed != null
        ? _shortDateFormatter.format(retParsed)
        : '—';

    final isPending = status == 'pending';
    final canWithdraw =
        isPending &&
        !isLoading &&
        enabled &&
        passId != null &&
        onWithdraw != null;

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(22),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: palette.mint100,
              shape: BoxShape.circle,
              border: Border.all(
                color: palette.brand700.withValues(alpha: 0.3),
                width: 1.5,
              ),
            ),
            child: Icon(
              isPending
                  ? Icons.hourglass_top_rounded
                  : Icons.lock_clock_rounded,
              size: 28,
              color: palette.brand700,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isPending ? 'Request Pending Approval' : 'Active Pass in Progress',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: palette.ink900,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Only one outpass can be active at a time per hostel policy. Complete or withdraw your current pass to request a new one.',
            style: TextStyle(fontSize: 13, color: palette.ink700, height: 1.4),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141C18) : palette.surface50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : palette.borderCard,
              ),
            ),
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF26332C)
                              : palette.surface100,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          token,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: palette.brand700,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isPending
                              ? palette.warningBg
                              : palette.mint100,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: isPending
                                    ? palette.statusWarning
                                    : palette.brand700,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                isPending ? 'Pending' : 'Approved',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  color: isPending
                                      ? palette.statusWarning
                                      : palette.brand700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.location_on_rounded,
                        size: 14,
                        color: palette.brand700,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              destination,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: palette.ink900,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              leaveType,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: palette.ink700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: palette.ink700,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '$depStr ➔ $retStr',
                        style: TextStyle(fontSize: 11.5, color: palette.ink700),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          BouncingButton(
            onTap: onViewActivePass,
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: palette.brand700,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: palette.brand700.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.badge_rounded, color: palette.onBrand, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'View Active Gate Pass',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: palette.onBrand,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isPending) ...[
            const SizedBox(height: 12),
            MotionPress(
              enabled: canWithdraw,
              child: TextButton.icon(
                onPressed: canWithdraw ? () => onWithdraw!(passId) : null,
                icon: Icon(
                  Icons.cancel_outlined,
                  size: 16,
                  color: canWithdraw ? palette.statusDanger : palette.ink500,
                ),
                label: Text(
                  'Cancel & Withdraw Request',
                  style: TextStyle(
                    color: canWithdraw ? palette.statusDanger : palette.ink500,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class OutpassLiveTicketPreview extends StatelessWidget {
  const OutpassLiveTicketPreview({
    super.key,
    required this.destinationListenable,
    required this.leaveType,
    required this.studentName,
    required this.roomNo,
    required this.depDateStr,
    required this.depTimeStr,
    required this.retDateStr,
    required this.retTimeStr,
  });

  final ValueListenable<TextEditingValue> destinationListenable;
  final String leaveType;
  final String studentName;
  final String roomNo;
  final String depDateStr;
  final String depTimeStr;
  final String retDateStr;
  final String retTimeStr;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final dashedPainter = DashedLinePainter(color: palette.borderCard);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : palette.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : palette.borderCard,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1C2721) : const Color(0xFF3A655B),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(15),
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
                      const Icon(
                        Icons.confirmation_number_outlined,
                        color: Colors.white,
                        size: 15,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'GATE PASS PREVIEW • DRAFT',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.92),
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      leaveType.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            studentName,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: palette.ink900,
                            ),
                          ),
                          Text(
                            'Room $roomNo • Hostelite',
                            style: TextStyle(
                              fontSize: 11,
                              color: palette.ink700,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: palette.statusWarning.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: palette.statusWarning,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Draft / Pending',
                                style: TextStyle(
                                  color: palette.statusWarning,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      Icons.radio_button_checked,
                      size: 13,
                      color: palette.brand700,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'Hostel Gate',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: palette.ink700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: SizedBox(
                          height: 2,
                          child: CustomPaint(painter: dashedPainter),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.location_on,
                      size: 13,
                      color: palette.statusDanger,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: destinationListenable,
                        builder: (context, value, _) {
                          final destination = value.text.trim();
                          return Text(
                            destination.isEmpty
                                ? 'Your Destination'
                                : destination,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: destination.isEmpty
                                  ? palette.ink500
                                  : palette.ink900,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          );
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Out: $depDateStr • $depTimeStr',
                        style: TextStyle(fontSize: 11, color: palette.ink700),
                      ),
                      Text(
                        'In: $retDateStr • $retTimeStr',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.tertiary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Row(
            children: [
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: palette.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(10),
                  ),
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 2,
                  child: CustomPaint(painter: dashedPainter),
                ),
              ),
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: palette.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(10),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Text(
                    'TOKEN: #OUT-DRAFT',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: palette.ink700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Verified by Security on Gate Exit',
                    style: TextStyle(fontSize: 10, color: palette.ink700),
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
