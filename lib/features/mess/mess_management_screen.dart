import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/motion.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../core/services/time_service.dart';
import '../../core/network/app_failure.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../core/state/load_state.dart';
import '../../shared/widgets/page_content.dart';
import '../../core/network/external_uri.dart';

class MessManagementScreen extends StatefulWidget {
  const MessManagementScreen({super.key});

  @override
  State<MessManagementScreen> createState() => _MessManagementScreenState();
}

class _MessManagementScreenState extends State<MessManagementScreen>
    with WidgetsBindingObserver {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();
  DateTime _selectedDate = TimeService.now();
  int _totalResidents = 0;

  int _breakfastOptIns = 0;
  int _lunchOptIns = 0;
  int _dinnerOptIns = 0;

  List<Map<String, dynamic>> _optInUsers = [];
  RealtimeChannel? _realtimeChannel;
  Timer? _refreshDebounce;
  Timer? _autoRefreshTimer;
  int _fetchVersion = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState.addListener(_onLoadChanged);
    _fetchData();

    // Auto-reload periodically so data is continuously up-to-date without manual interaction
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_loadState.isLoading) {
        _fetchData();
      }
    });

    // Listen to real-time changes instead of polling
    _realtimeChannel = _supabase
        .channel('public:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (payload) {
            // Coalesce bursts of opt-in changes into a single silent refresh.
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
              if (mounted) _fetchData();
            });
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(const Duration(milliseconds: 500), () {
              if (mounted) _fetchData();
            });
          },
        )
        .subscribe();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _fetchData();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoRefreshTimer?.cancel();
    _refreshDebounce?.cancel();
    _loadState.dispose();
    // Bug 2 Fix: Use removeChannel instead of unsubscribe to fully
    // deregister from the Supabase client's channel registry
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchData() async {
    if (!mounted) return;
    final version = ++_fetchVersion;
    _loadState.begin();
    final userId = _supabase.auth.currentUser?.id;
    try {
      if (userId == null) throw const AppSessionExpiredException();
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);

      // M3 Fix: Run independent queries concurrently
      final results = await Future.wait([
        _supabase
            .from('profiles')
            .select('id, name, role, avatar_url')
            .inFilter('role', ['student', 'professional']),
        _supabase
            .from('mess_opt_ins')
            .select('meal_type, resident_id')
            .eq('opt_in_date', dateStr),
      ]).timeout(const Duration(seconds: 15));

      final residents = results[0] as List;
      final optInsRes = results[1] as List;

      if (!mounted ||
          version != _fetchVersion ||
          _supabase.auth.currentUser?.id != userId) {
        return;
      }
      final totalResidents = residents.length;

      final Map<String, dynamic> residentsById = {
        for (var p in residents) p['id'].toString(): p,
      };

      int bf = 0;
      int ln = 0;
      int dn = 0;

      final userMeals = <String, List<String>>{};

      for (var opt in optInsRes) {
        if (opt['meal_type'] == 'breakfast') bf++;
        if (opt['meal_type'] == 'lunch') ln++;
        if (opt['meal_type'] == 'dinner') dn++;

        final rId = opt['resident_id']?.toString() ?? '';
        final meal = opt['meal_type']?.toString() ?? '';

        userMeals.putIfAbsent(rId, () => []).add(meal.toUpperCase());
      }

      final optInList = <Map<String, dynamic>>[];
      const mealOrder = {'BREAKFAST': 1, 'LUNCH': 2, 'DINNER': 3};
      for (final entry in userMeals.entries) {
        // Sort meals: Breakfast, Lunch, Dinner
        final meals = entry.value;
        meals.sort((a, b) => (mealOrder[a] ?? 4).compareTo(mealOrder[b] ?? 4));
        final profile = residentsById[entry.key];
        final name = profile?['name']?.toString().trim() ?? '';

        optInList.add({
          'id': entry.key,
          'name': name.isEmpty ? 'Unknown Resident' : name,
          'avatar_url': parseHttpsUri(profile?['avatar_url'])?.toString(),
          'meals': meals,
        });
      }

      if (!mounted) return;
      setState(() {
        _totalResidents = totalResidents;
        _breakfastOptIns = bf;
        _lunchOptIns = ln;
        _dinnerOptIns = dn;
        _optInUsers = optInList;
      });
      // The summary remains meaningful when there are no opted-in residents.
      _loadState.succeed();
    } catch (e) {
      if (mounted && version == _fetchVersion) {
        _loadState.fail(e);
      }
    }
  }

  void _onLoadChanged() {
    if (!mounted) return;
    if (_loadState.isStale &&
        !_loadState.isLoading &&
        _loadState.error == null) {
      _fetchData();
      return;
    }
    setState(() {});
  }

  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: TimeService.now().subtract(const Duration(days: 30)),
      lastDate: TimeService.now().add(const Duration(days: 30)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ThemeColors.isDark
                ? ColorScheme.dark(
                    primary: ThemeColors.brand700,
                    onPrimary: ThemeColors.onBrand,
                    onSurface: Colors.white,
                    surface: ThemeColors.surface0,
                  )
                : ColorScheme.light(
                    primary: ThemeColors.brand700,
                    onPrimary: Colors.white,
                    onSurface: ThemeColors.ink900,
                  ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _selectedDate) {
      if (!mounted) return;
      _loadState.reset();
      setState(() {
        _selectedDate = picked;
        _totalResidents = 0;
        _breakfastOptIns = 0;
        _lunchOptIns = 0;
        _dinnerOptIns = 0;
        _optInUsers = [];
      });
      await _fetchData();
    }
  }

  Widget _buildCountCard(String meal, int optIns, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: ThemeColors.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ThemeColors.mint100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: ThemeColors.brand700, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  meal,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.ink900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$optIns Opt-ins',
                  style: TextStyle(
                    fontSize: 13,
                    color: ThemeColors.brand700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '$optIns',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.brand700,
                  ),
                ),
                Text(
                  'to prepare',
                  style: TextStyle(
                    fontSize: 11,
                    color: ThemeColors.ink500,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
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
          'Mess Management',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: ThemeColors.surface0,
        foregroundColor: ThemeColors.ink900,
        elevation: 0,
        centerTitle: true,
      ),
      body: PageContent(
        child: LoadStateView(
          state: _loadState,
          showCachedBanner: false,
          onRetry: _fetchData,
          loadingLabel: 'Loading meal attendance',
          errorFallback: 'Could not load meal attendance.',
          child: RefreshIndicator(
            onRefresh: _fetchData,
            color: ThemeColors.brand700,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Date Selector
                  MotionEntrance(
                    child: BouncingButton(
                      onTap: () => _selectDate(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: ThemeColors.surface0,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ThemeColors.brand700.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.calendar_month,
                                    color: ThemeColors.brand700,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      DateFormat('EEEE, MMM d, yyyy')
                                          .format(_selectedDate),
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: ThemeColors.ink900,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              color: ThemeColors.ink500,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Stats Summary
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Meal Preparation Count',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ThemeColors.brand700.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Text(
                          '$_totalResidents ${_totalResidents == 1 ? 'Resident' : 'Residents'}',
                          style: TextStyle(
                            color: ThemeColors.brand700,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  MotionEntrance(
                    index: 1,
                    child: _buildCountCard(
                      'Breakfast',
                      _breakfastOptIns,
                      Icons.free_breakfast,
                    ),
                  ),
                  MotionEntrance(
                    index: 2,
                    child: _buildCountCard(
                      'Lunch',
                      _lunchOptIns,
                      Icons.lunch_dining,
                    ),
                  ),
                  MotionEntrance(
                    index: 3,
                    child: _buildCountCard(
                      'Dinner',
                      _dinnerOptIns,
                      Icons.dinner_dining,
                    ),
                  ),

                  const SizedBox(height: 32),
                  Text(
                    'Opt-in List',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: ThemeColors.ink900,
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (_optInUsers.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: ThemeColors.surface0,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: ThemeColors.surfaceContainer),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: ThemeColors.brand700,
                            size: 48,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No opt-ins for this date',
                            style: TextStyle(
                              color: ThemeColors.ink900,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'No one has opted in to eat.',
                            style: TextStyle(
                              color: ThemeColors.ink500,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _optInUsers.length,
                      itemBuilder: (context, index) {
                        final user = _optInUsers[index];
                        return MotionEntrance(
                          key: ValueKey(user['id'] ?? user['name']),
                          index: index,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: ThemeColors.cardColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: ThemeColors.isDark
                                    ? const Color(0xFF26322D)
                                    : ThemeColors.surfaceContainer,
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: ThemeColors.surface50,
                                  backgroundImage: user['avatar_url'] != null
                                      ? ResizeImage(
                                          NetworkImage(user['avatar_url']),
                                          width: 128,
                                        )
                                      : null,
                                  onBackgroundImageError:
                                      user['avatar_url'] == null
                                      ? null
                                      : (_, _) {},
                                  child: user['avatar_url'] == null
                                      ? Text(
                                          user['name']
                                              .toString()
                                              .substring(0, 1)
                                              .toUpperCase(),
                                          style: TextStyle(
                                            color: ThemeColors.ink900,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Text(
                                    user['name'],
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: ThemeColors.ink900,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ),
                                Flexible(
                                  child: Wrap(
                                    spacing: 8,
                                    children: (user['meals'] as List<String>)
                                        .map((meal) {
                                          return Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: ThemeColors.brand700
                                                  .withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              meal,
                                              style: TextStyle(
                                                color: ThemeColors.brand700,
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          );
                                        })
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
