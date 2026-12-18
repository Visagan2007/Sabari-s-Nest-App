import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_avatar.dart';

class ApplicantCard extends StatelessWidget {
  const ApplicantCard({
    super.key,
    required this.user,
    required this.isPending,
    required this.isProcessing,
    required this.isUncertain,
    required this.onApprove,
    required this.onDecline,
    required this.onCallPhone,
  });

  static final _createdAtFormat = DateFormat('dd MMM yyyy \u2022 hh:mm a');

  final Map<String, dynamic> user;
  final bool isPending;
  final bool isProcessing;
  final bool isUncertain;
  final VoidCallback onApprove;
  final VoidCallback onDecline;
  final ValueChanged<String?> onCallPhone;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final name = user['name']?.toString().trim().isNotEmpty == true
        ? user['name'].toString().trim()
        : 'Unnamed Applicant';
    final role = (user['role']?.toString() ?? 'student').trim().toLowerCase();
    final phone = user['phone']?.toString().trim();
    final institution = user['institution']?.toString().trim();
    final guardianName = user['guardian_name']?.toString().trim();
    final guardianPhone = user['guardian_phone']?.toString().trim();
    final avatarUrl = user['avatar_url']?.toString();
    final userId = user['id']?.toString().trim() ?? '';
    final actionsDisabled = isProcessing || isUncertain || userId.isEmpty;

    String dateStr = '';
    final createdAt = user['created_at']?.toString();
    if (createdAt != null && createdAt.isNotEmpty) {
      final dt = DateTime.tryParse(createdAt)?.toLocal();
      if (dt != null) dateStr = _createdAtFormat.format(dt);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isPending
              ? palette.statusWarning.withValues(alpha: 0.3)
              : palette.borderCard,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppAvatar(
                  radius: 24,
                  imageUrl: avatarUrl,
                  name: name,
                  fallback: 'R',
                  backgroundColor: isPending
                      ? palette.warningBg
                      : palette.brand700.withValues(alpha: 0.15),
                  foregroundColor: isPending
                      ? (isDark
                            ? palette.statusWarning
                            : const Color(0xFF8A5A00))
                      : palette.brand700,
                  fontSize: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(
                          color: palette.ink900,
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: role == 'student'
                                  ? const Color(0xFF3B82F6)
                                        .withValues(alpha: 0.12)
                                  : const Color(0xFF8B5CF6)
                                        .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              role.toUpperCase(),
                              style: TextStyle(
                                color: role == 'student'
                                    ? (isDark
                                          ? const Color(0xFF93C5FD)
                                          : const Color(0xFF2563EB))
                                    : (isDark
                                          ? const Color(0xFFC4B5FD)
                                          : const Color(0xFF7C3AED)),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          if (dateStr.isNotEmpty)
                            Text(
                              dateStr,
                              style: TextStyle(
                                color: palette.ink500,
                                fontSize: 11.5,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Divider(height: 24, color: palette.borderCard),
            if (institution != null && institution.isNotEmpty)
              _MetaRow(
                icon: Icons.business_outlined,
                label: institution,
                color: palette.ink500,
              ),
            if (phone != null && phone.isNotEmpty) ...[
              const SizedBox(height: 8),
              _InteractivePhoneRow(
                icon: Icons.phone_android_rounded,
                label: 'Applicant: $phone',
                semanticLabel: 'Call applicant $name at $phone',
                onCall: () => onCallPhone(phone),
                palette: palette,
              ),
            ],
            if (guardianName != null && guardianName.isNotEmpty) ...[
              const SizedBox(height: 8),
              _MetaRow(
                icon: Icons.family_restroom_rounded,
                label: 'Guardian: $guardianName',
                color: palette.ink500,
              ),
            ],
            if (guardianPhone != null && guardianPhone.isNotEmpty) ...[
              const SizedBox(height: 8),
              _InteractivePhoneRow(
                icon: Icons.phone_outlined,
                label: 'Guardian: $guardianPhone',
                semanticLabel:
                    'Call guardian ${guardianName?.isNotEmpty == true ? guardianName : 'of $name'} at $guardianPhone',
                onCall: () => onCallPhone(guardianPhone),
                palette: palette,
              ),
            ],
            if (isPending) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: actionsDisabled ? null : onDecline,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.statusDanger,
                        side: BorderSide(
                          color: palette.statusDanger.withValues(alpha: 0.4),
                        ),
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.close_rounded, size: 18),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Decline',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: MotionPress(
                      enabled: !actionsDisabled,
                      child: ElevatedButton(
                        onPressed: actionsDisabled ? null : onApprove,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: palette.brand700,
                          foregroundColor: palette.onBrand,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: isProcessing
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: MotionProgress(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: 'Approving $name',
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      palette.onBrand,
                                    ),
                                  ),
                                ),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.check_circle_rounded,
                                    color: actionsDisabled
                                        ? Theme.of(context).disabledColor
                                        : palette.onBrand,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Approve Resident',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: actionsDisabled
                                            ? Theme.of(context).disabledColor
                                            : palette.onBrand,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.verified_rounded,
                    color: palette.brand700,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Verified & Active',
                      style: TextStyle(
                        color: palette.brand700,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: actionsDisabled ? null : onDecline,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 16,
                      color: actionsDisabled
                          ? Theme.of(context).disabledColor
                          : palette.ink500,
                    ),
                    label: Text(
                      'Remove',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: actionsDisabled
                            ? Theme.of(context).disabledColor
                            : palette.ink500,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: color, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _InteractivePhoneRow extends StatelessWidget {
  const _InteractivePhoneRow({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onCall,
    required this.palette,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onCall;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: palette.ink500),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: palette.ink500, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Semantics(
          container: true,
          button: true,
          label: semanticLabel,
          onTap: onCall,
          child: ExcludeSemantics(
            child: TextButton.icon(
              onPressed: onCall,
              icon: Icon(Icons.call, size: 14, color: palette.brand700),
              label: Text(
                'Call',
                style: TextStyle(
                  color: palette.brand700,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: palette.brand700.withValues(alpha: 0.1),
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
