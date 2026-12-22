import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_connectivity.dart';
import '../../core/network/app_failure.dart';
import '../../core/services/hostel_outbox_processor.dart';
import '../../core/services/meal_cutoff.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/student_read_cache.dart';
import '../../core/services/time_service.dart';
import '../../core/state/load_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../shared/widgets/page_content.dart';

class MessMealPlanScreen extends StatefulWidget {
  const MessMealPlanScreen({
    super.key,
    @visibleForTesting this.client,
    @visibleForTesting this.offlineSyncService,
  });

  final SupabaseClient? client;
  final OfflineSyncService? offlineSyncService;

  @override
  State<MessMealPlanScreen> createState() => _MessMealPlanScreenState();
}

class _MessMealPlanScreenState extends State<MessMealPlanScreen>
    with WidgetsBindingObserver {
  static final _isoDateFormat = DateFormat('yyyy-MM-dd');
  static final _headerDateFormat = DateFormat('EEEE, MMM d');

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  final _loadState = LoadStateController();

  int _selectedTabIndex = 0; // 0 for Today, 1 for Tomorrow
  late DateTime _today;
  late DateTime _tomorrow;
  late DateTime _viewDate;
  bool _isUpdatingMeal = false;
  bool _pendingSyncAfterWrite = false;

  // By default false means "Not Attending" (Opted-out by default)
  bool _attendingBreakfast = false;
  bool _attendingLunch = false;
  bool _attendingDinner = false;

  Timer? _rolloverTimer;
  int _fetchToken = 0;

  static DateTime _calendarDate(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final now = TimeService.now();
    _today = _calendarDate(now);
    _tomorrow = _today.add(const Duration(days: 1));
    _viewDate = _today;
    _scheduleRolloverTimer(now);
    _fetchOptIns();
  }

  @override
  void didUpdateWidget(MessMealPlanScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client && !_isUpdatingMeal) {
      _fetchToken++;
      _loadState.reset();
      _fetchOptIns(alreadyBegan: true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (_isUpdatingMeal) {
      _pendingSyncAfterWrite = true;
      return;
    }
    _syncDatesAndSchedule(refresh: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rolloverTimer?.cancel();
    _rolloverTimer = null;
    _fetchToken++;
    _loadState.dispose();
    super.dispose();
  }

  void _scheduleRolloverTimer([DateTime? currentNow]) {
    _rolloverTimer?.cancel();
    final now = currentNow ?? TimeService.now();
    final today = _calendarDate(now);
    final dinnerCutoff = mealCutoffAt('dinner', today);
    final nextMidnight = today.add(const Duration(days: 1));
    final nextBoundary = !hasMealCutoffPassed('dinner', today, now)
        ? dinnerCutoff
        : nextMidnight;
    var delay = nextBoundary.difference(now);
    if (delay <= Duration.zero) {
      delay = const Duration(milliseconds: 50);
    }
    _rolloverTimer = Timer(delay, _onRolloverTimer);
  }

  void _onRolloverTimer() {
    if (!mounted) return;
    if (_isUpdatingMeal) {
      _pendingSyncAfterWrite = true;
      return;
    }
    _syncDatesAndSchedule(refresh: false);
  }

  void _syncDatesAndSchedule({required bool refresh}) {
    final now = TimeService.now();
    final nextToday = _calendarDate(now);
    _scheduleRolloverTimer(now);
    if (nextToday != _today) {
      _fetchToken++;
      _loadState.reset();
      setState(() {
        _today = nextToday;
        _tomorrow = nextToday.add(const Duration(days: 1));
        _viewDate = _selectedTabIndex == 0 ? _today : _tomorrow;
        _attendingBreakfast = false;
        _attendingLunch = false;
        _attendingDinner = false;
      });
      unawaited(_fetchOptIns(alreadyBegan: true));
      return;
    }
    setState(() {});
    if (refresh) {
      unawaited(_fetchOptIns());
    }
  }

  Future<void> _fetchOptIns({bool alreadyBegan = false}) async {
    if (!mounted || _isUpdatingMeal) return;
    final token = ++_fetchToken;
    final viewDate = _viewDate;
    if (!alreadyBegan) {
      _loadState.begin();
    }
    try {
      final dateStr = _isoDateFormat.format(viewDate);
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) throw const AppSessionExpiredException();

      final res = await _supabase
          .from('mess_opt_ins')
          .select('meal_type')
          .eq('opt_in_date', dateStr)
          .eq('resident_id', userId)
          .limit(10)
          .timeout(const Duration(seconds: 15));
      if (!mounted ||
          _isUpdatingMeal ||
          token != _fetchToken ||
          _viewDate != viewDate) {
        return;
      }
      if (_supabase.auth.currentUser?.id != userId) {
        throw const AppSessionExpiredException();
      }

      var bOpt = false;
      var lOpt = false;
      var dOpt = false;

      for (final row in res) {
        if (row['meal_type'] == 'breakfast') bOpt = true;
        if (row['meal_type'] == 'lunch') lOpt = true;
        if (row['meal_type'] == 'dinner') dOpt = true;
      }

      if (mounted) {
        setState(() {
          _attendingBreakfast = bOpt;
          _attendingLunch = lOpt;
          _attendingDinner = dOpt;
        });
        _loadState.succeed();
      }
    } catch (e) {
      if (mounted && token == _fetchToken && _viewDate == viewDate) {
        _loadState.fail(e);
      }
    }
  }

  void _onTabChanged(int index) {
    if (_selectedTabIndex == index || _isUpdatingMeal) return;
    final now = TimeService.now();
    _fetchToken++;
    _loadState.reset();
    setState(() {
      _today = _calendarDate(now);
      _tomorrow = _today.add(const Duration(days: 1));
      _selectedTabIndex = index;
      _viewDate = index == 0 ? _today : _tomorrow;
      _attendingBreakfast = false;
      _attendingLunch = false;
      _attendingDinner = false;
    });
    _scheduleRolloverTimer(now);
    _fetchOptIns(alreadyBegan: true);
  }

  bool _isLocked(String mealType) {
    return hasMealCutoffPassed(mealType, _viewDate, TimeService.now());
  }

  Future<void> _toggleMeal(String mealType, bool isAttending) async {
    if (!mounted ||
        _isUpdatingMeal ||
        !_loadState.hasLoaded ||
        _loadState.isLoading ||
        _loadState.isRefreshing ||
        _loadState.error != null) {
      return;
    }
    if (_isLocked(mealType)) {
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cutoff time has passed for this meal.'),
          ),
        );
      }
      return;
    }

    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to update your meal plan.',
      );
      return;
    }

    final viewDate = _viewDate;
    final dateStr = _isoDateFormat.format(viewDate);
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    final isKnownOffline =
        AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final previousValue = switch (mealType) {
      'breakfast' => _attendingBreakfast,
      'lunch' => _attendingLunch,
      _ => _attendingDinner,
    };

    // Optimistic update
    setState(() {
      _isUpdatingMeal = true;
      if (mealType == 'breakfast') _attendingBreakfast = isAttending;
      if (mealType == 'lunch') _attendingLunch = isAttending;
      if (mealType == 'dinner') _attendingDinner = isAttending;
    });

    var queuedOffline = false;
    var wroteOnline = false;

    try {
      if (isKnownOffline &&
          scope != null &&
          _offlineSync.isSupportedForScope(scope)) {
        queuedOffline = await _enqueueMealMutation(
          scope: scope,
          userId: userId,
          dateStr: dateStr,
          mealType: mealType,
          isAttending: isAttending,
        );
      }
      if (!queuedOffline) {
        if (!isAttending) {
          // Remove opt-in; select('id').single() ensures 0-row RLS misses throw.
          await _supabase
              .from('mess_opt_ins')
              .delete()
              .match({
                'resident_id': userId,
                'opt_in_date': dateStr,
                'meal_type': mealType,
              })
              .select('id')
              .single()
              .timeout(const Duration(seconds: 15));
        } else {
          // Add opt-in
          await _supabase
              .from('mess_opt_ins')
              .upsert(
                {
                  'resident_id': userId,
                  'opt_in_date': dateStr,
                  'meal_type': mealType,
                },
                onConflict: 'resident_id,opt_in_date,meal_type',
                ignoreDuplicates: true,
              )
              .timeout(const Duration(seconds: 15));
        }
        wroteOnline = true;
      }
      if (mounted && _supabase.auth.currentUser?.id == userId) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              queuedOffline
                  ? 'Saved offline — will sync when online'
                  : 'Meal plan updated.',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final offlineNow =
          AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
      final isConnectionError = AppFailure.from(
        e,
        offline: offlineNow,
      ).isConnectionFailure;
      final cutoffPassed = hasMealCutoffPassed(
        mealType,
        viewDate,
        TimeService.now(),
      );
      if (isConnectionError &&
          !cutoffPassed &&
          _supabase.auth.currentUser?.id == userId &&
          await _enqueueMealMutation(
            scope: scope,
            userId: userId,
            dateStr: dateStr,
            mealType: mealType,
            isAttending: isAttending,
          )) {
        queuedOffline = true;
        if (mounted && _supabase.auth.currentUser?.id == userId) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Saved offline — will sync when online'),
            ),
          );
        }
      } else {
        // Revert UI on failure
        if (_viewDate == viewDate) {
          setState(() {
            if (mealType == 'breakfast') _attendingBreakfast = previousValue;
            if (mealType == 'lunch') _attendingLunch = previousValue;
            if (mealType == 'dinner') _attendingDinner = previousValue;
          });
        }
        if (mounted) {
          if (isConnectionError && cutoffPassed) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Cutoff time has passed for this meal.'),
              ),
            );
          } else {
            showActionFailure(
              context,
              e,
              fallback: 'Could not update your meal plan.',
            );
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingMeal = false);
        final now = TimeService.now();
        final nextToday = _calendarDate(now);
        if (nextToday != _today) {
          _pendingSyncAfterWrite = false;
          _syncDatesAndSchedule(refresh: !queuedOffline);
        } else {
          _scheduleRolloverTimer(now);
          if (!queuedOffline &&
              (wroteOnline ||
                  _pendingSyncAfterWrite ||
                  _viewDate == viewDate)) {
            _pendingSyncAfterWrite = false;
            await _fetchOptIns();
          } else {
            _pendingSyncAfterWrite = false;
          }
        }
      }
    }
  }

  Future<bool> _enqueueMealMutation({
    required String? scope,
    required String userId,
    required String dateStr,
    required String mealType,
    required bool isAttending,
  }) async {
    if (scope == null) return false;
    return _offlineSync.enqueueMutation(
      scope: scope,
      opId: 'mess:$dateStr:$mealType',
      opType: HostelOutboxProcessor.opMessOptInSet,
      payload: {
        'resident_id': userId,
        'opt_in_date': dateStr,
        'meal_type': mealType,
        'attending': isAttending,
      },
      replace: true,
    );
  }

  Widget _buildSegmentTab({
    required BuildContext context,
    required AppPalette palette,
    required String label,
    required int index,
  }) {
    final selected = _selectedTabIndex == index;
    final baseStyle =
        Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: BouncingButton(
          minTapTargetSize: const Size(48, 48),
          focusBorderRadius: BorderRadius.circular(12),
          onTap: _isUpdatingMeal ? null : () => _onTabChanged(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: AppMotion.durationOf(context, AppMotion.standard),
                curve: AppMotion.enter,
                style: baseStyle.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: selected ? palette.brand700 : palette.ink700,
                ),
                child: Text(label, textAlign: TextAlign.center, maxLines: 2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToggleRow(
    AppPalette palette,
    String title,
    String subtitle,
    bool value,
    String mealType,
  ) {
    final locked = _isLocked(mealType);
    final secondaryColor = palette.ink700;

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      color: locked
          ? (palette.isDark
                ? Colors.black.withValues(alpha: 0.3)
                : Colors.white.withValues(alpha: 0.35))
          : null,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: locked ? secondaryColor : palette.ink900,
                        ),
                      ),
                    ),
                    if (locked) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.lock, size: 14, color: secondaryColor),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  locked ? 'Changes locked' : subtitle,
                  style: TextStyle(fontSize: 11, color: secondaryColor),
                ),
              ],
            ),
          ),
          Semantics(
            label: title,
            child: Switch(
              value: value,
              activeThumbColor: locked ? palette.ink500 : palette.brand700,
              activeTrackColor: locked
                  ? palette.surfaceContainer
                  : palette.brand700.withValues(alpha: 0.2),
              onChanged:
                  locked ||
                      _isUpdatingMeal ||
                      _loadState.isLoading ||
                      _loadState.isRefreshing ||
                      _loadState.error != null
                  ? null
                  : (val) => _toggleMeal(mealType, val),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        title: const Text(
          'Mess Meal Plan',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: palette.surface0,
        foregroundColor: palette.ink900,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        centerTitle: true,
      ),
      body: PageContent(
        maxWidth: 760,
        child: LoadStateView(
          state: _loadState,
          onRetry: _fetchOptIns,
          loadingLabel: 'Loading your meal plan',
          errorFallback: 'Could not load your meal plan.',
          child: RefreshIndicator(
            onRefresh: _fetchOptIns,
            color: palette.brand700,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              child: MotionEntrance(
                child: FrostedGlassCard(
                  useBlur: false,
                  padding: const EdgeInsets.all(20),
                  borderRadius: 20,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: palette.mint100,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.restaurant_menu,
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
                                  'Mess Meal Plan',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: palette.ink900,
                                  ),
                                ),
                                Text(
                                  _headerDateFormat.format(_viewDate),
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

                      // Custom TabBar
                      Container(
                        decoration: BoxDecoration(
                          color: palette.surface50,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Stack(
                          children: [
                            // Sliding indicator
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedAlign(
                                  duration: AppMotion.durationOf(
                                    context,
                                    AppMotion.standard,
                                  ),
                                  curve: AppMotion.enter,
                                  alignment: _selectedTabIndex == 0
                                      ? AlignmentDirectional.centerStart
                                      : AlignmentDirectional.centerEnd,
                                  child: FractionallySizedBox(
                                    widthFactor: 0.5,
                                    heightFactor: 1.0,
                                    child: Padding(
                                      padding: const EdgeInsets.all(4.0),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: palette.isDark
                                              ? palette.surface100
                                              : palette.surface0,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          boxShadow: palette.isDark
                                              ? const []
                                              : [
                                                  BoxShadow(
                                                    color: Colors.black
                                                        .withValues(
                                                          alpha: 0.05,
                                                        ),
                                                    blurRadius: 4,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Buttons
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _buildSegmentTab(
                                      context: context,
                                      palette: palette,
                                      label: 'Today',
                                      index: 0,
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildSegmentTab(
                                      context: context,
                                      palette: palette,
                                      label: 'Tomorrow',
                                      index: 1,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: palette.mint100,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: palette.brand700,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Breakfast & Lunch cutoff is end of the previous day. Dinner cutoff is 4 PM same day.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.brand700,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      if (_isUpdatingMeal)
                        const MotionProgress(child: LinearProgressIndicator()),
                      if (!_attendingBreakfast &&
                          !_attendingLunch &&
                          !_attendingDinner)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'No meals selected for this date.',
                            style: TextStyle(color: palette.ink700),
                          ),
                        ),
                      ListenableBuilder(
                        listenable: _loadState,
                        builder: (context, _) => Column(
                          children: [
                            MotionEntrance(
                              index: 1,
                              child: _buildToggleRow(
                                palette,
                                'Attending Breakfast?',
                                'Idli, Sambar, Chutney',
                                _attendingBreakfast,
                                'breakfast',
                              ),
                            ),
                            MotionEntrance(
                              index: 2,
                              child: _buildToggleRow(
                                palette,
                                'Attending Lunch?',
                                'Rice, Dal, Veg Curry',
                                _attendingLunch,
                                'lunch',
                              ),
                            ),
                            MotionEntrance(
                              index: 3,
                              child: _buildToggleRow(
                                palette,
                                'Attending Dinner?',
                                'Chapati, Paneer Curry',
                                _attendingDinner,
                                'dinner',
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
      ),
    );
  }
}
