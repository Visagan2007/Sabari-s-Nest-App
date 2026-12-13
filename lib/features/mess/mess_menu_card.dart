import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../core/services/time_service.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../core/network/app_failure.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../core/state/load_state.dart';
import '../../shared/widgets/page_content.dart';
import 'meal_cutoff.dart';

class MessMealPlanScreen extends StatefulWidget {
  const MessMealPlanScreen({super.key});

  @override
  State<MessMealPlanScreen> createState() => _MessMealPlanScreenState();
}

class _MessMealPlanScreenState extends State<MessMealPlanScreen> {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();

  int _selectedTabIndex = 0; // 0 for Today, 1 for Tomorrow
  late DateTime _today;
  late DateTime _tomorrow;
  late DateTime _viewDate;
  bool _isUpdatingMeal = false;

  // By default false means "Not Attending" (Opted-out by default)
  bool _attendingBreakfast = false;
  bool _attendingLunch = false;
  bool _attendingDinner = false;

  @override
  void initState() {
    super.initState();
    _loadState.addListener(_onLoadChanged);
    final now = TimeService.now();
    _today = DateTime.utc(now.year, now.month, now.day);
    _tomorrow = _today.add(const Duration(days: 1));
    _viewDate = _today;
    _fetchOptIns();
  }

  int _fetchToken = 0;

  @override
  void dispose() {
    _loadState.dispose();
    super.dispose();
  }

  void _onLoadChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _fetchOptIns() async {
    if (!mounted) return;
    final token = ++_fetchToken;
    _loadState.begin();
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) throw const AppSessionExpiredException();

      final res = await _supabase
          .from('mess_opt_ins')
          .select('meal_type')
          .eq('opt_in_date', dateStr)
          .eq('resident_id', userId)
          .timeout(const Duration(seconds: 15));
      if (!mounted ||
          token != _fetchToken ||
          _supabase.auth.currentUser?.id != userId) {
        return;
      }

      bool bOpt = false;
      bool lOpt = false;
      bool dOpt = false;

