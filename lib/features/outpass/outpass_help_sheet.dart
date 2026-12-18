import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';

Future<void> showOutpassHelpSheet(BuildContext context) {
  return showMotionBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => const _OutpassHelpSheet(),
  );
}

class _OutpassHelpSheet extends StatefulWidget {
  const _OutpassHelpSheet();

  @override
  State<_OutpassHelpSheet> createState() => _OutpassHelpSheetState();
}

class _OutpassHelpSheetState extends State<_OutpassHelpSheet> {
  String? _copyFeedback;
  bool _copyFailed = false;
  Timer? _feedbackTimer;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    super.dispose();
  }

  void _showFeedback(String message, {required bool isError}) {
    _feedbackTimer?.cancel();
    setState(() {
      _copyFeedback = message;
      _copyFailed = isError;
    });
    _feedbackTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _copyFeedback = null);
    });
  }

  Future<void> _copyPhone(String phone) async {
    try {
      await Clipboard.setData(ClipboardData(text: phone));
      if (!mounted) return;
      unawaited(HapticFeedback.selectionClick());
      _showFeedback('Copied $phone', isError: false);
    } on MissingPluginException {
      if (mounted) {
        _showFeedback(
          'Clipboard is unavailable on this device.',
          isError: true,
        );
      }
    } catch (_) {
      if (mounted) {
        _showFeedback(
          'Could not copy $phone. Please try again.',
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF161F1A) : palette.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : palette.borderCard,
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.ink500.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: palette.brand700.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.support_agent_rounded,
                        color: palette.brand700,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hostel Desk & Helpline',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: palette.ink900,
                            ),
                          ),
                          Text(
                            "Sabari's Nest Campus Support",
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.ink700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _OutpassHelpContactCard(
                  icon: Icons.shield_outlined,
                  title: 'Hostel Main Gate 1 Security',
                  subtitle: 'Biometric verification & gate assistance',
                  phone: '+91 94422 10001',
                  onCopyPhone: _copyPhone,
                ),
                const SizedBox(height: 10),
                _OutpassHelpContactCard(
                  icon: Icons.person_outline_rounded,
                  title: 'Resident Warden Office',
                  subtitle: 'Leave approvals & emergency requests',
                  phone: '+91 94422 10002',
                  onCopyPhone: _copyPhone,
                ),
                if (_copyFeedback != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    container: true,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _copyFailed ? palette.pink100 : palette.mint100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color:
                              (_copyFailed
                                      ? palette.statusDanger
                                      : palette.brand700)
                                  .withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _copyFailed
                                ? Icons.error_outline_rounded
                                : Icons.check_circle_rounded,
                            size: 16,
                            color: _copyFailed
                                ? palette.statusDanger
                                : palette.brand700,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _copyFeedback!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _copyFailed
                                    ? palette.statusDanger
                                    : palette.brand700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.warningBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: palette.statusWarning.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: palette.statusWarning,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Curfew Rule: Day outpasses require biometric check-in by 9:00 PM. In case of unexpected transit delays, notify the warden office immediately.',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: palette.statusWarning,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OutpassHelpContactCard extends StatelessWidget {
  const _OutpassHelpContactCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.phone,
    required this.onCopyPhone,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String phone;
  final ValueChanged<String> onCopyPhone;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    final infoRow = Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: palette.brand700.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: palette.brand700),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11, color: palette.ink700),
              ),
            ],
          ),
        ),
      ],
    );

    final phoneButton = BouncingButton(
      semanticLabel: 'Copy phone number $phone for $title',
      excludeChildSemantics: true,
      onTap: () => onCopyPhone(phone),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: palette.brand700,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.phone_rounded, size: 12, color: palette.onBrand),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                phone,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: palette.onBrand,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2822) : palette.surface100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : palette.borderCard,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (largeText || constraints.maxWidth < 340) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [infoRow, const SizedBox(height: 10), phoneButton],
            );
          }
          return Row(
            children: [
              Expanded(child: infoRow),
              const SizedBox(width: 8),
              phoneButton,
            ],
          );
        },
      ),
    );
  }
}
