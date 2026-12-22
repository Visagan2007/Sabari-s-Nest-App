import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/account_role.dart';
import '../core/services/student_read_cache.dart';
import '../core/services/time_service.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../features/mess/mess_menu_card.dart';
import '../shared/utils/bed_number.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'home/curfew_policy.dart';
import 'home/home_cards.dart';
import 'home/warden_emergency_sheet.dart';
import 'payments/payments_models.dart';
import 'payments/payments_repository.dart';

class StudentHomeScreen extends StatefulWidget {
  final Function(int targetTab) onNavigateTab;
  final VoidCallback? onProfileRefresh;
  final AccountProfile? initialProfile;
  final SupabaseClient? client;

  const StudentHomeScreen({
    super.key,
    required this.onNavigateTab,
    this.onProfileRefresh,
    this.initialProfile,
    @visibleForTesting this.client,
  });

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  static const _mealCacheKey = 'home.meals';
  static final _whitespacePattern = RegExp(r'\s+');
  static const _mealTypes = {'breakfast', 'lunch', 'dinner'};
  static final _isoDateFormat = DateFormat('yyyy-MM-dd');

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  late PaymentsRepository _payments = PaymentsRepository(_supabase);
  AccountProfile? _launchProfile;

  String _firstName = 'Student';
  String? _roomNo;
  String? _bedNo;
  bool _profileKnown = false;

  PaymentsSnapshot? _lastSnapshot;
  num? _amountDue;
  String? _rentBillingLabel;
  String? _dueDateStr;
  String? _rentStatus;
  final _rentLoad = LoadStateController();
  late final _rentRefresh = RefreshCoordinator(_loadRentData);

  String? _mealDate;
  late String _activeDay = _today;
  Set<String> _attendingMeals = const {};
  final _mealLoad = LoadStateController();
  late final _mealRefresh = RefreshCoordinator(_loadMealData);
  late final Listenable _combinedLoads = Listenable.merge([
    _rentLoad,
    _mealLoad,
  ]);

  StreamSubscription<AdminAction>? _adminSub;
  RealtimeChannel? _messChannel;
  bool _resyncOnJoin = false;
  bool _hasSubscribedOnce = false;
  Timer? _rolloverTimer;
  late final AppLifecycleListener _lifecycle;

