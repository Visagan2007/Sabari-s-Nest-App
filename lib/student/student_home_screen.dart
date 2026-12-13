import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/services/account_role.dart';
import '../core/network/app_connectivity.dart';
import '../shared/utils/bed_number.dart';
import '../shared/widgets/bouncing_button.dart';
import '../shared/glass/frosted_glass_card.dart';
import '../core/services/time_service.dart';
import '../features/mess/mess_menu_card.dart';
import 'payments/payments_models.dart';
import 'payments/payments_repository.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../core/state/load_state.dart';
import '../core/services/student_read_cache.dart';
import 'payments/widgets/payments_theme.dart';

class StudentHomeScreen extends StatefulWidget {
  final Function(int targetTab) onNavigateTab;
  final VoidCallback? onProfileRefresh;
  final AccountProfile? initialProfile;

  const StudentHomeScreen({
    super.key,
    required this.onNavigateTab,
    this.onProfileRefresh,
    this.initialProfile,
  });

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  static const _mealCacheKey = 'home.meals';
  static const _mealTypes = {'breakfast', 'lunch', 'dinner'};

  final _supabase = Supabase.instance.client;
  late final _payments = PaymentsRepository(_supabase);
  AccountProfile? _launchProfile;

  String _firstName = 'Student';
  String? _roomNo;
  String? _bedNo;
  bool _profileKnown = false;

  num? _amountDue;
  String? _rentMonth;
  String? _dueDateStr;
  String? _rentStatus;
  final _rentLoad = LoadStateController();
  late final _rentRefresh = RefreshCoordinator(_loadRentData);

  String? _mealDate;
  Set<String> _attendingMeals = const {};
  final _mealLoad = LoadStateController();
  late final _mealRefresh = RefreshCoordinator(_loadMealData);

