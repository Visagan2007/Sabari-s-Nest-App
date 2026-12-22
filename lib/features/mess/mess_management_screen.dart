import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_error_handler.dart';
import '../../core/network/app_failure.dart';
import '../../core/network/external_uri.dart';
import '../../core/services/offline_sync_service.dart';
import '../../core/services/student_read_cache.dart';
import '../../core/services/time_service.dart';
import '../../core/state/load_state.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_avatar.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../shared/widgets/page_content.dart';

class MessManagementScreen extends StatefulWidget {
  const MessManagementScreen({
    super.key,
    @visibleForTesting this.client,
    @visibleForTesting this.offlineSyncService,
  });

  final SupabaseClient? client;
  final OfflineSyncService? offlineSyncService;

  @override
  State<MessManagementScreen> createState() => _MessManagementScreenState();
}

class _MessManagementScreenState extends State<MessManagementScreen> {
  static final _isoDateFormat = DateFormat('yyyy-MM-dd');
  static final _displayDateFormat = DateFormat('EEEE, MMM d, yyyy');
  static const _snapshotCollection = 'mess_opt_ins_snapshot';
  static const _searchCollection = 'mess_opt_ins_residents';

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  final _loadState = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadData);

  DateTime _selectedDate = _calendarDate(TimeService.now());
  int _totalResidents = 0;
  int _breakfastOptIns = 0;
  int _lunchOptIns = 0;
  int _dinnerOptIns = 0;
  bool _isShowingOfflineSnapshot = false;

  List<Map<String, dynamic>> _optInUsers = [];
  RealtimeChannel? _realtimeChannel;
  bool _hasSubscribedOnce = false;
  bool _resyncOnSubscribe = false;
  bool _skipNextBegin = false;
  int _fetchVersion = 0;

  static DateTime _calendarDate(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  @override
  void initState() {
    super.initState();
    _fetchData();
    _setupRealtime();
  }

  void _setupRealtime() {
    _hasSubscribedOnce = false;
    _resyncOnSubscribe = false;
    _realtimeChannel = _supabase
        .channel('public:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .subscribe((status, error) {
          if (error != null) {
            reportAppError(error, source: 'Mess management subscription');
          }
          if (!mounted) return;
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              if (_hasSubscribedOnce ||
                  _resyncOnSubscribe ||
                  _loadState.phase == LoadPhase.failed) {
                _refresh.schedule();
              }
              _hasSubscribedOnce = true;
              _resyncOnSubscribe = false;
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              _resyncOnSubscribe = true;
          }
        });
  }

  void _removeRealtimeChannel([SupabaseClient? client]) {
    final channel = _realtimeChannel;
    _realtimeChannel = null;
    if (channel != null) {
      unawaited(
        (client ?? _supabase)
            .removeChannel(channel)
            .then<void>((_) {})
            .catchError((Object error) {
              reportAppError(
                error,
                source: 'Mess management subscription cleanup',
              );
            }),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(MessManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _removeRealtimeChannel(oldWidget.client ?? Supabase.instance.client);
      _setupRealtime();
      _fetchData();
    }
  }

  @override
  void dispose() {
    _fetchVersion++;
    _refresh.dispose();
    _loadState.dispose();
    _removeRealtimeChannel();
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  Future<void> _loadData() async {
    if (!mounted) return;
    final version = ++_fetchVersion;
    final selectedDate = _selectedDate;
    if (_skipNextBegin) {
      _skipNextBegin = false;
    } else {
      _loadState.begin();
    }
    final userId = _supabase.auth.currentUser?.id;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    final dateStr = _isoDateFormat.format(selectedDate);
    try {
      if (userId == null) throw const AppSessionExpiredException();

      final results = await Future.wait([
        _supabase
            .from('profiles')
            .select('id, name, avatar_url')
            .inFilter('role', ['student', 'professional'])
            .limit(1000),
        _supabase
            .from('mess_opt_ins')
            .select('meal_type, resident_id')
            .eq('opt_in_date', dateStr)
            .limit(1000),
      ]).timeout(const Duration(seconds: 15));

      if (!mounted ||
          version != _fetchVersion ||
          _selectedDate != selectedDate) {
        return;
      }
      if (_supabase.auth.currentUser?.id != userId) {
        throw const AppSessionExpiredException();
      }

      final residents = results[0] as List;
      final optInsRes = results[1] as List;
      final totalResidents = residents.length;

      final Map<String, dynamic> residentsById = {
        for (final p in residents) p['id'].toString(): p,
      };

      var bf = 0;
      var ln = 0;
      var dn = 0;
      final userMeals = <String, List<String>>{};

      for (final opt in optInsRes) {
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

      optInList.sort((a, b) {
        final aName = a['name'] as String;
        final bName = b['name'] as String;
        final byLower = aName.toLowerCase().compareTo(bName.toLowerCase());
        if (byLower != 0) return byLower;
        final byName = aName.compareTo(bName);
        if (byName != 0) return byName;
        return (a['id'] as String).compareTo(b['id'] as String);
      });

      if (!mounted ||
          version != _fetchVersion ||
          _selectedDate != selectedDate) {
        return;
      }
      setState(() {
        _totalResidents = totalResidents;
        _breakfastOptIns = bf;
        _lunchOptIns = ln;
        _dinnerOptIns = dn;
        _optInUsers = optInList;
        _isShowingOfflineSnapshot = false;
      });
      // The summary remains meaningful when there are no opted-in residents.
      _loadState.succeed();
      if (scope != null) {
        unawaited(
          _persistOfflineSnapshot(
            scope: scope,
            dateStr: dateStr,
            totalResidents: totalResidents,
            breakfast: bf,
            lunch: ln,
            dinner: dn,
            optInList: optInList,
          ),
        );
      }
    } catch (e) {
      if (scope != null &&
          AppFailure.from(e).isConnectionFailure &&
          await _restoreOfflineSnapshot(
            scope: scope,
            dateStr: dateStr,
            version: version,
            selectedDate: selectedDate,
          )) {
        return;
      }
      if (mounted &&
          version == _fetchVersion &&
          _selectedDate == selectedDate) {
        if (_isShowingOfflineSnapshot) {
          setState(() => _isShowingOfflineSnapshot = false);
        }
        _loadState.fail(e);
      }
    }
  }

  Future<void> _persistOfflineSnapshot({
    required String scope,
    required String dateStr,
    required int totalResidents,
    required int breakfast,
    required int lunch,
    required int dinner,
    required List<Map<String, dynamic>> optInList,
  }) async {
    await _offlineSync.upsertSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      rows: [
        (
          id: dateStr,
          searchText: dateStr,
          payload: {
            'date': dateStr,
            'total_residents': totalResidents,
            'breakfast': breakfast,
            'lunch': lunch,
            'dinner': dinner,
            'opt_ins': optInList,
          },
        ),
      ],
    );
    if (optInList.isNotEmpty) {
      await _offlineSync.upsertSnapshot(
        scope: scope,
        collection: _searchCollection,
        rows: [
          for (final entry in optInList)
            (
              id: '$dateStr:${entry['id']}',
              searchText:
                  '$dateStr ${entry['name']} ${(entry['meals'] as List<String>).join(' ')}',
              payload: entry,
            ),
        ],
      );
    }
  }

  Future<bool> _restoreOfflineSnapshot({
    required String scope,
    required String dateStr,
    required int version,
    required DateTime selectedDate,
  }) async {
    final hits = await _offlineSync.searchSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      query: dateStr,
      limit: 5,
    );
    if (!mounted ||
        version != _fetchVersion ||
        _selectedDate != selectedDate ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return false;
    }
    for (final hit in hits) {
      if (hit.id != dateStr) continue;
      final data = hit.tryDecodePayload();
      if (data == null) continue;
      final total = data['total_residents'];
      final bf = data['breakfast'];
      final ln = data['lunch'];
      final dn = data['dinner'];
      final rawOptIns = data['opt_ins'];
      if (total is! int ||
          bf is! int ||
          ln is! int ||
          dn is! int ||
          rawOptIns is! List) {
        continue;
      }
      final optIns = <Map<String, dynamic>>[];
      for (final item in rawOptIns) {
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '';
        final name = item['name']?.toString() ?? 'Unknown Resident';
        final rawMeals = item['meals'];
        final meals = rawMeals is List
            ? rawMeals.map((m) => m.toString()).toList(growable: false)
            : const <String>[];
        optIns.add({
          'id': id,
          'name': name,
          'avatar_url': parseHttpsUri(item['avatar_url'])?.toString(),
          'meals': meals,
        });
      }
      setState(() {
        _totalResidents = total;
        _breakfastOptIns = bf;
        _lunchOptIns = ln;
        _dinnerOptIns = dn;
        _optInUsers = optIns;
        _isShowingOfflineSnapshot = true;
      });
      _loadState.succeed();
      return true;
    }
    return false;
  }

  Future<void> _selectDate(BuildContext context) async {
    final today = _calendarDate(TimeService.now());
    final firstDate = today.subtract(const Duration(days: 30));
    final lastDate = today.add(const Duration(days: 30));
    final current = _calendarDate(_selectedDate);
    final initialDate = current.isBefore(firstDate)
        ? firstDate
        : current.isAfter(lastDate)
        ? lastDate
        : current;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (dialogContext, child) {
        final palette = AppPalette.of(dialogContext);
        final theme = Theme.of(dialogContext);
        return Theme(
          data: theme.copyWith(
            colorScheme: palette.isDark
                ? ColorScheme.dark(
                    primary: palette.brand700,
                    onPrimary: palette.onBrand,
                    onSurface: palette.ink900,
                    surface: palette.surface0,
                  )
                : ColorScheme.light(
                    primary: palette.brand700,
                    onPrimary: palette.onBrand,
                    onSurface: palette.ink900,
                    surface: palette.surface0,
                  ),
          ),
          child: child!,
        );
      },
    );
    if (picked == null || !mounted) return;
    final normalized = _calendarDate(picked);
    if (normalized.year == _selectedDate.year &&
        normalized.month == _selectedDate.month &&
        normalized.day == _selectedDate.day) {
      return;
    }
    _fetchVersion++;
    _skipNextBegin = true;
    _loadState.reset();
    setState(() {
      _selectedDate = normalized;
      _totalResidents = 0;
      _breakfastOptIns = 0;
      _lunchOptIns = 0;
      _dinnerOptIns = 0;
      _optInUsers = [];
      _isShowingOfflineSnapshot = false;
    });
    await _fetchData();
  }

  Widget _buildCountCard(
    BuildContext context,
    AppPalette palette,
    String meal,
    int optIns,
    IconData icon,
  ) {
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    final iconBadge = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.mint100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: palette.brand700, size: 28),
    );
    final mealSummary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          meal,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: palette.ink900,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$optIns Opt-ins',
          style: TextStyle(
            fontSize: 13,
            color: palette.brand700,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
    final countText = Text(
      '$optIns',
      style: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.bold,
        color: palette.brand700,
      ),
    );
    final prepareLabel = Text(
      'to prepare',
      style: TextStyle(
        fontSize: 11,
        color: palette.ink700,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = largeText || constraints.maxWidth < 260;
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    iconBadge,
                    const SizedBox(width: 16),
                    Expanded(child: mealSummary),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [countText, prepareLabel],
                ),
              ],
            );
          }
          return Row(
            children: [
              iconBadge,
              const SizedBox(width: 16),
              Expanded(child: mealSummary),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [countText, prepareLabel],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildOptInRow(
    BuildContext context,
    AppPalette palette,
    Map<String, dynamic> user,
  ) {
    final name = user['name']?.toString() ?? 'Unknown Resident';
    final avatarUrl = user['avatar_url'] as String?;
    final meals = (user['meals'] as List<String>);
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    final mealWrap = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: meals.map((meal) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: palette.brand700.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            meal,
            style: TextStyle(
              color: palette.brand700,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      }).toList(),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.surfaceContainer),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackMeals = largeText || constraints.maxWidth < 340;
          final avatar = AppAvatar(
            imageUrl: avatarUrl,
            name: name,
            backgroundColor: palette.surface50,
            foregroundColor: palette.ink900,
          );
          final nameWidget = Text(
            name,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: palette.ink900,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: stackMeals ? 2 : 1,
          );

          if (stackMeals) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    avatar,
                    const SizedBox(width: 16),
                    Expanded(child: nameWidget),
                  ],
                ),
                if (meals.isNotEmpty) ...[const SizedBox(height: 10), mealWrap],
              ],
            );
          }

          return Row(
            children: [
              avatar,
              const SizedBox(width: 16),
              Expanded(child: nameWidget),
              const SizedBox(width: 12),
              Flexible(child: mealWrap),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dateText = _displayDateFormat.format(_selectedDate);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        title: const Text(
          'Mess Management',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: palette.surface0,
        foregroundColor: palette.ink900,
        elevation: 0,
        centerTitle: true,
      ),
      body: PageContent(
        child: LoadStateView(
          state: _loadState,
          onRetry: _fetchData,
          loadingLabel: 'Loading meal attendance',
          errorFallback: 'Could not load meal attendance.',
          child: RefreshIndicator(
            onRefresh: _fetchData,
            color: palette.brand700,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(20),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_isShowingOfflineSnapshot) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                margin: const EdgeInsets.only(bottom: 16),
                                decoration: BoxDecoration(
                                  color: palette.surface50,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: palette.borderCard),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.cloud_off_rounded,
                                      size: 18,
                                      color: palette.ink700,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Showing saved offline snapshot. Refresh when online for latest counts.',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.ink700,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _fetchData,
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            // Date Selector
                            MotionEntrance(
                              child: BouncingButton(
                                semanticLabel: 'Select date, $dateText',
                                excludeChildSemantics: true,
                                onTap: () => _selectDate(context),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: palette.surface0,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: palette.brand700.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.calendar_month,
                                              color: palette.brand700,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                dateText,
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                  color: palette.ink900,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.arrow_drop_down,
                                        color: palette.ink700,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),

                            // Stats Summary
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  Text(
                                    'Meal Preparation Count',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: palette.ink900,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.brand700.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: palette.brand700.withValues(
                                          alpha: 0.25,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      '$_totalResidents ${_totalResidents == 1 ? 'Resident' : 'Residents'}',
                                      style: TextStyle(
                                        color: palette.brand700,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            MotionEntrance(
                              index: 1,
                              child: _buildCountCard(
                                context,
                                palette,
                                'Breakfast',
                                _breakfastOptIns,
                                Icons.free_breakfast,
                              ),
                            ),
                            MotionEntrance(
                              index: 2,
                              child: _buildCountCard(
                                context,
                                palette,
                                'Lunch',
                                _lunchOptIns,
                                Icons.lunch_dining,
                              ),
                            ),
                            MotionEntrance(
                              index: 3,
                              child: _buildCountCard(
                                context,
                                palette,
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
                                color: palette.ink900,
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                      if (_optInUsers.isEmpty)
                        SliverToBoxAdapter(
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: palette.surface0,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: palette.surfaceContainer,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  color: palette.brand700,
                                  size: 48,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No opt-ins for this date',
                                  style: TextStyle(
                                    color: palette.ink900,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'No one has opted in to eat.',
                                  style: TextStyle(
                                    color: palette.ink700,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        MotionSliverList<Map<String, dynamic>>(
                          items: _optInUsers,
                          itemKey: (user) => user['id'] as String,
                          itemBuilder: (context, user, index) =>
                              _buildOptInRow(context, palette, user),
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