  static String _formatDate(DateTime istNow) => _isoDateFormat.format(istNow);
  static String get _today => _formatDate(TimeService.now());

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
      _launchProfile = profile;
      _applyProfile(profile.name, profile.roomNo, profile.bedNo);
    }
    _scheduleRolloverTimer();
    _lifecycle = AppLifecycleListener(onResume: _handleAppResumed);
    unawaited(_rentRefresh.refresh());
    unawaited(_mealRefresh.refresh());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _setupRealtime();
    });
  }

  @override
  void didUpdateWidget(StudentHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _teardownRealtime();
      _payments = PaymentsRepository(_supabase);
      _setupRealtime();
      unawaited(_fetchHomeData());
    }
    final profile = widget.initialProfile;
    if (!identical(oldWidget.initialProfile, profile)) {
      if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
        final userChanged = oldWidget.initialProfile?.userId != profile.userId;
        _applyProfile(profile.name, profile.roomNo, profile.bedNo);
        if (userChanged) {
          _launchProfile = profile;
          _lastSnapshot = null;
          _amountDue = null;
          _rentBillingLabel = null;
          _dueDateStr = null;
          _rentStatus = null;
          _attendingMeals = const {};
          _rentLoad.reset();
          _mealLoad.reset();
          _setupRealtime();
          unawaited(_fetchHomeData());
        }
      } else if (profile == null && oldWidget.initialProfile != null) {
        _launchProfile = null;
        unawaited(_refreshRentData());
      }
    }
  }

  void _applyProfile(String? name, String? room, String? bed) {
    final fullName = name?.trim() ?? '';
    _firstName = fullName.isEmpty
        ? 'Student'
        : fullName.split(_whitespacePattern).first;
    final trimmedRoom = room?.trim() ?? '';
    final trimmedBed = bed?.trim() ?? '';
    _roomNo = trimmedRoom.isEmpty ? null : trimmedRoom;
    _bedNo = trimmedBed.isEmpty ? null : normalizedBedNumber(trimmedBed);
    _profileKnown = true;
  }

  void _scheduleRolloverTimer([DateTime? currentNow]) {
    _rolloverTimer?.cancel();
    final now = currentNow ?? TimeService.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final nextMidnight = today.add(const Duration(days: 1));
    var delay = nextMidnight.difference(now);
    if (delay <= Duration.zero) {
      delay = const Duration(milliseconds: 50);
    }
    _rolloverTimer = Timer(delay, _onRolloverTimer);
  }

  void _onRolloverTimer() {
    if (!mounted) return;
    _handleDayRollover();
  }

  void _handleAppResumed() {
    if (!mounted) return;
    _handleDayRollover();
  }

  void _handleDayRollover() {
    final now = TimeService.now();
    _scheduleRolloverTimer(now);
    final today = _formatDate(now);
    if (today != _activeDay) {
      _activeDay = today;
      if (_lastSnapshot != null) {
        _processRent(_lastSnapshot!);
      }
      setState(() {});
      unawaited(_mealRefresh.refresh());
      unawaited(_rentRefresh.refresh());
    } else {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rentRefresh.bindTo(context);
    _mealRefresh.bindTo(context);
  }

  @override
  void dispose() {
    _rolloverTimer?.cancel();
    _rolloverTimer = null;
    _lifecycle.dispose();
    _rentRefresh.dispose();
    _mealRefresh.dispose();
    _rentLoad.dispose();
    _mealLoad.dispose();
    unawaited(
      (_adminSub?.cancel() ?? Future<void>.value()).catchError((Object error) {
        reportAppError(error, source: 'student.home.admin_bus_cancel');
      }),
    );
    _adminSub = null;
    _teardownRealtime();
    super.dispose();
  }

  void _teardownRealtime() {
    unawaited(
      (_adminSub?.cancel() ?? Future<void>.value()).catchError((Object error) {
        reportAppError(error, source: 'student.home.admin_bus_cancel');
      }),
    );
    _adminSub = null;
    final channel = _messChannel;
    _messChannel = null;
    if (channel != null) {
      try {
        unawaited(
          _supabase.removeChannel(channel).then<void>((_) {}).catchError((
            Object error,
          ) {
            reportAppError(error, source: 'student.home.realtime_cleanup');
          }),
        );
      } catch (error) {
        reportAppError(error, source: 'student.home.realtime_cleanup');
      }
    }
    _hasSubscribedOnce = false;
    _resyncOnJoin = false;
  }

  void _setupRealtime() {
    _teardownRealtime();
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    _adminSub = AdminActionsBus.instance
        .on('rent_updated')
        .where((action) => action.targets(user.id))
        .listen((_) {
          _payments.invalidate(user.id);
          _rentRefresh.schedule();
        });

    try {
      late final RealtimeChannel channel;
      channel = _supabase
          .channel('student_home:mess:${user.id}')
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
          );
      _messChannel = channel;
      channel.subscribe((status, error) {
        if (error != null) {
          reportAppError(error, source: 'student.home.realtime');
        }
        if (!mounted || !identical(_messChannel, channel)) return;
        switch (status) {
          case RealtimeSubscribeStatus.subscribed:
            if (_hasSubscribedOnce ||
                _resyncOnJoin ||
                _rentLoad.phase == LoadPhase.failed) {
              _payments.invalidate(user.id);
              _rentRefresh.schedule();
            }
            if (_hasSubscribedOnce ||
                _resyncOnJoin ||
                _mealLoad.phase == LoadPhase.failed) {
              _mealRefresh.schedule();
            }
            _hasSubscribedOnce = true;
            _resyncOnJoin = false;
          case RealtimeSubscribeStatus.channelError:
          case RealtimeSubscribeStatus.timedOut:
          case RealtimeSubscribeStatus.closed:
            _resyncOnJoin = true;
        }
      });
    } catch (error) {
      reportAppError(error, source: 'student.home.realtime_setup');
    }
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
      coordinator: _rentRefresh,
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

  Future<void> _loadMealData() {
    final date = _today;
    var didReset = false;
    if (_mealDate != date) {
      _mealDate = date;
      _activeDay = date;
      _attendingMeals = const {};
      _mealLoad.reset();
      didReset = true;
    }
    return _loadSection<Set<String>>(
      state: _mealLoad,
      coordinator: _mealRefresh,
      source: 'student.home.meals',
      alreadyBegan: didReset,
      matchesQuery: () => _mealDate == date && _activeDay == date,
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
            .eq('opt_in_date', date)
            .limit(10)
            .retry(enabled: false);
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
    required RefreshCoordinator coordinator,
    required String source,
    required Future<T?> Function(Session, String) restore,
    required Future<T> Function(Session) fetch,
    required void Function(T, bool cached) apply,
    bool alreadyBegan = false,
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

    if (!alreadyBegan) {
      state.begin();
    }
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

    void handleAbortedAttempt() {
      if (!mounted) return;
      if (!isCurrent()) {
        final current = _supabase.auth.currentSession;
        if (current == null) {
          state.fail(const AppSessionExpiredException());
        } else {
          state.reset();
          unawaited(coordinator.refresh());
        }
        return;
      }
      if (matchesQuery?.call() == false) {
        state.reset();
        unawaited(coordinator.refresh());
      }
    }

    try {
      final data = await fetch(session)
          .timeout(StudentReadCache.requestTimeout);
      canRestore = false;
      if (!isCurrent() || matchesQuery?.call() == false) {
        handleAbortedAttempt();
        return;
      }
      apply(data, false);
      state.succeed();
    } catch (error) {
      if (!isCurrent() || matchesQuery?.call() == false) {
        handleAbortedAttempt();
        return;
      }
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
    _lastSnapshot = snapshot;
    if (snapshot.invoices.isEmpty) {
      _amountDue = null;
      _rentBillingLabel = null;
      _dueDateStr = null;
      _rentStatus = 'paid';
      return;
    }

    final now = TimeService.now();
    final displayInv = snapshot.primaryInvoice!;
    _amountDue = snapshot.hasDues ? snapshot.totalDue : displayInv.amountDue;
    _rentBillingLabel = snapshot.hasDues
        ? snapshot.billingLabel(now)
        : displayInv.monthYear;
    _rentStatus = snapshot.hasDues ? 'pending' : 'paid';
    _dueDateStr = null;

    if (snapshot.hasDues && displayInv.dueDate != null) {
      final due = displayInv.dueDate!;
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _combinedLoads,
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

  Widget _buildContent(BuildContext context) {
    final palette = AppPalette.of(context);
    final now = TimeService.now();
    final hour = now.hour;
    final greeting = hour < 12
        ? 'Good morning'
        : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final curfewBadge = HomeCurfewBadgeData.forTime(now, palette);
    final currentMeal = hour < 10
        ? 'Breakfast'
        : hour < 15
        ? 'Lunch'
        : hour < 18
        ? 'Evening Snacks'
        : hour < 22
        ? 'Dinner'
        : "Tomorrow's Breakfast";

    return RefreshIndicator(
      color: palette.brand700,
      backgroundColor: palette.surface0,
      onRefresh: () async {
        await _fetchHomeData();
        widget.onProfileRefresh?.call();
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsetsDirectional.fromSTEB(20.0, 16.0, 20.0, 120.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MotionEntrance(
              index: 0,
              child: Text(
                '$greeting, $_firstName 🌿',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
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
            }, style: TextStyle(fontSize: 13, color: palette.ink500)),
            const SizedBox(height: 16),
            MotionEntrance(
              index: 1,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  HomeMicroBadge(
                    text: 'Resident Active',
                    backgroundColor: palette.mint100,
                    textColor: palette.brand700,
                    icon: Icons.check_circle_rounded,
                    iconColor: palette.brand700,
                  ),
                  HomeMicroBadge(
                    text: curfewBadge.label,
                    backgroundColor: curfewBadge.backgroundColor,
                    textColor: curfewBadge.foregroundColor,
                    icon: curfewBadge.icon,
                    iconColor: curfewBadge.foregroundColor,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            MotionEntrance(
              index: 2,
              child: HomeRentSummaryCard(
                rentLoad: _rentLoad,
                amountDue: _amountDue,
                billingLabel: _rentBillingLabel,
                dueDateStr: _dueDateStr,
                isPaid: _rentStatus == 'paid',
                onRetry: _refreshRentData,
                onOpenPayments: () => widget.onNavigateTab(2),
              ),
            ),
            const SizedBox(height: 20),
            MotionEntrance(
              index: 3,
              child: HomeMessMealCard(
                currentMeal: currentMeal,
                mealLoad: _mealLoad,
                attendingMeals: _attendingMeals,
                isTodayLoaded: _mealDate == _today && _mealLoad.hasLoaded,
                onOpenMessPlan: () {
                  Navigator.push(
                    context,
                    MotionPageRoute(
                      builder: (context) => const MessMealPlanScreen(),
                    ),
                  ).then((_) {
                    if (mounted) unawaited(_mealRefresh.refresh());
                  });
                },
                onRefreshMeals: _mealRefresh.refresh,
              ),
            ),
            const SizedBox(height: 24),
            MotionEntrance(
              index: 4,
              child: HomeSupportDeskCard(
                onTap: () => unawaited(showWardenEmergencySheet(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
