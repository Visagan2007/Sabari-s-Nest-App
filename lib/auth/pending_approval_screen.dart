import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../core/services/account_role.dart';
import '../core/network/app_error_handler.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/bouncing_button.dart';
import 'auth_fluid_background.dart';

class PendingApprovalScreen extends StatefulWidget {
  const PendingApprovalScreen({
    super.key,
    required this.profile,
    required this.onSignOut,
    required this.onRefresh,
  });

  final AccountProfile profile;
  final Future<void> Function() onSignOut;
  final Future<void> Function() onRefresh;

  @override
  State<PendingApprovalScreen> createState() => _PendingApprovalScreenState();
}

class _PendingApprovalScreenState extends State<PendingApprovalScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseScale;
  late final Animation<double> _pulseOpacity;
  RealtimeChannel? _profileChannel;
  bool _isChecking = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    _pulseScale = Tween<double>(begin: 0.96, end: 1.04).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _pulseOpacity = Tween<double>(begin: 0.5, end: 0.9).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _listenForApproval();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reducedOf(context)) {
      _pulseController.stop();
      _pulseController.value = 1.0;
    } else if (!_pulseController.isAnimating &&
        TickerMode.valuesOf(context).enabled) {
      _pulseController.repeat(reverse: true);
    }
  }

  void _listenForApproval() {
    final client = Supabase.instance.client;
    _profileChannel = client
        .channel('resident_approval_${widget.profile.userId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.profile.userId,
          ),
          callback: (payload) {
            final newRecord = payload.newRecord;
            if (newRecord['is_approved'] == true) {
              if (mounted) {
                unawaited(_handleCheckStatus());
              }
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    final channel = _profileChannel;
    if (channel != null) {
      unawaited(
        Supabase.instance.client
            .removeChannel(channel)
            .then<void>((_) {})
            .catchError((Object error) {
              reportAppError(error, source: 'Approval subscription cleanup');
            }),
      );
    }
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _handleCheckStatus() async {
    if (_isChecking) return;
    setState(() => _isChecking = true);
    try {
      await widget.onRefresh();
    } catch (error) {
      if (mounted) showAppFailure(context, error);
    } finally {
      if (mounted) {
        setState(() => _isChecking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeColors.isDark;
    final cardBg = isDark
        ? const Color(0xFF1B221E).withValues(alpha: 0.85)
        : Colors.white.withValues(alpha: 0.92);
    final ink900 = isDark ? Colors.white : ThemeColors.ink900;
    final ink500 = isDark ? const Color(0xFF9EABA2) : ThemeColors.ink500;
    final ink300 = isDark ? const Color(0xFF5A665F) : const Color(0xFF9EABA2);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF141716) : AppColors.surface50,
      body: FluidBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Animated Status Icon
                    MotionEntrance(
                      index: 0,
                      child: AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return Transform.scale(
                            scale: _pulseScale.value,
                            child: Container(
                              width: 100,
                              height: 100,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFF59E0B)
                                    .withValues(alpha: 0.15),
                                border: Border.all(
                                  color: const Color(0xFFF59E0B)
                                      .withValues(alpha: _pulseOpacity.value),
                                  width: 2.5,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFF59E0B).withValues(
                                      alpha: 0.2 * _pulseOpacity.value,
                                    ),
                                    blurRadius: 30,
                                    spreadRadius: 6,
                                  ),
                                ],
                              ),
                              child: const Icon(
                                Icons.hourglass_top_rounded,
                                color: Color(0xFFF59E0B),
                                size: 48,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Headline
                    MotionEntrance(
                      index: 1,
                      child: Text(
                        'Approval Pending',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          color: ink900,
                          letterSpacing: -0.5,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Subtitle message
                    MotionEntrance(
                      index: 2,
                      child: Text(
                        'Your resident registration has been recorded and is awaiting one-time verification by the hostel admin.',
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.45,
                          color: ink500,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Registration Details Card
                    MotionEntrance(
                      index: 3,
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: ThemeColors.borderCard,
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Column(
                          children: [
                            // Status row
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Color(0xFFF59E0B),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'STATUS',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.8,
                                        color: ink300,
                                      ),
                                    ),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B)
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.3),
                                    ),
                                  ),
                                  child: const Text(
                                    'Awaiting Review',
                                    style: TextStyle(
                                      color: Color(0xFFD97706),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 28),

                            // Applicant info
                            _buildInfoRow(
                              icon: Icons.person_outline_rounded,
                              label: 'Applicant Name',
                              value: widget.profile.name ?? 'Resident',
                              ink900: ink900,
                              ink500: ink500,
                            ),
                            const SizedBox(height: 14),
                            _buildInfoRow(
                              icon: Icons.badge_outlined,
                              label: 'Category',
                              value: widget.profile.role.toUpperCase(),
                              ink900: ink900,
                              ink500: ink500,
                            ),
                            const SizedBox(height: 14),
                            _buildInfoRow(
                              icon: Icons.access_time_rounded,
                              label: 'Access',
                              value: 'Granted immediately upon approval',
                              ink900: ink900,
                              ink500: ink500,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Helpful info notice
                    MotionEntrance(
                      index: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: ThemeColors.brand700.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              color: ThemeColors.brand700,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'You can keep this screen open. When verified by admin, your dashboard will load automatically.',
                                style: TextStyle(
                                  color: ink500,
                                  fontSize: 12.5,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),

                    // Actions
                    MotionEntrance(
                      index: 5,
                      child: Column(
                        children: [
                          BouncingButton(
                            onTap: _isChecking ? null : _handleCheckStatus,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              decoration: BoxDecoration(
                                color: ThemeColors.brand700,
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: [
                                  BoxShadow(
                                    color: ThemeColors.brand700.withValues(
                                      alpha: 0.35,
                                    ),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Center(
                                child: _isChecking
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: MotionProgress(
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                                  Colors.white,
                                                ),
                                          ),
                                        ),
                                      )
                                    : const Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.refresh_rounded,
                                            color: Colors.white,
                                            size: 20,
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Check Approval Status',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          BouncingButton(
                            onTap: () => widget.onSignOut(),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Center(
                                child: Text(
                                  'Sign Out',
                                  style: TextStyle(
                                    color: ink500,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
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
        ),
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
    required Color ink900,
    required Color ink500,
  }) {
    if (MediaQuery.textScalerOf(context).scale(13.5) > 18) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: ink500),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 13.5, color: ink500),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ink900,
            ),
            textAlign: TextAlign.end,
          ),
        ],
      );
    }
    return Row(
      children: [
        Icon(icon, size: 18, color: ink500),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontSize: 13.5, color: ink500)),
        const Spacer(),
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: ink900,
            ),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
