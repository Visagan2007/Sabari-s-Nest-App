import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/services/account_role.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/bouncing_button.dart';
import 'auth_fluid_background.dart';

class PendingApprovalScreen extends StatefulWidget {
  const PendingApprovalScreen({
    super.key,
    required this.profile,
    required this.onSignOut,
    required this.onRefresh,
    @visibleForTesting this.client,
    @visibleForTesting this.adminActionsBus,
  });

  final AccountProfile profile;
  final Future<void> Function() onSignOut;
  final Future<void> Function() onRefresh;
  final SupabaseClient? client;
  final AdminActionsBus? adminActionsBus;

  @override
  State<PendingApprovalScreen> createState() => _PendingApprovalScreenState();
}

class _PendingApprovalScreenState extends State<PendingApprovalScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulseController;
  late final CurvedAnimation _pulseScaleCurve;
  late final CurvedAnimation _pulseOpacityCurve;
  late final Animation<double> _pulseScale;
  late final Animation<double> _pulseOpacity;
  RealtimeChannel? _profileChannel;
  StreamSubscription<AdminAction>? _deletedSub;
  bool _isChecking = false;
  bool _isSigningOut = false;
  bool _canAnimate = false;

  bool get _isBusy => _isChecking || _isSigningOut;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    _pulseScaleCurve = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );
    _pulseOpacityCurve = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );

    _pulseScale = Tween<double>(
      begin: 0.96,
      end: 1.04,
    ).animate(_pulseScaleCurve);

    _pulseOpacity = Tween<double>(
      begin: 0.5,
      end: 0.9,
    ).animate(_pulseOpacityCurve);

    _listenForApproval();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        !AppMotion.reducedOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        TickerMode.valuesOf(context).enabled;
    _updatePulseAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updatePulseAnimation(state);
  }

  void _updatePulseAnimation([AppLifecycleState? lifecycle]) {
    final state = lifecycle ?? WidgetsBinding.instance.lifecycleState;
    if (!_canAnimate || (state != null && state != AppLifecycleState.resumed)) {
      _pulseController.stop();
      if (!_canAnimate) _pulseController.value = 1.0;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(PendingApprovalScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.userId != widget.profile.userId ||
        oldWidget.client != widget.client ||
        oldWidget.adminActionsBus != widget.adminActionsBus) {
      unawaited(_deletedSub?.cancel() ?? Future<void>.value());
      _deletedSub = null;
      _removeProfileChannel(oldWidget.client);
      _listenForApproval();
    }
  }

  void _listenForApproval() {
    final client = widget.client ?? Supabase.instance.client;
    final bus = widget.adminActionsBus ?? AdminActionsBus.instance;
    unawaited(_deletedSub?.cancel() ?? Future<void>.value());
    _deletedSub = bus
        .on('user_deleted')
        .where((action) => action.targets(widget.profile.userId))
        .listen((_) {
          if (mounted) {
            unawaited(_handleSignOut(force: true));
          }
        });

    _profileChannel = client
        .channel('resident_approval_${widget.profile.userId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.profile.userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            switch (payload.eventType) {
              case PostgresChangeEvent.insert:
              case PostgresChangeEvent.update:
                final newRecord = payload.newRecord;
                if (newRecord['is_approved'] == true ||
                    isStaffRole(newRecord['role'])) {
                  unawaited(_handleCheckStatus());
                }
              case PostgresChangeEvent.delete:
                unawaited(_handleSignOut(force: true));
              case PostgresChangeEvent.all:
                break;
            }
          },
        )
        .subscribe((status, error) {
          if (error != null) {
            reportAppError(error, source: 'Approval subscription');
          }
          if (status == RealtimeSubscribeStatus.subscribed) {
            _scheduleCheckStatus();
          }
        });
  }

  void _scheduleCheckStatus() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_handleCheckStatus());
      });
    } else {
      unawaited(_handleCheckStatus());
    }
  }

  void _removeProfileChannel([SupabaseClient? client]) {
    final channel = _profileChannel;
    _profileChannel = null;
    if (channel != null) {
      unawaited(
        (client ?? widget.client ?? Supabase.instance.client)
            .removeChannel(channel)
            .then<void>((_) {})
            .catchError((Object error) {
              reportAppError(error, source: 'Approval subscription cleanup');
            }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_deletedSub?.cancel() ?? Future<void>.value());
    _deletedSub = null;
    _removeProfileChannel();
    _pulseScaleCurve.dispose();
    _pulseOpacityCurve.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _handleCheckStatus() async {
    if (_isBusy) return;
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

  Future<void> _handleSignOut({bool force = false}) async {
    if (_isSigningOut || (!force && _isChecking)) return;
    setState(() => _isSigningOut = true);
    try {
      await widget.onSignOut();
    } catch (error) {
      if (mounted) showAppFailure(context, error);
    } finally {
      if (mounted) {
        setState(() => _isSigningOut = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final cardBg = (isDark ? palette.cardColor : palette.surface0).withValues(
      alpha: isDark ? 0.90 : 0.92,
    );
    final ink900 = palette.ink900;
    final secondaryText = isDark ? palette.ink500 : palette.ink700;

    return Scaffold(
      backgroundColor: isDark ? palette.surface : palette.surface50,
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
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: _pulseController,
                          child: Icon(
                            Icons.hourglass_top_rounded,
                            color: palette.statusWarning,
                            size: 48,
                          ),
                          builder: (context, child) {
                            return Transform.scale(
                              scale: _pulseScale.value,
                              child: Container(
                                width: 100,
                                height: 100,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: palette.statusWarning.withValues(
                                    alpha: 0.14,
                                  ),
                                  border: Border.all(
                                    color: palette.statusWarning.withValues(
                                      alpha: _pulseOpacity.value,
                                    ),
                                    width: 2.5,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: palette.statusWarning.withValues(
                                        alpha: 0.2 * _pulseOpacity.value,
                                      ),
                                      blurRadius: 30,
                                      spreadRadius: 6,
                                    ),
                                  ],
                                ),
                                child: child,
                              ),
                            );
                          },
                        ),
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
                          color: secondaryText,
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
                            color: palette.borderCard,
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
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Status row
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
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
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: palette.statusWarning,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'STATUS',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.8,
                                          color: secondaryText,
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
                                      color: palette.warningBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: palette.statusWarning.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      'Awaiting Review',
                                      style: TextStyle(
                                        color: palette.statusWarning,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Divider(height: 28),

                            // Applicant info
                            _buildInfoRow(
                              icon: Icons.person_outline_rounded,
                              label: 'Applicant Name',
                              value: widget.profile.name ?? 'Resident',
                              ink900: ink900,
                              secondaryText: secondaryText,
                            ),
                            const SizedBox(height: 14),
                            _buildInfoRow(
                              icon: Icons.badge_outlined,
                              label: 'Category',
                              value: widget.profile.role.toUpperCase(),
                              ink900: ink900,
                              secondaryText: secondaryText,
                            ),
                            const SizedBox(height: 14),
                            _buildInfoRow(
                              icon: Icons.access_time_rounded,
                              label: 'Access',
                              value: 'Granted immediately upon approval',
                              ink900: ink900,
                              secondaryText: secondaryText,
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
                          color: palette.brand100.withValues(
                            alpha: isDark ? 0.85 : 0.75,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: palette.brand700.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              color: palette.brand700,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'You can keep this screen open. When verified by admin, your dashboard will load automatically.',
                                style: TextStyle(
                                  color: palette.ink700,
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
                            onTap: _isBusy ? null : _handleCheckStatus,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 16,
                              ),
                              decoration: BoxDecoration(
                                color: _isSigningOut
                                    ? palette.surfaceContainer
                                    : palette.brand700,
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: _isBusy
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: palette.brand700.withValues(
                                            alpha: 0.35,
                                          ),
                                          blurRadius: 18,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                              ),
                              child: Center(
                                child: _isChecking
                                    ? SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: MotionProgress(
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            semanticsLabel:
                                                'Checking approval status',
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                                  palette.onBrand,
                                                ),
                                          ),
                                        ),
                                      )
                                    : Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.refresh_rounded,
                                            color: _isSigningOut
                                                ? palette.ink700
                                                : palette.onBrand,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Check Approval Status',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                color: _isSigningOut
                                                    ? palette.ink700
                                                    : palette.onBrand,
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
                            onTap: _isBusy ? null : _handleSignOut,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Center(
                                child: Text(
                                  _isSigningOut ? 'Signing out...' : 'Sign Out',
                                  style: TextStyle(
                                    color: secondaryText,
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
    required Color secondaryText,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (MediaQuery.textScalerOf(context).scale(13.5) > 18 ||
            constraints.maxWidth < 250) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: secondaryText),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: 13.5, color: secondaryText),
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 18, color: secondaryText),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                style: TextStyle(fontSize: 13.5, color: secondaryText),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ink900,
                ),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        );
      },
    );
  }
}