      for (var row in res) {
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
      if (mounted && token == _fetchToken) {
        _loadState.fail(e);
      }
    }
  }

  void _onTabChanged(int index) {
    if (_selectedTabIndex == index || _isUpdatingMeal) return;
    final now = TimeService.now();
    _loadState.reset();
    setState(() {
      _today = DateTime.utc(now.year, now.month, now.day);
      _tomorrow = _today.add(const Duration(days: 1));
      _selectedTabIndex = index;
      _viewDate = index == 0 ? _today : _tomorrow;
      _attendingBreakfast = false;
      _attendingLunch = false;
      _attendingDinner = false;
    });
    _fetchOptIns();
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
    final dateStr = DateFormat('yyyy-MM-dd').format(_viewDate);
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

    try {
      if (!isAttending) {
        // Remove opt-in
        await _supabase
            .from('mess_opt_ins')
            .delete()
            .match({
              'resident_id': userId,
              'opt_in_date': dateStr,
              'meal_type': mealType,
            })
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
      if (mounted && _supabase.auth.currentUser?.id == userId) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Meal plan updated.')));
      }
    } catch (e) {
      // Revert UI on failure
      if (!mounted) return;
      if (_viewDate == viewDate) {
        setState(() {
          if (mealType == 'breakfast') _attendingBreakfast = previousValue;
          if (mealType == 'lunch') _attendingLunch = previousValue;
          if (mealType == 'dinner') _attendingDinner = previousValue;
        });
      }
      if (mounted) {
        showActionFailure(
          context,
          e,
          fallback: 'Could not update your meal plan.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingMeal = false);
        // A tab fetch may have completed while this write was in flight.
        if (_viewDate == viewDate) await _fetchOptIns();
      }
    }
  }

  Widget _buildToggleRow(
    String title,
    String subtitle,
    bool value,
    String mealType,
  ) {
    final locked = _isLocked(mealType);

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      color: locked
          ? (ThemeColors.isDark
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
                          color: locked
                              ? ThemeColors.ink500
                              : ThemeColors.ink900,
                        ),
                      ),
                    ),
                    if (locked) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.lock, size: 14, color: ThemeColors.ink500),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  locked ? 'Changes locked' : subtitle,
                  style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
          Semantics(
            label: title,
            child: Switch(
              value: value,
              activeThumbColor: locked
                  ? ThemeColors.ink500
                  : ThemeColors.brand700,
              activeTrackColor: locked
                  ? ThemeColors.surfaceContainer
                  : ThemeColors.brand700.withValues(alpha: 0.2),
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
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        title: const Text(
          'Mess Meal Plan',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: ThemeColors.surface0,
        foregroundColor: ThemeColors.ink900,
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
            color: ThemeColors.brand700,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              child: MotionEntrance(
                child: FrostedGlassCard(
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
                              color: ThemeColors.mint100,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.restaurant_menu,
                              color: ThemeColors.brand700,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "Mess Meal Plan",
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.ink900,
                                  ),
                                ),
                                Text(
                                  DateFormat('EEEE, MMM d').format(_viewDate),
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

                      // Custom TabBar
                      Container(
                        height: 48,
                        decoration: BoxDecoration(
                          color: ThemeColors.surface50,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Stack(
                          children: [
                            // Sliding indicator
                            AnimatedAlign(
                              duration: AppMotion.durationOf(
                                context,
                                AppMotion.standard,
                              ),
                              curve: AppMotion.enter,
                              alignment: _selectedTabIndex == 0
                                  ? Alignment.centerLeft
                                  : Alignment.centerRight,
                              child: FractionallySizedBox(
                                widthFactor: 0.5,
                                heightFactor: 1.0,
                                child: Padding(
                                  padding: const EdgeInsets.all(4.0),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: ThemeColors.isDark
                                          ? Colors.white.withValues(alpha: 0.1)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: ThemeColors.isDark
                                          ? []
                                          : [
                                              BoxShadow(
                                                color: Colors.black.withValues(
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
                            // Buttons
                            Positioned.fill(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: BouncingButton(
                                      onTap: _isUpdatingMeal
                                          ? null
                                          : () => _onTabChanged(0),
                                      child: Center(
                                        child: AnimatedDefaultTextStyle(
                                          duration: AppMotion.durationOf(
                                            context,
                                            AppMotion.standard,
                                          ),
                                          curve: AppMotion.enter,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge!
                                              .copyWith(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                                color: _selectedTabIndex == 0
                                                    ? ThemeColors.brand700
                                                    : ThemeColors.ink500,
                                              ),
                                          child: const Text('Today'),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: BouncingButton(
                                      onTap: _isUpdatingMeal
                                          ? null
                                          : () => _onTabChanged(1),
                                      child: Center(
                                        child: AnimatedDefaultTextStyle(
                                          duration: AppMotion.durationOf(
                                            context,
                                            AppMotion.standard,
                                          ),
                                          curve: AppMotion.enter,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge!
                                              .copyWith(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                                color: _selectedTabIndex == 1
                                                    ? ThemeColors.brand700
                                                    : ThemeColors.ink500,
                                              ),
                                          child: const Text('Tomorrow'),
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
                      const SizedBox(height: 20),

                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: ThemeColors.mint100,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: ThemeColors.brand700,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Breakfast & Lunch cutoff is end of the previous day. Dinner cutoff is 4 PM same day.',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: ThemeColors.brand700,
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
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('No meals selected for this date.'),
                        ),
                      Column(
                        children: [
                          MotionEntrance(
                            index: 1,
                            child: _buildToggleRow(
                              'Attending Breakfast?',
                              'Idli, Sambar, Chutney',
                              _attendingBreakfast,
                              'breakfast',
                            ),
                          ),
                          MotionEntrance(
                            index: 2,
                            child: _buildToggleRow(
                              'Attending Lunch?',
                              'Rice, Dal, Veg Curry',
                              _attendingLunch,
                              'lunch',
                            ),
                          ),
                          MotionEntrance(
                            index: 3,
                            child: _buildToggleRow(
                              'Attending Dinner?',
                              'Chapati, Paneer Curry',
                              _attendingDinner,
                              'dinner',
                            ),
                          ),
                        ],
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
