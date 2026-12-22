import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network/app_error_handler.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/utils/phone_utils.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'curfew_policy.dart';

/// Displays warden and gate security contacts with accessible >=48x48 call actions.
Future<void> showWardenEmergencySheet(BuildContext context) {
  return showMotionBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => const _WardenEmergencySheet(),
  );
}

class _WardenEmergencySheet extends StatefulWidget {
  const _WardenEmergencySheet();

  @override
  State<_WardenEmergencySheet> createState() => _WardenEmergencySheetState();
}

class _WardenEmergencySheetState extends State<_WardenEmergencySheet> {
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

  Future<void> _copyPhoneFallback(String phone) async {
    try {
      await Clipboard.setData(ClipboardData(text: phone));
      if (!mounted) return;
      unawaited(HapticFeedback.selectionClick());
      _showFeedback('Phone number copied: $phone', isError: false);
    } on MissingPluginException {
      if (mounted) {
        _showFeedback(
          'Clipboard is unavailable on this device.',
          isError: true,
        );
      }
    } catch (error) {
      reportAppError(error, source: 'student.emergency_copy');
      if (mounted) {
        _showFeedback(
          "Couldn't copy Phone number. Please try again.",
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface0,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.ink300.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.statusDanger.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.support_agent_rounded,
                      color: palette.statusDanger,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Campus Support & SOS',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: palette.ink900,
                          ),
                        ),
                        Text(
                          "Sabari's Nest Warden & Security Desk",
                          style: TextStyle(fontSize: 12, color: palette.ink500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _EmergencyContactTile(
                icon: Icons.person_pin_circle_rounded,
                title: 'Resident Warden Office',
                subtitle: 'Leave approvals & emergencies',
                phone: '+91 94422 10002',
                onFallbackCopy: _copyPhoneFallback,
              ),
              const SizedBox(height: 10),
              _EmergencyContactTile(
                icon: Icons.shield_rounded,
                title: 'Hostel Gate 1 Security',
                subtitle: 'Biometric verification & late entries',
                phone: '+91 94422 10001',
                onFallbackCopy: _copyPhoneFallback,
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
              const SizedBox(height: 16),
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
                  children: [
                    Icon(
                      Icons.access_time_filled_rounded,
                      color: palette.statusWarning,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        StudentCurfew.sosNotice,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.statusWarning,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmergencyContactTile extends StatelessWidget {
  const _EmergencyContactTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.phone,
    required this.onFallbackCopy,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String phone;
  final Future<void> Function(String phone) onFallbackCopy;

  Future<void> _callOrCopy() async {
    final sanitized = sanitizeDialPhone(phone) ?? '';
    if (sanitized.isNotEmpty) {
      final uri = Uri(scheme: 'tel', path: sanitized);
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (error) {
        reportAppError(error, source: 'student.emergency_call');
      }
    }
    await onFallbackCopy(phone);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.borderCard),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: palette.brand700.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: palette.brand700, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: palette.ink900,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: palette.ink500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          BouncingButton(
            semanticLabel: 'Call $title',
            excludeChildSemantics: true,
            minTapTargetSize: const Size(48, 48),
            onTap: _callOrCopy,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.brand700,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.call, size: 14, color: palette.onBrand),
                    const SizedBox(width: 4),
                    Text(
                      'Call',
                      style: TextStyle(
                        color: palette.onBrand,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