  StreamSubscription<AdminAction>? _adminSub;
  RealtimeChannel? _messChannel;

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
      _launchProfile = profile;
      _applyProfile(profile.name, profile.roomNo, profile.bedNo);
    }
    unawaited(_rentRefresh.refresh());
    unawaited(_mealRefresh.refresh());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _setupRealtime();
    });
  }

  @override
  void didUpdateWidget(StudentHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final profile = widget.initialProfile;
    if (!identical(oldWidget.initialProfile, profile) &&
        profile != null &&
        profile.userId == _supabase.auth.currentUser?.id) {
      _applyProfile(profile.name, profile.roomNo, profile.bedNo);
    }
  }

  void _applyProfile(String? name, String? room, String? bed) {
    final fullName = name?.trim() ?? '';
    _firstName = fullName.isEmpty
        ? 'Student'
        : fullName.split(RegExp(r'\s+')).first;
    _roomNo = room;
    _bedNo = bed == null ? null : legacyBedNumber(bed) ?? bed;
    _profileKnown = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rentRefresh.bindTo(context);
    _mealRefresh.bindTo(context);
  }

  @override
  void dispose() {
    _rentRefresh.dispose();
    _mealRefresh.dispose();
    _rentLoad.dispose();
    _mealLoad.dispose();
    _adminSub?.cancel();
    if (_messChannel != null) _supabase.removeChannel(_messChannel!);
    super.dispose();
  }

  void _setupRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    _adminSub = AdminActionsBus.instance
        .on('rent_updated')
        .where((action) => action.targets(user.id))
        .listen((_) {
          _payments.invalidate(user.id);
          _rentRefresh.schedule();
        });

    var subscribedBefore = false;
    _messChannel = _supabase
        .channel('student_home:mess')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'resident_id',
            value: user.id,
          ),
          callback: (_) => _mealRefresh.schedule(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'resident_id',
            value: user.id,
          ),
          callback: (_) {
            _payments.invalidate(user.id);
            _rentRefresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: user.id,
          ),
          callback: (_) {
            _payments.invalidate(user.id);
            _rentRefresh.schedule();
            widget.onProfileRefresh?.call();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            // Initial HTTP reads already run. Reconcile after a recovery
            // without issuing a duplicate read on a healthy launch.
            if (subscribedBefore || _rentLoad.phase == LoadPhase.failed) {
              _payments.invalidate(user.id);
              _rentRefresh.schedule();
            }
            if (subscribedBefore || _mealLoad.phase == LoadPhase.failed) {
              _mealRefresh.schedule();
            }
            subscribedBefore = true;
          }
        });
  }

  Future<void> _refreshRentData() {
    final uid = _supabase.auth.currentUser?.id;
    if (uid != null) _payments.invalidate(uid);
    return _rentRefresh.refresh();
  }

  Future<void> _fetchHomeData() =>
      Future.wait<void>([_refreshRentData(), _mealRefresh.refresh()]);

  Future<void> _loadRentData() {
    final launchProfile = _launchProfile;
    _launchProfile = null;
    final suppliedProfile = widget.initialProfile;
    return _loadSection<PaymentsSnapshot>(
      state: _rentLoad,
      source: 'student.home.rent',
      restore: (session, _) => _payments.readCached(session.user.id),
      fetch: (session) => _payments.fetch(session.user.id),
      apply: (snapshot, cached) {
        _processRent(snapshot);
        if (cached || !identical(suppliedProfile, widget.initialProfile)) {
          return;
        }
        final profile = snapshot.profile;
        _applyProfile(
          launchProfile?.name ?? profile.name,
          launchProfile == null ? profile.roomNo : launchProfile.roomNo,
          launchProfile == null ? profile.bedNo : launchProfile.bedNo,
        );
      },
    );
  }

  static String get _today =>
      DateFormat('yyyy-MM-dd').format(TimeService.now());

  Future<void> _loadMealData() {
    final date = _today;
    if (_mealDate != date) {
      _mealDate = date;
      _attendingMeals = const {};
      _mealLoad.reset();
    }
    return _loadSection<Set<String>>(
      state: _mealLoad,
      source: 'student.home.meals',
      matchesQuery: () => _mealDate == date,
      restore: (_, scope) => StudentReadCache.instance.read<Set<String>?>(
        scope,
        _mealCacheKey,
        (json) {
          if (json is! Map || json['date'] != date || json['meals'] is! List) {
            return null;
          }
          return (json['meals'] as List).whereType<String>().toSet();
        },
      ),
      fetch: (session) async {
        final rows = await _supabase
            .from('mess_opt_ins')
            .select('meal_type')
            .eq('resident_id', session.user.id)
            .eq('opt_in_date', date);
        return {
          for (final row in rows)
            if (row['meal_type'] is String)
              (row['meal_type'] as String).toLowerCase(),
        }.intersection(_mealTypes);
      },
      apply: (meals, cached) {
        _attendingMeals = meals;
        final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
        if (!cached && scope != null) {
          unawaited(
            StudentReadCache.instance.write(scope, _mealCacheKey, {
              'date': date,
              'meals': meals.toList(),
            }),
          );
        }
      },
      cacheKey: _mealCacheKey,
    );
  }

  Future<void> _loadSection<T>({
    required LoadStateController state,
    required String source,
    required Future<T?> Function(Session, String) restore,
    required Future<T> Function(Session) fetch,
    required void Function(T, bool cached) apply,
    String? cacheKey,
    bool Function()? matchesQuery,
  }) async {
    if (!mounted) return;
    final session = _supabase.auth.currentSession;
    if (session == null) {
      state.fail(const AppSessionExpiredException());
      return;
    }
    final scope = StudentReadCache.scopeFor(session);
    bool isCurrent() {
      final current = _supabase.auth.currentSession;
      return mounted &&
          current?.user.id == session.user.id &&
          StudentReadCache.scopeFor(current) == scope;
    }

    state.begin();
    var canRestore = true;
    if (!state.hasLoaded && scope != null) {
      unawaited(
        restore(session, scope)
            .then((cached) {
              final error = state.error;
              if (cached == null ||
                  !canRestore ||
                  !isCurrent() ||
                  matchesQuery?.call() == false ||
                  state.hasLoaded ||
                  (error != null && !AppFailure.from(error).canRetry)) {
                return;
              }
              apply(cached, true);
              state.seedCached();
            })
            .catchError((Object error) {
              reportAppError(error, source: '$source.cache');
            }),
      );
    }

    try {
      final data = await fetch(session)
          .timeout(StudentReadCache.requestTimeout);
      canRestore = false;
      if (!isCurrent() || matchesQuery?.call() == false) return;
      apply(data, false);
      state.succeed();
    } catch (error) {
      if (!isCurrent() || matchesQuery?.call() == false) return;
      final kind = AppFailure.from(error).kind;
      canRestore =
          kind != FailureKind.sessionExpired && kind != FailureKind.permission;
      if (!canRestore && scope != null && cacheKey != null) {
        unawaited(StudentReadCache.instance.remove(scope, cacheKey));
      }
      reportAppError(error, source: source);
      state.fail(error);
    }
  }

  void _processRent(PaymentsSnapshot snapshot) {
    if (snapshot.invoices.isEmpty) {
      _amountDue = null;
      _rentMonth = null;
      _dueDateStr = null;
      _rentStatus = 'paid';
      return;
    }

    final displayInv = snapshot.primaryInvoice!;
    _amountDue = snapshot.hasDues ? snapshot.totalDue : displayInv.amountDue;
    _rentMonth = displayInv.monthYear;
    _rentStatus = snapshot.hasDues ? 'pending' : 'paid';
    _dueDateStr = null;

    if (snapshot.hasDues && displayInv.dueDate != null) {
      final due = displayInv.dueDate;
      if (due != null) {
        final now = TimeService.now();
        final dueDay = DateTime.utc(due.year, due.month, due.day);
        final today = DateTime.utc(now.year, now.month, now.day);
        final diff = dueDay.difference(today).inDays;
        if (diff < 0) {
          _dueDateStr = 'Overdue by ${-diff} ${-diff == 1 ? 'day' : 'days'}';
        } else if (diff == 0) {
          _dueDateStr = 'Due today';
        } else if (diff == 1) {
          _dueDateStr = 'Due tomorrow';
        } else {
          _dueDateStr = 'Due in $diff days';
        }
      }
    }
  }

  void _showWardenEmergencySheet(BuildContext context) {
    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final isDark = ThemeColors.isDark;
        return Container(
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ThemeColors.ink300.withValues(alpha: 0.5),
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
                        color: ThemeColors.statusDanger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.support_agent_rounded,
                        color: ThemeColors.statusDanger,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Campus Support & SOS",
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: ThemeColors.ink900,
                            ),
                          ),
                          Text(
                            "Sabari's Nest Warden & Security Desk",
                            style: TextStyle(
                              fontSize: 12,
                              color: ThemeColors.ink500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                _buildEmergencyContactTile(
                  icon: Icons.person_pin_circle_rounded,
                  title: 'Resident Warden Office',
                  subtitle: 'Leave approvals & emergencies',
                  phone: '+91 94422 10002',
                  isDark: isDark,
                ),
                const SizedBox(height: 10),
                _buildEmergencyContactTile(
                  icon: Icons.shield_rounded,
                  title: 'Hostel Gate 1 Security',
                  subtitle: 'Biometric verification & late entries',
                  phone: '+91 94422 10001',
                  isDark: isDark,
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF2E2416)
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.access_time_filled_rounded,
                        color: Color(0xFFD97706),
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Gate curfew is 8:30 PM. Transit delay? Call warden desk immediately.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isDark
                                ? const Color(0xFFFCD34D)
                                : const Color(0xFF92400E),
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
        );
      },
    );
  }

  Widget _buildEmergencyContactTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required String phone,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2822) : ThemeColors.surface100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : ThemeColors.borderCard,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: ThemeColors.brand700.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: ThemeColors.brand700, size: 20),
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
                    color: ThemeColors.ink900,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
          BouncingButton(
            onTap: () async {
              final uri = Uri(
                scheme: 'tel',
                path: phone.replaceAll(RegExp(r'[^0-9+]'), ''),
              );
              try {
                if (await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (error) {
                reportAppError(error, source: 'student.emergency_call');
              }
              if (mounted) {
                await copyWithFeedback(context, phone, 'Phone number');
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ThemeColors.brand700,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.call,
                    size: 13,
                    color: Theme.of(context).colorScheme.onPrimary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Call',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_rentLoad, _mealLoad]),
      builder: (context, _) {
        for (final state in [_rentLoad, _mealLoad]) {
          final error = state.error;
          if (error != null && AppFailure.from(error).requiresSignIn) {
            return AppFailureView(error: error);
          }
        }
        return Column(
          children: [
            GroupedLoadStateBanner(
              states: [_rentLoad, _mealLoad],
              onRetry: _fetchHomeData,
            ),
            Expanded(child: _buildContent(context)),
          ],
        );
      },
    );
  }

  Widget _buildSectionStatus(
    BuildContext context, {
    required LoadStateController state,
    required String loading,
    required Future<void> Function() onRetry,
  }) {
    final error = state.error;
    final offline = AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final failure = error == null
        ? null
        : AppFailure.from(error, offline: offline);
    final label =
        failure?.title ??
        (offline
            ? 'Connect to load this information.'
            : state.isSlow
            ? 'Still loading. Check your connection.'
            : loading);
    return Semantics(
      liveRegion: failure != null || state.isSlow,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          if (failure?.canRetry == true)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final now = TimeService.now();
    final hour = now.hour;
    String greeting;
    if (hour < 12) {
      greeting = 'Good morning';
    } else if (hour < 17) {
      greeting = 'Good afternoon';
    } else {
      greeting = 'Good evening';
    }

    // Curfew calculation (IST wall clock on both sides — see TimeService.now)
    final curfewTarget = TimeService.istWallClock(
      now.year,
      now.month,
      now.day,
      20,
      30,
    );
    final isCurfewPassed = now.isAfter(curfewTarget);
    final curfewDiff = curfewTarget.difference(now);

    String curfewText;
    Color curfewBg;
    Color curfewColor;
    IconData curfewIcon;

    if (!isCurfewPassed) {
      if (curfewDiff.inHours < 2) {
        final m = curfewDiff.inMinutes;
        curfewText = m >= 60 ? 'Curfew in 1h ${m % 60}m' : 'Curfew in ${m}m';
        curfewBg = ThemeColors.warningBg;
        curfewColor = ThemeColors.statusWarning;
        curfewIcon = Icons.warning_amber_rounded;
      } else {
        curfewText = 'Curfew: 8:30 PM';
        curfewBg = ThemeColors.surfaceContainer;
        curfewColor = ThemeColors.ink700;
        curfewIcon = Icons.nightlight_round;
      }
    } else {
      curfewText = 'Curfew Active (8:30 PM)';
      curfewBg = ThemeColors.pink100;
      curfewColor = ThemeColors.statusDanger;
      curfewIcon = Icons.lock_clock;
    }

    return RefreshIndicator(
      color: ThemeColors.brand700,
      backgroundColor: ThemeColors.surface0,
      onRefresh: () async {
        await _fetchHomeData();
        widget.onProfileRefresh?.call();
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.only(
          left: 20.0,
          right: 20.0,
          top: 16.0,
          bottom: 120.0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Serene Greeting Header
            MotionEntrance(
              index: 0,
              child: Text(
                '$greeting, $_firstName 🌿',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(switch ((_roomNo, _bedNo)) {
              (final room?, final bed?) => 'Room $room • Bed $bed',
              (final room?, null) => 'Room $room',
              _ when _profileKnown => 'Room not assigned yet',
              _ => 'Room details unavailable',
            }, style: TextStyle(fontSize: 13, color: ThemeColors.ink500)),
            const SizedBox(height: 16),

            // 2. Micro Status Badges (Wrap to prevent overflow on any screen size)
            MotionEntrance(
              index: 1,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildMicroBadge(
                    'Resident Active',
                    ThemeColors.mint100,
                    ThemeColors.brand700,
                    Icons.check_circle_rounded,
                    ThemeColors.brand700,
                  ),
                  _buildMicroBadge(
                    curfewText,
                    curfewBg,
                    curfewColor,
                    curfewIcon,
                    curfewColor,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // 3. Hero Rent Card
            MotionEntrance(index: 2, child: _buildRentCard(context)),
            const SizedBox(height: 20),

            // 4. Dining & Mess Meal Plan Card
            MotionEntrance(index: 3, child: _buildMessCard(context)),
            const SizedBox(height: 24),

            // 5. Discreet Campus Support / Warden Helpdesk Action
            MotionEntrance(
              index: 4,
              child: BouncingButton(
                onTap: () => _showWardenEmergencySheet(context),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: ThemeColors.surface50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: ThemeColors.borderCard),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.shield_outlined,
                          color: ThemeColors.brand700,
                          size: 17,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Campus Support Desk",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            Text(
                              "Warden & Security Gate assistance",
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: ThemeColors.ink500,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMicroBadge(
    String text,
    Color bgColor,
    Color textColor,
    IconData icon,
    Color iconColor,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRentCard(BuildContext context) {
    if (!_rentLoad.hasLoaded) {
      return FrostedGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rent summary', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            _buildSectionStatus(
              context,
              state: _rentLoad,
              loading: 'Loading rent summary…',
              onRetry: _refreshRentData,
            ),
          ],
        ),
      );
    }
    final isDark = ThemeColors.isDark;

    if (_amountDue == null) {
      return const SizedBox.shrink();
    }

    final isPaid = _rentStatus == 'paid';

    return BouncingButton(
      onTap: () => widget.onNavigateTab(2), // Switch to Payments tab
      child: FrostedGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF19221E), const Color(0xFF19221E)]
              : (isPaid
                    ? [const Color(0xFF2C5E53), const Color(0xFF3A786B)]
                    : [
                        const Color(0xFF3A655B).withValues(alpha: 0.95),
                        const Color(0xFF4C786D).withValues(alpha: 0.95),
                      ]),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: isDark
              ? const Color(0xFF283630)
              : Colors.white.withValues(alpha: 0.25),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.4)
                : const Color(0xFF3A655B).withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "SABARI'S NEST DUES",
                      style: TextStyle(
                        color: ThemeColors.isDark
                            ? ThemeColors.brand700
                            : ThemeColors.mint500,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "$_rentMonth Rent",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                if (!isPaid)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.pink100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _dueDateStr ?? 'Due Soon',
                      style: TextStyle(
                        color: ThemeColors.statusDanger,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'PAID',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Text(
                  '₹${isPaid ? 0 : _amountDue}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -1,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 5.0, left: 4.0),
                  child: Text(
                    '/ month',
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (!isPaid)
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isDark ? ThemeColors.brand700 : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      color: isDark
                          ? const Color(0xFF121A18)
                          : ThemeColors.statusWarning,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Pay via UPI / GPay',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: isDark
                              ? const Color(0xFF121A18)
                              : const Color(0xFF3A655B),
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle, color: Colors.white, size: 18),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Payment Complete • View Ledger',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessCard(BuildContext context) {
    final now = TimeService.now();
    final hour = now.hour;

    String currentMeal;
    if (hour < 10) {
      currentMeal = 'Breakfast';
    } else if (hour < 15) {
      currentMeal = 'Lunch';
    } else if (hour < 18) {
      currentMeal = 'Evening Snacks';
    } else if (hour < 22) {
      currentMeal = 'Dinner';
    } else {
      currentMeal = 'Tomorrow\'s Breakfast';
    }

    return BouncingButton(
      onTap: () {
        Navigator.push(
          context,
          MotionPageRoute(builder: (context) => const MessMealPlanScreen()),
        ).then((_) => _mealRefresh.refresh());
      },
      child: FrostedGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: ThemeColors.mint100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.restaurant_menu,
                    color: ThemeColors.brand700,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Mess Meal Plan",
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Next meal: $currentMeal • Tap to edit meals",
                        style: TextStyle(
                          fontSize: 12,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: ThemeColors.ink500),
              ],
            ),
            const SizedBox(height: 14),
            if (_mealDate != _today)
              TextButton(
                onPressed: _mealRefresh.refresh,
                child: const Text('Refresh meal choices'),
              )
            else if (_mealLoad.hasLoaded)
              Row(
                children: [
                  _buildMealChip(
                    'Breakfast',
                    _attendingMeals.contains('breakfast'),
                  ),
                  const SizedBox(width: 8),
                  _buildMealChip('Lunch', _attendingMeals.contains('lunch')),
                  const SizedBox(width: 8),
                  _buildMealChip('Dinner', _attendingMeals.contains('dinner')),
                ],
              )
            else
              _buildSectionStatus(
                context,
                state: _mealLoad,
                loading: 'Loading meal choices…',
                onRetry: _mealRefresh.refresh,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMealChip(String label, bool isAttending) {
    final isDark = ThemeColors.isDark;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: isAttending
              ? (isDark ? const Color(0xFF1B3125) : ThemeColors.mint100)
              : (isDark ? const Color(0xFF1E2421) : ThemeColors.surface100),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isAttending
                ? ThemeColors.brand700.withValues(alpha: 0.3)
                : ThemeColors.borderCard,
          ),
        ),
        child: Column(
          children: [
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ThemeColors.ink900,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isAttending
                      ? Icons.check_circle_rounded
                      : Icons.cancel_outlined,
                  size: 11,
                  color: isAttending
                      ? ThemeColors.brand700
                      : ThemeColors.ink500,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    isAttending ? 'Going' : 'Skip',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                      color: isAttending
                          ? ThemeColors.brand700
                          : ThemeColors.ink500,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
