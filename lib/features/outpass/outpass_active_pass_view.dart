import 'dart:async';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/utils/bed_number.dart';
import '../../shared/widgets/app_avatar.dart';
import '../../shared/widgets/barcode_painter.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../shared/widgets/qr_code_dialog.dart';
import 'outpass_format.dart';
import 'outpass_painters.dart';

class OutpassNoActivePassCard extends StatelessWidget {
  const OutpassNoActivePassCard({
    super.key,
    required this.profile,
    required this.isAdmin,
    required this.onRequestNew,
  });

  final Map<String, dynamic>? profile;
  final bool isAdmin;
  final VoidCallback onRequestNew;

  static String _nonEmptyText(Object? value, String fallback) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return fallback;
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final roomNo = _nonEmptyText(profile?['room_no'], '—');
    final studentName = _nonEmptyText(profile?['name'], 'Resident');

    return MotionEntrance(
      key: const ValueKey('no-active-pass'),
      index: 1,
      child: Column(
        children: [
          FrostedGlassCard(
            useBlur: false,
            padding: const EdgeInsets.all(24),
            borderRadius: 20,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.mint100,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: palette.brand700.withValues(alpha: 0.3),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: palette.brand700,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: palette.brand700.withValues(alpha: 0.6),
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'CAMPUS RESIDENT • CHECKED IN',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                            color: palette.brand700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? const [Color(0xFF26382E), Color(0xFF16221B)]
                          : [palette.mint100, palette.surface100],
                    ),
                    border: Border.all(
                      color: palette.brand700.withValues(alpha: 0.25),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: palette.brand700.withValues(
                          alpha: isDark ? 0.2 : 0.1,
                        ),
                        blurRadius: 16,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.badge_outlined,
                    size: 34,
                    color: palette.brand700,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'No Active Gate Pass',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: palette.ink900,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isAdmin
                      ? 'No students currently have active or approved gate passes.'
                      : 'Hi $studentName, you are currently inside the hostel (Room $roomNo). Whenever you need to leave the campus, submit a quick outpass request.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: palette.ink700,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                if (!isAdmin)
                  BouncingButton(
                    onTap: () {
                      unawaited(HapticFeedback.lightImpact());
                      onRequestNew();
                    },
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [palette.brand700, palette.brand600],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: palette.brand700.withValues(alpha: 0.35),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_circle_outline_rounded,
                            color: palette.onBrand,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Request New Outpass',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: palette.onBrand,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: palette.onBrand,
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF141C18)
                  : palette.surface100.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : palette.borderCard,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: palette.brand700,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Hostel Exit Guidelines',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: palette.ink900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _GuidelineRow(
                  palette: palette,
                  icon: Icons.access_time_rounded,
                  title: 'Daily Curfew',
                  description: 'Day outpass curfews are strictly at 9:00 PM. Biometric punch required at Gate 1.',
                ),
                const SizedBox(height: 10),
                _GuidelineRow(
                  palette: palette,
                  icon: Icons.nights_stay_outlined,
                  title: 'Overnight & Weekend',
                  description: 'Overnight requests require parent intimation & warden approval prior to 6:00 PM.',
                ),
                const SizedBox(height: 10),
                _GuidelineRow(
                  palette: palette,
                  icon: Icons.phone_in_talk_outlined,
                  title: 'Helpline Desk',
                  description: 'In case of emergency delays, contact the hostel security desk immediately.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuidelineRow extends StatelessWidget {
  const _GuidelineRow({
    required this.palette,
    required this.icon,
    required this.title,
    required this.description,
  });

  final AppPalette palette;
  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: palette.brand700.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 14, color: palette.brand700),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                description,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.35,
                  color: palette.ink700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class OutpassActivePassView extends StatelessWidget {
  const OutpassActivePassView({
    super.key,
    required this.activePass,
    required this.profile,
    required this.actionsBlocked,
    required this.onCopyToken,
    required this.onWithdraw,
    required this.onShowHelp,
    this.signedToken,
  });

  static final _dayMonthFormat = DateFormat('EEE, dd MMM');
  static final _whitespacePattern = RegExp(r'\s+');
  static final Barcode _qrBarcode = Barcode.qrCode();

  final Map<String, dynamic> activePass;
  final Map<String, dynamic>? profile;
  final bool actionsBlocked;
  final ValueChanged<String> onCopyToken;
  final ValueChanged<String> onWithdraw;
  final VoidCallback onShowHelp;

  /// Optional server-signed `SN2.` pass token; also detected from
  /// `activePass['qr_code_data']` when it starts with `'SN2.'`.
  final String? signedToken;

  static String? _resolvedSignedToken(
    String? explicit,
    Map<String, dynamic> pass,
  ) {
    for (final candidate in [explicit, pass['qr_code_data']?.toString()]) {
      final trimmed = candidate?.trim() ?? '';
      if (trimmed.startsWith('SN2.')) return trimmed;
    }
    return null;
  }

  static String _nonEmptyText(Object? value, String fallback) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return fallback;
    return text;
  }

  static String _normalizedName(Object? value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return 'Resident Student';
    return raw.split(_whitespacePattern).where((w) => w.isNotEmpty).join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    final name = _normalizedName(profile?['name']);
    final roomNo = _nonEmptyText(profile?['room_no'], '—');
    final bedRaw = _nonEmptyText(profile?['bed_no'], '—');
    final bedNo = bedRaw == '—' ? '—' : normalizedBedNumber(bedRaw);
    final status = _nonEmptyText(activePass['status'], 'pending').toLowerCase();
    final isApproved = status == 'approved';
    final isPending = status == 'pending';
    final destination = _nonEmptyText(activePass['destination'], '—');
    final purpose = _nonEmptyText(activePass['purpose'], '');
    final leaveType = _nonEmptyText(activePass['leave_type'], 'Day Out');
    final passId = _nonEmptyText(activePass['id'], '');

    final depDateTime = TimeService.parseIst(activePass['departure_time']);
    final retDateTime = TimeService.parseIst(activePass['return_time']);

    final depDateStr = depDateTime != null
        ? _dayMonthFormat.format(depDateTime)
        : '—';
    final depTimeStr = depDateTime != null
        ? formatOutpassTime(depDateTime)
        : '—';
    final retDateStr = retDateTime != null
        ? _dayMonthFormat.format(retDateTime)
        : '—';
    final retTimeStr = retDateTime != null
        ? formatOutpassTime(retDateTime)
        : '—';

    var durationStr = '—';
    if (depDateTime != null &&
        retDateTime != null &&
        retDateTime.isAfter(depDateTime)) {
      final diff = retDateTime.difference(depDateTime);
      final h = diff.inHours;
      final m = diff.inMinutes % 60;
      durationStr = h > 0 ? (m > 0 ? '${h}h ${m}m' : '${h}h') : '${m}m';
    }

    final token = '#OUT-${shortOutpassId(activePass['id'])}';
    final now = TimeService.now();

    final String curfewHeadline;
    final String curfewSubtitle;
    final String statusBadgeText;
    final Color curfewStatusColor;
    double? progressRatio;

    if (isApproved) {
      if (depDateTime != null && now.isBefore(depDateTime)) {
        final diff = depDateTime.difference(now);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline = h > 0 ? 'Departs in ${h}h ${m}m' : 'Departs in ${m}m';
        curfewSubtitle = 'Scheduled gate exit at $depTimeStr';
        curfewStatusColor = palette.statusInfo;
        statusBadgeText = 'APPROVED • UPCOMING';
        progressRatio = 0.0;
      } else if (retDateTime != null && now.isBefore(retDateTime)) {
        final diff = retDateTime.difference(now);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline = h > 0 ? 'Curfew in ${h}h ${m}m' : 'Curfew in ${m}m';
        curfewSubtitle = 'Return to hostel by $retTimeStr (Gate 1)';
        curfewStatusColor = h <= 1 ? palette.statusWarning : palette.brand700;
        statusBadgeText = 'ACTIVE • OUTSIDE';

        if (depDateTime != null && retDateTime.isAfter(depDateTime)) {
          final total = retDateTime.difference(depDateTime).inSeconds;
          final elapsed = now.difference(depDateTime).inSeconds;
          if (total > 0) {
            progressRatio = (elapsed / total).clamp(0.0, 1.0);
          }
        }
      } else if (retDateTime != null && !now.isBefore(retDateTime)) {
        final diff = now.difference(retDateTime);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline =
            'Curfew Exceeded by ${h > 0 ? "${h}h ${m}m" : "${m}m"}';
        curfewSubtitle = 'Report to Gate 1 security & warden desk immediately';
        curfewStatusColor = palette.statusDanger;
        statusBadgeText = 'OVERDUE';
        progressRatio = 1.0;
      } else {
        curfewHeadline = 'Gate Pass Approved';
        curfewSubtitle = 'Valid for gate exit and entry';
        curfewStatusColor = palette.brand700;
        statusBadgeText = 'APPROVED';
      }
    } else {
      curfewHeadline = 'Waiting for Warden Approval';
      curfewSubtitle = 'Submitted for $leaveType. Approvals take ~15–30 mins';
      curfewStatusColor = palette.statusWarning;
      statusBadgeText = 'PENDING';
    }

    final dashedPainter = DashedLinePainter(color: palette.borderCard);

    return MotionEntrance(
      key: const ValueKey('active-pass'),
      index: 1,
      child: Column(
        children: [
          _buildCurfewHeroCard(
            palette: palette,
            isDark: isDark,
            isApproved: isApproved,
            curfewHeadline: curfewHeadline,
            curfewSubtitle: curfewSubtitle,
            statusBadgeText: statusBadgeText,
            curfewStatusColor: curfewStatusColor,
            progressRatio: progressRatio,
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141C18) : palette.surface0,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : palette.borderCard,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.07),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              children: [
                _buildTicketHeader(
                  isDark: isDark,
                  leaveType: leaveType,
                  token: token,
                ),
                _buildProfileStrip(
                  palette: palette,
                  isDark: isDark,
                  largeText: largeText,
                  name: name,
                  roomNo: roomNo,
                  bedNo: bedNo,
                ),
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 22,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(11),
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
                      width: 12,
                      height: 22,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(11),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    children: [
                      _buildItinerary(
                        palette: palette,
                        largeText: largeText,
                        depDateStr: depDateStr,
                        depTimeStr: depTimeStr,
                        retDateStr: retDateStr,
                        retTimeStr: retTimeStr,
                        durationStr: durationStr,
                      ),
                      const SizedBox(height: 14),
                      _buildDestinationPurposeBox(
                        palette: palette,
                        isDark: isDark,
                        destination: destination,
                        purpose: purpose,
                      ),
                      const SizedBox(height: 14),
                      _buildBarcodeBox(
                        context: context,
                        palette: palette,
                        isDark: isDark,
                        token: token,
                        signedQrToken: _resolvedSignedToken(
                          signedToken,
                          activePass,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _buildActionButtons(
            palette: palette,
            isDark: isDark,
            largeText: largeText,
            isPending: isPending,
            passId: passId,
            token: token,
          ),
        ],
      ),
    );
  }

  Widget _buildCurfewHeroCard({
    required AppPalette palette,
    required bool isDark,
    required bool isApproved,
    required String curfewHeadline,
    required String curfewSubtitle,
    required String statusBadgeText,
    required Color curfewStatusColor,
    required double? progressRatio,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: isApproved ? palette.mint100 : palette.warningBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: curfewStatusColor.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: curfewStatusColor.withValues(alpha: isDark ? 0.2 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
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
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: curfewStatusColor,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: curfewStatusColor.withValues(alpha: 0.7),
                            blurRadius: 6,
                            spreadRadius: 1.5,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        curfewHeadline,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: palette.ink900,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: curfewStatusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: curfewStatusColor.withValues(alpha: 0.35),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    statusBadgeText,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                      color: curfewStatusColor,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Text(
              curfewSubtitle,
              style: TextStyle(fontSize: 11.5, color: palette.ink700),
            ),
          ),
          if (progressRatio != null) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: MotionProgress(
                  child: LinearProgressIndicator(
                    value: progressRatio,
                    backgroundColor: isDark
                        ? Colors.white.withValues(alpha: 0.1)
                        : Colors.black.withValues(alpha: 0.08),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      curfewStatusColor,
                    ),
                    minHeight: 4,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTicketHeader({
    required bool isDark,
    required String leaveType,
    required String token,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF1C2721), Color(0xFF141E19)]
              : const [Color(0xFF2C4F46), Color(0xFF3B675C)],
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(17)),
      ),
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.confirmation_number_outlined,
                      color: Colors.white.withValues(alpha: 0.9),
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        "SABARI'S NEST RESIDENCE",
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    leaveType.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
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
                    const Text(
                      'DIGITAL GATE PASS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Hostel Gate 1 • Biometric Desk',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                BouncingButton(
                  semanticLabel: 'Copy pass token $token',
                  excludeChildSemantics: true,
                  onTap: () => onCopyToken(token),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            token,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.copy_rounded,
                          color: Colors.white,
                          size: 11,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileStrip({
    required AppPalette palette,
    required bool isDark,
    required bool largeText,
    required String name,
    required String roomNo,
    required String bedNo,
  }) {
    final avatar = AppAvatar(
      imageUrl: profile?['avatar_url'] as String?,
      name: name,
      radius: 17,
      backgroundColor: palette.brand100,
      foregroundColor: palette.brand700,
      fontSize: 12,
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: palette.ink900,
            fontSize: 13.5,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 1),
        Text(
          'Room $roomNo • Bed $bedNo • Resident',
          style: TextStyle(color: palette.ink700, fontSize: 11),
        ),
      ],
    );

    final verifiedChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: palette.brand700.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.shield_outlined, size: 12, color: palette.brand700),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Verified',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: palette.brand700,
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18221D) : palette.surface50,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (largeText || constraints.maxWidth < 260) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: 10),
                    Expanded(child: details),
                  ],
                ),
                const SizedBox(height: 8),
                verifiedChip,
              ],
            );
          }
          return Row(
            children: [
              avatar,
              const SizedBox(width: 10),
              Expanded(flex: 2, child: details),
              const SizedBox(width: 8),
              Flexible(child: verifiedChip),
            ],
          );
        },
      ),
    );
  }

  Widget _buildItinerary({
    required AppPalette palette,
    required bool largeText,
    required String depDateStr,
    required String depTimeStr,
    required String retDateStr,
    required String retTimeStr,
    required String durationStr,
  }) {
    final depBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.flight_takeoff_rounded,
              size: 14,
              color: palette.brand700,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                'DEPARTURE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.6,
                  color: palette.ink700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          depTimeStr,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: palette.ink900,
          ),
        ),
        const SizedBox(height: 1),
        Text(depDateStr, style: TextStyle(fontSize: 11, color: palette.ink700)),
      ],
    );

    final durationPill = Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: palette.mint100,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: palette.brand700.withValues(alpha: 0.25),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timelapse_rounded, size: 12, color: palette.brand700),
              const SizedBox(width: 4),
              Text(
                durationStr,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: palette.brand700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 16, height: 1, color: palette.borderCard),
            Icon(Icons.arrow_forward_rounded, size: 11, color: palette.ink500),
            Container(width: 16, height: 1, color: palette.borderCard),
          ],
        ),
      ],
    );

    Widget buildRetBlock(CrossAxisAlignment alignment) {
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
              Icon(
                Icons.flight_land_rounded,
                size: 14,
                color: palette.statusWarning,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  'RETURN CURFEW',
                  textAlign: isEnd ? TextAlign.end : TextAlign.start,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                    color: palette.ink700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            retTimeStr,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: palette.ink900,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            retDateStr,
            style: TextStyle(fontSize: 11, color: palette.ink700),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (largeText || constraints.maxWidth < 300) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              depBlock,
              const SizedBox(height: 10),
              durationPill,
              const SizedBox(height: 10),
              buildRetBlock(CrossAxisAlignment.start),
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: depBlock),
            const SizedBox(width: 6),
            Flexible(child: durationPill),
            const SizedBox(width: 6),
            Expanded(child: buildRetBlock(CrossAxisAlignment.end)),
          ],
        );
      },
    );
  }

  Widget _buildDestinationPurposeBox({
    required AppPalette palette,
    required bool isDark,
    required String destination,
    required String purpose,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF19221E)
            : palette.surface100.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : palette.borderCard,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: palette.brand700.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.location_on_rounded,
                  size: 14,
                  color: palette.brand700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'DESTINATION',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                        color: palette.ink700,
                      ),
                    ),
                    Text(
                      destination,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (purpose.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(
                height: 1,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : palette.borderCard,
              ),
            ),
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: palette.statusWarning.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.edit_note_rounded,
                    size: 14,
                    color: palette.statusWarning,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PURPOSE / REASON',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5,
                          color: palette.ink700,
                        ),
                      ),
                      Text(
                        purpose,
                        style: TextStyle(fontSize: 12, color: palette.ink700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBarcodeBox({
    required BuildContext context,
    required AppPalette palette,
    required bool isDark,
    required String token,
    String? signedQrToken,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F1512) : const Color(0xFFF4F6F5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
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
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 13,
                      color: palette.brand700,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'GATE SCANNER CODE',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: palette.brand700,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  'BIOMETRIC DESK 1',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                    color: palette.ink700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (signedQrToken != null) ...[
            Semantics(
              button: true,
              label: 'Enlarge outpass QR code',
              child: Tooltip(
                message: 'Tap to enlarge QR code',
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => showExpandedQrDialog(
                      context,
                      data: signedQrToken,
                      title: 'Outpass QR Code',
                      subtitle: token,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: SizedBox.square(
                        dimension: 180,
                        child: CustomPaint(
                          key: const ValueKey('outpass-signed-qr-code'),
                          painter: EncodedBarcodePainter(
                            data: signedQrToken,
                            barcode: _qrBarcode,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tap QR to enlarge for gate scanner',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: palette.brand700,
              ),
            ),
          ] else
            SizedBox(
              height: 38,
              width: double.infinity,
              child: CustomPaint(
                painter: BarcodeCustomPainter(
                  data: token,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.88)
                      : palette.ink900,
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            '* $token *',
            style: TextStyle(
              fontSize: 11.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
              letterSpacing: 3,
              color: palette.ink700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Present this screen to security officer upon hostel exit & entry',
            style: TextStyle(fontSize: 9.5, color: palette.ink700),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons({
    required AppPalette palette,
    required bool isDark,
    required bool largeText,
    required bool isPending,
    required String passId,
    required String token,
  }) {
    if (isPending) {
      final canWithdraw = !actionsBlocked && passId.isNotEmpty;
      return Column(
        children: [
          BouncingButton(
            onTap: canWithdraw ? () => onWithdraw(passId) : null,
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: palette.pink100,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: palette.statusDanger.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.cancel_outlined,
                    size: 16,
                    color: canWithdraw ? palette.statusDanger : palette.ink500,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Cancel & Withdraw Request',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: canWithdraw
                            ? palette.statusDanger
                            : palette.ink500,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionPress(
            child: TextButton.icon(
              onPressed: onShowHelp,
              icon: Icon(
                Icons.support_agent_rounded,
                size: 15,
                color: palette.ink700,
              ),
              label: Text(
                'Need Urgent Approval? Contact Warden',
                style: TextStyle(fontSize: 12, color: palette.ink700),
              ),
            ),
          ),
        ],
      );
    }

    final copyButton = BouncingButton(
      semanticLabel: 'Copy pass token $token',
      excludeChildSemantics: true,
      onTap: () => onCopyToken(token),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.brand700,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: palette.brand700.withValues(alpha: 0.25),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.copy_rounded, color: palette.onBrand, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Copy Token',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.onBrand,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final helplineButton = BouncingButton(
      onTap: onShowHelp,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E2822) : palette.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : palette.borderCard,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.support_agent_rounded,
              size: 16,
              color: palette.brand700,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'Hostel Helpline',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.ink900,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (largeText || constraints.maxWidth < 320) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [copyButton, const SizedBox(height: 10), helplineButton],
          );
        }
        return Row(
          children: [
            Expanded(child: copyButton),
            const SizedBox(width: 10),
            Expanded(child: helplineButton),
          ],
        );
      },
    );
  }
}
