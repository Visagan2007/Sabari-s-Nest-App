import 'dart:async';

import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/motion.dart';

import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import '../main.dart'; // AppColors
import '../shared/frosted_glass_card.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/app_failure.dart';
import '../shared/app_state_widgets.dart';
import '../shared/load_state.dart';
import '../shared/external_uri.dart';
import 'outpass_format.dart';
import 'outpass_actions.dart';

class StudentOutpassScreen extends StatefulWidget {
  const StudentOutpassScreen({super.key});

  @override
  State<StudentOutpassScreen> createState() => _StudentOutpassScreenState();
}

class _StudentOutpassScreenState extends State<StudentOutpassScreen> {
  final _supabase = Supabase.instance.client;
  int _selectedTab = 0; // 0 = Active, 1 = New, 2 = Past
  final _loadState = LoadStateController();
  bool _isWithdrawing = false;
  bool _isAdmin = false;
  late final _refresh = RefreshCoordinator(_loadData);
  final Set<String> _updatingPasses = {};
  bool get _actionsBlocked =>
      _isWithdrawing ||
      _updatingPasses.isNotEmpty ||
      !_loadState.hasLoaded ||
      _loadState.isLoading ||
      _loadState.error != null;

  // M2 Fix: Cache painter to avoid per-build allocation
  static final _dashedLinePainter = DashedLinePainter();
  // M2 Fix: Cache formatters to avoid per-build allocation and garbage collection
  static final _dateFormat = DateFormat('dd MMM yyyy');
  static final _dayMonthFormat = DateFormat('EEE, dd MMM');
  static final _timeFormat = DateFormat('h:mm a');

  RealtimeChannel? _outpassesSubscription;
  RealtimeChannel? _profileSubscription;

  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _activeOutpass;
  List<Map<String, dynamic>> _allActiveOutpasses = [];
  List<Map<String, dynamic>> _pastOutpasses = [];

  @override
  void initState() {
    super.initState();
    _loadState.addListener(_onLoadChanged);
    _fetchData();
  }

  void _setupRealtimeSubscription() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    if (_outpassesSubscription != null) return;
    final isAdmin = _isAdmin;

    _outpassesSubscription = _supabase
        .channel('student_outpasses_realtime_${user.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'outpasses',
          filter: isAdmin
              ? null
              : PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'student_id',
                  value: user.id,
                ),
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) _refresh.schedule();
        });

    _profileSubscription = _supabase
        .channel('student_outpass_profile_${user.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: isAdmin
              ? null
              : PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'id',
                  value: user.id,
                ),
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) _refresh.schedule();
        });
  }

  @override
  void dispose() {
    _refresh.dispose();
    _loadState.dispose();
    if (_outpassesSubscription != null) {
      _supabase.removeChannel(_outpassesSubscription!);
    }
    if (_profileSubscription != null) {
      _supabase.removeChannel(_profileSubscription!);
    }
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  void _onLoadChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadData() async {
    if (!mounted) return;

    _loadState.begin();
    final user = _supabase.auth.currentUser;

    try {
      if (user == null) throw const AppSessionExpiredException();
      // 1. Fetch Profile
      final profileRes = await _supabase
          .from('profiles')
          .select('name, room_no, bed_no, avatar_url, role')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;
      if (profileRes == null) throw const AppSessionExpiredException();

      final role = profileRes['role']?.toString().trim().toLowerCase();
      if (!const {
        'student',
        'professional',
        'admin',
        'warden',
        'staff',
      }.contains(role)) {
        throw const AppSessionExpiredException();
      }
      final isAdmin = role == 'admin' || role == 'warden' || role == 'staff';

      // 2. Fetch Active Passes & Past Passes Concurrently with pagination/limits
      // This prevents N+1 fetching and unbounded table scans
      var activeQuery = _supabase
          .from('outpasses')
          .select(
            'id, student_id, status, destination, purpose, leave_type, departure_time, return_time, created_at, profiles!outpasses_student_id_fkey(name, room_no)',
          )
          .or(
            'status.eq.pending,status.eq.approved,status.eq.Pending,status.eq.Approved',
          );

      var pastQuery = _supabase
          .from('outpasses')
          .select(
            'id, student_id, status, destination, purpose, leave_type, departure_time, return_time, created_at, profiles!outpasses_student_id_fkey(name, room_no)',
          )
          .or(
            'status.eq.completed,status.eq.rejected,status.eq.expired,status.eq.Completed,status.eq.Rejected,status.eq.Expired',
          );

      if (!isAdmin) {
        activeQuery = activeQuery.eq('student_id', user.id);
        pastQuery = pastQuery.eq('student_id', user.id);
      }

      final responses = await Future.wait([
        activeQuery.order('created_at', ascending: false),
        pastQuery.order('created_at', ascending: false).limit(50),
      ]).timeout(const Duration(seconds: 15));

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;

      final fetchedActive = List<Map<String, dynamic>>.from(responses[0]);
      final fetchedPast = List<Map<String, dynamic>>.from(responses[1]);

      Map<String, dynamic>? active;
      final List<Map<String, dynamic>> allActive = [];
      final now = TimeService.nowUtc();

      // Post-process active to move locally expired passes to past history
      for (var op in fetchedActive) {
        final status = (op['status'] as String? ?? '').toLowerCase();
        final returnTimeStr = op['return_time'] as String?;

        if (returnTimeStr != null) {
          final returnTime = DateTime.tryParse(returnTimeStr);
          if (returnTime != null &&
              (status == 'approved' || status == 'pending') &&
              returnTime.isBefore(now)) {
            // Pass expired locally, move it to history
            op['status'] = status == 'approved' ? 'completed' : 'expired';
            fetchedPast.insert(0, op);

            // Expiry is enforced by the database, not by resident writes.

            continue;
          }
        }
        active ??= op; // The most recent active one
        allActive.add(op);
      }

      fetchedPast.sort((a, b) {
        final dateA =
            DateTime.tryParse(a['created_at'] ?? '') ?? DateTime(2000);
        final dateB =
            DateTime.tryParse(b['created_at'] ?? '') ?? DateTime(2000);
        return dateB.compareTo(dateA); // Descending order
      });

      setState(() {
        _profile = {
          ...profileRes,
          'avatar_url': parseHttpsUri(profileRes['avatar_url'])?.toString(),
        };
        _isAdmin = isAdmin;
        _activeOutpass = active;
        _allActiveOutpasses = allActive;
        _pastOutpasses = fetchedPast;
      });
      _loadState.succeed();
      _setupRealtimeSubscription();
    } catch (e) {
      if (mounted) _loadState.fail(e);
    }
  }

  Future<void> _updateOutpassStatus(String outpassId, String newStatus) async {
    final userId = _supabase.auth.currentUser?.id;
    if (mounted && userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to update an outpass.',
      );
      return;
    }
    if (!mounted ||
        userId == null ||
        !_loadState.hasLoaded ||
        _loadState.error != null ||
        _loadState.isLoading ||
        _loadState.isRefreshing ||
        _updatingPasses.isNotEmpty ||
        !_updatingPasses.add(outpassId)) {
      return;
    }
    final originalActive = _activeOutpass;
    // OPTIMISTIC UI UPDATE
    // Instantly modify local lists without waiting for network
    final originalAllActive = _allActiveOutpasses
        .map((pass) => Map<String, dynamic>.from(pass))
        .toList();
    final originalPast = _pastOutpasses
        .map((pass) => Map<String, dynamic>.from(pass))
        .toList();

    setState(() {
      final index = _allActiveOutpasses.indexWhere(
        (o) => o['id'].toString() == outpassId,
      );
      if (index != -1) {
        final op = Map<String, dynamic>.from(
          _allActiveOutpasses.removeAt(index),
        );
        op['status'] = newStatus;
        if (newStatus == 'rejected' || newStatus == 'completed') {
          _pastOutpasses.insert(0, op);
        } else {
          _allActiveOutpasses.insert(index, op);
        }
      }
      _activeOutpass = _allActiveOutpasses.isEmpty
          ? null
          : _allActiveOutpasses.first;
    });

    try {
      await _supabase
          .from('outpasses')
          .update({'status': newStatus, 'approved_by': userId})
          .eq('id', outpassId)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newStatus == 'approved' ? 'Outpass approved.' : 'Outpass updated.',
          ),
        ),
      );
    } catch (e) {
      // Revert if network call fails
      if (!mounted) return;
      setState(() {
        _allActiveOutpasses = originalAllActive;
        _pastOutpasses = originalPast;
        _activeOutpass = originalActive;
      });
      showActionFailure(context, e, fallback: 'Could not update this pass.');
    } finally {
      _updatingPasses.remove(outpassId);
      if (mounted) await _fetchData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AppMotion.durationOf(context, AppMotion.emphasized),
      curve: AppMotion.move,
      color: ThemeColors.surface,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LoadStateView(
          state: _loadState,
          onRetry: _fetchData,
          loadingLabel: 'Loading outpasses',
          errorFallback: 'Could not load outpasses.',
          child: Column(
            children: [
              MotionSwitcher(
                animateSize: true,
                retainOutgoing: false,
                child: _updatingPasses.isNotEmpty || _isWithdrawing
                    ? const MotionProgress(
                        key: ValueKey('updating-pass'),
                        child: LinearProgressIndicator(),
                      )
                    : const SizedBox.shrink(key: ValueKey('pass-idle')),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _fetchData,
                  color: ThemeColors.brand700,
                  backgroundColor: const Color(0xFF131514),
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      SliverToBoxAdapter(
                        child: MotionEntrance(child: _buildSegmentedControl()),
                      ),
                      ..._buildTabSlivers(),
                      const SliverToBoxAdapter(child: SizedBox(height: 100)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSegmentedControl() {
    final activeCount = _isAdmin
        ? _allActiveOutpasses.length
        : (_activeOutpass != null ? 1 : 0);
    final tabCount = _isAdmin ? 2 : 3;
    final visualIndex = (_isAdmin && _selectedTab == 2) ? 1 : _selectedTab;
    final isDark = ThemeColors.isDark;

    return Container(
      color: ThemeColors.surface0,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.emphasized),
        curve: AppMotion.move,
        height: 44,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF141C18) : ThemeColors.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.05),
            width: 1,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tabWidth = constraints.maxWidth / tabCount;
            return Stack(
              children: [
                // Sliding indicator follows the shared emphasized motion.
                AnimatedPositioned(
                  duration: AppMotion.durationOf(context, AppMotion.emphasized),
                  curve: AppMotion.move,
                  left: (visualIndex * tabWidth) + 3,
                  top: 3,
                  bottom: 3,
                  width: tabWidth - 6,
                  child: AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.enter,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: isDark
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF26332C), Color(0xFF1A2420)],
                            )
                          : null,
                      color: isDark ? null : Colors.white,
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF81C784).withValues(alpha: 0.4)
                            : ThemeColors.brand700.withValues(alpha: 0.25),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.45 : 0.08,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),

                // Interactive Tab Options
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTab(
                      index: 0,
                      title: 'Active Pass',
                      icon: Icons.badge_rounded,
                      iconTurns: 0.05,
                      badgeCount: activeCount > 0 ? activeCount : null,
                      showLiveDot: activeCount > 0,
                    ),
                    if (!_isAdmin)
                      _buildTab(
                        index: 1,
                        title: 'New Request',
                        icon: Icons.add_circle_outline_rounded,
                        iconTurns: 0.25,
                      ),
                    _buildTab(
                      index: 2,
                      title: 'Past History',
                      icon: Icons.history_rounded,
                      iconTurns: -0.25,
                      badgeCount: _pastOutpasses.isNotEmpty
                          ? _pastOutpasses.length
                          : null,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTab({
    required int index,
    required String title,
    required IconData icon,
    double iconTurns = 0.0,
    int? badgeCount,
    bool showLiveDot = false,
  }) {
    final isActive = _selectedTab == index;
    final isDark = ThemeColors.isDark;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: MotionPress(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            onTap: () {
              if (_selectedTab != index) {
                HapticFeedback.selectionClick();
                setState(() => _selectedTab = index);
              }
            },
            child: AnimatedOpacity(
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.enter,
              opacity: isActive ? 1.0 : 0.6,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Coordinated icon rotation and scale.
                        AnimatedRotation(
                          turns: isActive ? iconTurns : 0.0,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.emphasized,
                          ),
                          curve: AppMotion.move,
                          child: AnimatedScale(
                            scale: isActive ? 1.08 : 0.95,
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.move,
                            child: Icon(
                              icon,
                              size: 14,
                              color: isActive
                                  ? ThemeColors.brand700
                                  : ThemeColors.ink500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),

                        // Animated Label
                        AnimatedDefaultTextStyle(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 11,
                            fontWeight: isActive
                                ? FontWeight.bold
                                : FontWeight.w500,
                            letterSpacing: -0.15,
                            color: isActive
                                ? (isDark ? Colors.white : ThemeColors.ink900)
                                : ThemeColors.ink500,
                          ),
                          child: Text(title),
                        ),

                        // Live Dot or Badge Counter
                        if (badgeCount != null) ...[
                          const SizedBox(width: 4),
                          AnimatedContainer(
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.enter,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 16,
                              minHeight: 16,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? (isDark
                                        ? const Color(0xFF81C784)
                                        : ThemeColors.brand700)
                                  : (isDark
                                        ? const Color(0xFF1E2D25)
                                        : ThemeColors.mint100),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color:
                                    (isActive
                                            ? Colors.white
                                            : ThemeColors.brand700)
                                        .withValues(alpha: 0.25),
                                width: 0.8,
                              ),
                              boxShadow: isActive
                                  ? [
                                      BoxShadow(
                                        color:
                                            (isDark
                                                    ? const Color(0xFF81C784)
                                                    : ThemeColors.brand700)
                                                .withValues(alpha: 0.25),
                                        blurRadius: 4,
                                        offset: const Offset(0, 1),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Center(
                              child: Text(
                                '$badgeCount',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: isActive
                                      ? (isDark
                                            ? const Color(0xFF0F1A13)
                                            : Colors.white)
                                      : (isDark
                                            ? const Color(0xFF81C784)
                                            : ThemeColors.brand700),
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ),
                        ] else if (showLiveDot) ...[
                          const SizedBox(width: 4),
                          Container(
                            width: 5.5,
                            height: 5.5,
                            decoration: BoxDecoration(
                              color: ThemeColors.brand700,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: ThemeColors.brand700.withValues(
                                    alpha: 0.6,
                                  ),
                                  blurRadius: 3,
                                  spreadRadius: 0.5,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTabSlivers() {
    if (_selectedTab == 0) {
      if (_isAdmin) {
        return _buildOutpassSlivers(
          _allActiveOutpasses,
          'ACTIVE PASSES',
          'No students have active gate passes.',
        );
      } else {
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: MotionSwitcher(
                child: _activeOutpass != null
                    ? _buildActivePass()
                    : _buildNoActivePass(),
              ),
            ),
          ),
        ];
      }
    } else if (_selectedTab == 1) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: MotionEntrance(
              key: const ValueKey('new-outpass-tab'),
              index: 1,
              child: NewOutpassRequestForm(
                key: const ValueKey('new-outpass-form'),
                profile: _profile,
                activePass: _activeOutpass,
                enabled: !_actionsBlocked,
                onViewActivePass: () => setState(() => _selectedTab = 0),
                onPassCancelled: _fetchData,
                onSubmitted: () {
                  _refresh.schedule();
                  setState(() => _selectedTab = 0);
                },
              ),
            ),
          ),
        ),
      ];
    } else {
      return _buildOutpassSlivers(
        _pastOutpasses,
        'PAST HISTORY',
        'No past outpasses yet.',
      );
    }
  }

  Widget _buildNoActivePass() {
    final isDark = ThemeColors.isDark;
    final roomNo = _profile?['room_no'] ?? '—';
    final studentName = _profile?['name'] ?? 'Resident';

    return MotionEntrance(
      key: const ValueKey('no-active-pass'),
      index: 1,
      child: Column(
        children: [
          // 1. Hero Empty State Card
          FrostedGlassCard(
            useBlur: false,
            padding: const EdgeInsets.all(24),
            borderRadius: 20,
            child: Column(
              children: [
                // Top Status Beacon Pill
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E2D25)
                        : ThemeColors.mint100,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color:
                          (isDark
                                  ? const Color(0xFF81C784)
                                  : ThemeColors.brand700)
                              .withValues(alpha: 0.3),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: ThemeColors.brand700.withValues(
                                alpha: 0.6,
                              ),
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'CAMPUS RESIDENT • CHECKED IN',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Illustration Circle
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? [const Color(0xFF26382E), const Color(0xFF16221B)]
                          : [ThemeColors.mint100, ThemeColors.surface100],
                    ),
                    border: Border.all(
                      color: ThemeColors.brand700.withValues(alpha: 0.25),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: ThemeColors.brand700.withValues(
                          alpha: isDark ? 0.2 : 0.1,
                        ),
                        blurRadius: 16,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.badge_outlined,
                    size: 34,
                    color: ThemeColors.brand700,
                  ),
                ),
                const SizedBox(height: 16),

                // Heading & Description
                Text(
                  'No Active Gate Pass',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.ink900,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _isAdmin
                      ? 'No students currently have active or approved gate passes.'
                      : 'Hi $studentName, you are currently inside the hostel (Room $roomNo). Whenever you need to leave the campus, submit a quick outpass request.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: ThemeColors.ink500,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),

                // Primary Action Button
                if (!_isAdmin)
                  BouncingButton(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      setState(() => _selectedTab = 1);
                    },
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [ThemeColors.brand700, ThemeColors.brand600],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: ThemeColors.brand700.withValues(alpha: 0.35),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_circle_outline_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Request New Outpass',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // 2. Curfew Guidelines Quick Info Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF141C18)
                  : ThemeColors.surface100.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : ThemeColors.borderCard,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Hostel Exit Guidelines',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildGuidelineRow(
                  Icons.access_time_rounded,
                  'Daily Curfew',
                  'Day outpass curfews are strictly at 9:00 PM. Biometric punch required at Gate 1.',
                ),
                const SizedBox(height: 10),
                _buildGuidelineRow(
                  Icons.nights_stay_outlined,
                  'Overnight & Weekend',
                  'Overnight requests require parent intimation & warden approval prior to 6:00 PM.',
                ),
                const SizedBox(height: 10),
                _buildGuidelineRow(
                  Icons.phone_in_talk_outlined,
                  'Helpline Desk',
                  'In case of emergency delays, contact the hostel security desk immediately.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGuidelineRow(IconData icon, String title, String description) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: ThemeColors.brand700.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 14, color: ThemeColors.brand700),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                description,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.35,
                  color: ThemeColors.ink500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActivePass() {
    final op = _activeOutpass!;
    final isDark = ThemeColors.isDark;
    final name = _profile?['name'] ?? 'Resident Student';
    final roomNo = _profile?['room_no'] ?? '—';
    final bedNo = _profile?['bed_no'] ?? '—';
    final initials = name
        .split(' ')
        .map((w) => w.isNotEmpty ? w[0] : '')
        .take(2)
        .join()
        .toUpperCase();
    final status = (op['status'] as String? ?? 'pending').toLowerCase();
    final isApproved = status == 'approved';
    final isPending = status == 'pending';
    final destination = op['destination'] as String? ?? '—';
    final purpose = op['purpose'] as String? ?? '';
    final leaveType = op['leave_type'] as String? ?? 'Day Out';

    // Parse DateTime objects
    final depDateTime = op['departure_time'] != null
        ? TimeService.parseIst(op['departure_time'])
        : null;
    final retDateTime = op['return_time'] != null
        ? TimeService.parseIst(op['return_time'])
        : null;

    final depDateStr = depDateTime != null
        ? _dayMonthFormat.format(depDateTime)
        : '—';
    final depTimeStr = depDateTime != null
        ? _timeFormat.format(depDateTime)
        : '—';
    final retDateStr = retDateTime != null
        ? _dayMonthFormat.format(retDateTime)
        : '—';
    final retTimeStr = retDateTime != null
        ? _timeFormat.format(retDateTime)
        : '—';

    // Duration computation
    String durationStr = '—';
    if (depDateTime != null &&
        retDateTime != null &&
        retDateTime.isAfter(depDateTime)) {
      final diff = retDateTime.difference(depDateTime);
      final h = diff.inHours;
      final m = diff.inMinutes % 60;
      durationStr = h > 0 ? (m > 0 ? '${h}h ${m}m' : '${h}h') : '${m}m';
    }

    // Token ID
    final outpassId = shortOutpassId(op['id']);
    final token = '#OUT-$outpassId';

    // Live Curfew Status & Timeline computation
    final now = TimeService.now();
    String curfewHeadline = '';
    String curfewSubtitle = '';
    String statusBadgeText = isApproved ? 'APPROVED' : 'UNDER REVIEW';
    Color curfewStatusColor = isApproved
        ? ThemeColors.brand700
        : ThemeColors.statusWarning;
    double? progressRatio;

    if (isApproved) {
      if (depDateTime != null && now.isBefore(depDateTime)) {
        final diff = depDateTime.difference(now);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline = h > 0 ? 'Departs in ${h}h ${m}m' : 'Departs in ${m}m';
        curfewSubtitle = 'Scheduled gate exit at $depTimeStr';
        curfewStatusColor = const Color(0xFF0284C7); // Sky blue
        statusBadgeText = 'APPROVED • UPCOMING';
        progressRatio = 0.0;
      } else if (retDateTime != null && now.isBefore(retDateTime)) {
        final diff = retDateTime.difference(now);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline = h > 0 ? 'Curfew in ${h}h ${m}m' : 'Curfew in ${m}m';
        curfewSubtitle = 'Return to hostel by $retTimeStr (Gate 1)';
        curfewStatusColor = h <= 1
            ? const Color(0xFFF59E0B)
            : (isDark ? const Color(0xFF81C784) : ThemeColors.brand700);
        statusBadgeText = 'ACTIVE • OUTSIDE';

        if (depDateTime != null && retDateTime.isAfter(depDateTime)) {
          final total = retDateTime.difference(depDateTime).inSeconds;
          final elapsed = now.difference(depDateTime).inSeconds;
          if (total > 0) {
            progressRatio = (elapsed / total).clamp(0.0, 1.0);
          }
        }
      } else if (retDateTime != null && now.isAfter(retDateTime)) {
        final diff = now.difference(retDateTime);
        final h = diff.inHours;
        final m = diff.inMinutes % 60;
        curfewHeadline =
            'Curfew Exceeded by ${h > 0 ? "${h}h ${m}m" : "${m}m"}';
        curfewSubtitle = 'Report to Gate 1 security & warden desk immediately';
        curfewStatusColor = ThemeColors.statusDanger;
        statusBadgeText = 'OVERDUE';
        progressRatio = 1.0;
      } else {
        curfewHeadline = 'Gate Pass Approved';
        curfewSubtitle = 'Valid for gate exit and entry';
        curfewStatusColor = ThemeColors.brand700;
        statusBadgeText = 'APPROVED';
      }
    } else {
      curfewHeadline = 'Waiting for Warden Approval';
      curfewSubtitle = 'Submitted for $leaveType. Approvals take ~15–30 mins';
      curfewStatusColor = ThemeColors.statusWarning;
      statusBadgeText = 'PENDING';
    }

    return MotionEntrance(
      key: const ValueKey('active-pass'),
      index: 1,
      child: Column(
        children: [
          // 1. TOP LIVE STATUS & CURFEW HERO CARD
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: isApproved
                  ? (isDark ? const Color(0xFF16251E) : ThemeColors.mint100)
                  : (isDark ? const Color(0xFF2C2214) : ThemeColors.warningBg),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: curfewStatusColor.withValues(alpha: 0.35),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: curfewStatusColor.withValues(
                    alpha: isDark ? 0.2 : 0.08,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Glowing Beacon Dot
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: curfewStatusColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: curfewStatusColor.withValues(alpha: 0.7),
                                blurRadius: 6,
                                spreadRadius: 1.5,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            curfewHeadline,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : ThemeColors.ink900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: curfewStatusColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: curfewStatusColor.withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        statusBadgeText,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: curfewStatusColor,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(
                    curfewSubtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark
                          ? const Color(0xFFB0C4B8)
                          : ThemeColors.ink500,
                    ),
                  ),
                ),
                if (progressRatio != null) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: MotionProgress(
                        child: LinearProgressIndicator(
                          value: progressRatio,
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            curfewStatusColor,
                          ),
                          minHeight: 4,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 14),

          // 2. THE DIGITAL BOARDING PASS TICKET
          Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141C18) : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : ThemeColors.borderCard,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.07),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              children: [
                // Top Header Banner
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isDark
                          ? [const Color(0xFF1C2721), const Color(0xFF141E19)]
                          : [const Color(0xFF2C4F46), const Color(0xFF3B675C)],
                    ),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(17),
                    ),
                  ),
                  child: Column(
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.confirmation_number_outlined,
                                color: Colors.white.withValues(alpha: 0.85),
                                size: 14,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  "SABARI'S NEST RESIDENCE",
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.85),
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              leaveType.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'DIGITAL GATE PASS',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              SizedBox(height: 1),
                              Text(
                                'Hostel Gate 1 • Biometric Desk',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                          // Copy Token Pill
                          BouncingButton(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: token));
                              HapticFeedback.selectionClick();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.28),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      token,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.copy_rounded,
                                    color: Colors.white,
                                    size: 11,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Resident Profile Strip
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF18221D)
                        : ThemeColors.surface50,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: ThemeColors.brand100,
                        backgroundImage: _profile?['avatar_url'] != null
                            ? ResizeImage(
                                NetworkImage(_profile!['avatar_url']),
                                width: 128,
                              )
                            : null,
                        onBackgroundImageError: _profile?['avatar_url'] == null
                            ? null
                            : (_, _) {},
                        child: _profile?['avatar_url'] == null
                            ? Text(
                                initials,
                                style: TextStyle(
                                  color: ThemeColors.brand700,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                                fontSize: 13.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              'Room $roomNo • Bed $bedNo • Resident',
                              style: TextStyle(
                                color: ThemeColors.ink500,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (isDark
                                      ? const Color(0xFF81C784)
                                      : ThemeColors.brand700)
                                  .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 12,
                              color: ThemeColors.brand700,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Verified',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.brand700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Perforation Divider with Semicircular Notches
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 22,
                      decoration: BoxDecoration(
                        color: ThemeColors.surface,
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(11),
                        ),
                      ),
                    ),
                    Expanded(child: CustomPaint(painter: _dashedLinePainter)),
                    Container(
                      width: 12,
                      height: 22,
                      decoration: BoxDecoration(
                        color: ThemeColors.surface,
                        borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(11),
                        ),
                      ),
                    ),
                  ],
                ),

                // Itinerary Section (Departure ➔ Return Curfew)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Departure Block
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.flight_takeoff_rounded,
                                      size: 14,
                                      color: ThemeColors.brand700,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        'DEPARTURE',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.6,
                                          color: ThemeColors.ink500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  depTimeStr,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.ink900,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  depDateStr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: ThemeColors.ink500,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Transit Track & Duration Badge
                          Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0xFF1E2D25)
                                      : ThemeColors.mint100,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color:
                                        (isDark
                                                ? const Color(0xFF81C784)
                                                : ThemeColors.brand700)
                                            .withValues(alpha: 0.25),
                                    width: 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.timelapse_rounded,
                                      size: 12,
                                      color: ThemeColors.brand700,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      durationStr,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: ThemeColors.brand700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Container(
                                    width: 16,
                                    height: 1,
                                    color: ThemeColors.borderCard,
                                  ),
                                  Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 11,
                                    color: ThemeColors.ink300,
                                  ),
                                  Container(
                                    width: 16,
                                    height: 1,
                                    color: ThemeColors.borderCard,
                                  ),
                                ],
                              ),
                            ],
                          ),

                          // Return Curfew Block
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    const Icon(
                                      Icons.flight_land_rounded,
                                      size: 14,
                                      color: Color(0xFFF59E0B),
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        'RETURN CURFEW',
                                        textAlign: TextAlign.end,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.6,
                                          color: ThemeColors.ink500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  retTimeStr,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.ink900,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  retDateStr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: ThemeColors.ink500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 14),

                      // Destination & Purpose Cards
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF19221E)
                              : ThemeColors.surface100.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.05)
                                : ThemeColors.borderCard,
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: ThemeColors.brand700.withValues(
                                      alpha: 0.12,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.location_on_rounded,
                                    size: 14,
                                    color: ThemeColors.brand700,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'DESTINATION',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.5,
                                          color: ThemeColors.ink500,
                                        ),
                                      ),
                                      Text(
                                        destination,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold,
                                          color: ThemeColors.ink900,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (purpose.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Divider(
                                  height: 1,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : ThemeColors.borderCard,
                                ),
                              ),
                              Row(
                                children: [
                                  Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.12),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.edit_note_rounded,
                                      size: 14,
                                      color: Color(0xFFF59E0B),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'PURPOSE / REASON',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.5,
                                            color: ThemeColors.ink500,
                                          ),
                                        ),
                                        Text(
                                          purpose,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: ThemeColors.ink700,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      // Digital Security Barcode & Scanner Box
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF0F1512)
                              : const Color(0xFFF4F6F5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : ThemeColors.borderCard,
                          ),
                        ),
                        child: Column(
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.qr_code_scanner_rounded,
                                      size: 13,
                                      color: ThemeColors.brand700,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        'GATE SCANNER CODE',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.8,
                                          color: isDark
                                              ? const Color(0xFF81C784)
                                              : ThemeColors.brand700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  'BIOMETRIC DESK 1',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.6,
                                    color: ThemeColors.ink500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            // Realistic Simulated Barcode Graphic
                            SizedBox(
                              height: 38,
                              width: double.infinity,
                              child: CustomPaint(
                                painter: BarcodeCustomPainter(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.85)
                                      : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),

                            // Monospace Barcode String
                            Text(
                              '* $token *',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                                letterSpacing: 3,
                                color: ThemeColors.ink700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Present this screen to security officer upon hostel exit & entry',
                              style: TextStyle(
                                fontSize: 9.5,
                                color: ThemeColors.ink500,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // 3. ACTION BUTTONS & SAFETY SHORTCUTS
          if (isPending) ...[
            BouncingButton(
              onTap: _actionsBlocked
                  ? null
                  : () => _confirmWithdrawPass(op['id'].toString()),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: ThemeColors.statusDanger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: ThemeColors.statusDanger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.cancel_outlined,
                      size: 16,
                      color: ThemeColors.statusDanger,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Cancel & Withdraw Request',
                      style: TextStyle(
                        color: ThemeColors.statusDanger,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            MotionPress(
              child: TextButton.icon(
                onPressed: () => _showHostelHelpSheet(context),
                icon: Icon(
                  Icons.support_agent_rounded,
                  size: 15,
                  color: ThemeColors.ink500,
                ),
                label: Text(
                  'Need Urgent Approval? Contact Warden',
                  style: TextStyle(fontSize: 12, color: ThemeColors.ink500),
                ),
              ),
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: BouncingButton(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: token));
                      HapticFeedback.selectionClick();
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: ThemeColors.brand700,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: ThemeColors.brand700.withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Copy Token',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: BouncingButton(
                    onTap: () => _showHostelHelpSheet(context),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF1E2822)
                            : ThemeColors.surface100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : ThemeColors.borderCard,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.support_agent_rounded,
                            size: 16,
                            color: ThemeColors.brand700,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Hostel Helpline',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: ThemeColors.ink900,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _showHostelHelpSheet(BuildContext context) {
    final isDark = ThemeColors.isDark;
    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF161F1A) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : ThemeColors.borderCard,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag Handle
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ThemeColors.ink300.withValues(alpha: 0.4),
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
                      color: ThemeColors.brand700.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.support_agent_rounded,
                      color: ThemeColors.brand700,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hostel Desk & Helpline',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      Text(
                        'Sabari\'s Nest Campus Support',
                        style: TextStyle(
                          fontSize: 12,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Contact 1: Security Gate
              _buildHelpContactCard(
                icon: Icons.shield_outlined,
                title: 'Hostel Main Gate 1 Security',
                subtitle: 'Biometric verification & gate assistance',
                phone: '+91 94422 10001',
                isDark: isDark,
              ),
              const SizedBox(height: 10),

              // Contact 2: Warden Desk
              _buildHelpContactCard(
                icon: Icons.person_outline_rounded,
                title: 'Resident Warden Office',
                subtitle: 'Leave approvals & emergency requests',
                phone: '+91 94422 10002',
                isDark: isDark,
              ),
              const SizedBox(height: 14),

              // Curfew Warning Notice
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF231C13)
                      : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFF59E0B),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Curfew Rule: Day outpasses require biometric check-in by 9:00 PM. In case of unexpected transit delays, notify the warden office immediately.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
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
            ],
          ),
        );
      },
    );
  }

  Widget _buildHelpContactCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required String phone,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2822) : ThemeColors.surface100,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : ThemeColors.borderCard,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: ThemeColors.brand700.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: ThemeColors.brand700),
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
                    color: ThemeColors.ink900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          BouncingButton(
            onTap: () {
              Clipboard.setData(ClipboardData(text: phone));
              HapticFeedback.selectionClick();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: ThemeColors.brand700,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.phone_rounded,
                    size: 12,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    phone,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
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

  Future<void> _confirmWithdrawPass(String passId) async {
    if (!mounted ||
        _isWithdrawing ||
        _updatingPasses.isNotEmpty ||
        !_loadState.hasLoaded ||
        _loadState.error != null ||
        _loadState.isLoading ||
        _loadState.isRefreshing) {
      return;
    }
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to withdraw an outpass.',
      );
      return;
    }
    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ThemeColors.isDark
            ? const Color(0xFF1C2721)
            : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Withdraw Request?',
          style: TextStyle(
            color: ThemeColors.ink900,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to cancel this pending outpass request? You will be able to submit a new request immediately.',
          style: TextStyle(color: ThemeColors.ink500, fontSize: 13),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Keep It',
                style: TextStyle(color: ThemeColors.ink500),
              ),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeColors.statusDanger,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Withdraw',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true &&
        mounted &&
        _supabase.auth.currentUser?.id == userId &&
        _updatingPasses.add(passId)) {
      try {
        setState(() => _isWithdrawing = true);
        await withdrawPendingOutpass(
          _supabase,
          passId: passId,
          residentId: userId,
        );
        unawaited(HapticFeedback.lightImpact());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Outpass request withdrawn.')),
        );
        await _fetchData();
      } catch (e) {
        if (!mounted) return;
        showActionFailure(
          context,
          e,
          fallback: 'Could not withdraw this request.',
        );
      } finally {
        _updatingPasses.remove(passId);
        if (mounted) setState(() => _isWithdrawing = false);
      }
    }
  }

  List<Widget> _buildOutpassSlivers(
    List<Map<String, dynamic>> list,
    String title,
    String emptyMsg, {
    int? limit,
  }) {
    if (list.isEmpty) {
      return [
        SliverPadding(
          key: ValueKey('outpass-list-$title'),
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          sliver: MotionSliverList<Map<String, dynamic>>(
            key: ValueKey('outpass-rows-$title'),
            items: const [],
            itemKey: (op) => op['id'] ?? op,
            itemBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 16.0,
            ),
            child: FrostedGlassCard(
              useBlur: false,
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
              borderRadius: 16,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: ThemeColors.isDark
                          ? const Color(0xFF161F1A)
                          : ThemeColors.mint100,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.history_toggle_off_rounded,
                      size: 26,
                      color: ThemeColors.brand700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No Records Found',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: ThemeColors.ink900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    emptyMsg,
                    style: TextStyle(color: ThemeColors.ink500, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    final displayList = (limit != null ? list.take(limit).toList() : list);

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: ThemeColors.ink500,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: ThemeColors.surface100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${list.length} ${list.length == 1 ? "record" : "records"}',
                  style: TextStyle(
                    color: ThemeColors.ink700,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      SliverPadding(
        key: ValueKey('outpass-list-$title'),
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        sliver: MotionSliverList<Map<String, dynamic>>(
          key: ValueKey('outpass-rows-$title'),
          items: displayList,
          itemKey: (op) => op['id'] ?? op,
          itemBuilder: (context, op, index) {
            final status = (op['status'] as String? ?? 'pending').toLowerCase();

            Widget? actions;
            if (_isAdmin && status == 'pending' && op['id'] != null) {
              final fullId = op['id'].toString();
              actions = Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  MotionPress(
                    enabled: !_actionsBlocked,
                    child: TextButton(
                      onPressed: _actionsBlocked
                          ? null
                          : () => _updateOutpassStatus(fullId, 'rejected'),
                      child: Text(
                        'Reject',
                        style: TextStyle(
                          color: ThemeColors.statusDanger,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  MotionPress(
                    enabled: !_actionsBlocked,
                    child: ElevatedButton(
                      onPressed: _actionsBlocked
                          ? null
                          : () => _updateOutpassStatus(fullId, 'approved'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ThemeColors.brand700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        'Approve',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              );
            }

            return OutpassHistoryCard(
              key: ValueKey(op['id'] ?? index),
              outpass: op,
              actions: actions,
            );
          },
        ),
      ),
    ];
  }
}

class OutpassHistoryCard extends StatefulWidget {
  final Map<String, dynamic> outpass;
  final Widget? actions;

  const OutpassHistoryCard({super.key, required this.outpass, this.actions});

  @override
  State<OutpassHistoryCard> createState() => _OutpassHistoryCardState();
}

class _OutpassHistoryCardState extends State<OutpassHistoryCard> {
  bool _isExpanded = false;

  @override
  Widget build(BuildContext context) {
    final op = widget.outpass;
    final isDark = ThemeColors.isDark;
    final leaveType = op['leave_type'] as String? ?? 'Day Out';
    final destination = op['destination'] as String? ?? '—';
    final purpose = op['purpose'] as String? ?? '';
    final studentName = op['profiles']?['name'] as String?;
    final roomNo = op['profiles']?['room_no'] as String?;
    final status = (op['status'] as String? ?? 'pending').toLowerCase();

    // Dates & Times
    final depRaw = op['departure_time'];
    final retRaw = op['return_time'];
    final depParsed = depRaw != null
        ? TimeService.parseIst(depRaw.toString())
        : null;
    final retParsed = retRaw != null
        ? TimeService.parseIst(retRaw.toString())
        : null;
    final depDate = depParsed != null
        ? _StudentOutpassScreenState._dateFormat.format(depParsed)
        : '—';
    final depTime = depParsed != null
        ? _StudentOutpassScreenState._timeFormat.format(depParsed)
        : '—';
    final retDate = retParsed != null
        ? _StudentOutpassScreenState._dateFormat.format(retParsed)
        : '—';
    final retTime = retParsed != null
        ? _StudentOutpassScreenState._timeFormat.format(retParsed)
        : '—';

    final outpassId = shortOutpassId(op['id']);
    final token = '#OUT-$outpassId';

    // Status config with vibrant badges
    final Color statusColor;
    final Color statusBg;
    final String statusLabel;
    final IconData statusIcon;

    switch (status) {
      case 'approved':
        statusColor = const Color(0xFF0284C7);
        statusBg = isDark ? const Color(0xFF162A34) : const Color(0xFFE0F2FE);
        statusLabel = 'Approved';
        statusIcon = Icons.verified_rounded;
        break;
      case 'rejected':
        statusColor = ThemeColors.statusDanger;
        statusBg = isDark ? const Color(0xFF331A1C) : const Color(0xFFFEE2E2);
        statusLabel = 'Rejected';
        statusIcon = Icons.cancel_rounded;
        break;
      case 'expired':
        statusColor = ThemeColors.statusWarning;
        statusBg = isDark ? const Color(0xFF332A1C) : ThemeColors.warningBg;
        statusLabel = 'Expired';
        statusIcon = Icons.timer_off_outlined;
        break;
      case 'completed':
        statusColor = isDark ? const Color(0xFF81C784) : ThemeColors.brand700;
        statusBg = isDark ? const Color(0xFF1E2D25) : const Color(0xFFE8F5E9);
        statusLabel = 'Completed';
        statusIcon = Icons.check_circle_rounded;
        break;
      default:
        statusColor = ThemeColors.statusWarning;
        statusBg = isDark ? const Color(0xFF332A1C) : ThemeColors.warningBg;
        statusLabel = 'Pending';
        statusIcon = Icons.hourglass_top_rounded;
    }

    return FrostedGlassCard(
      useBlur: false,
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
      child: MotionPress(
        enabled: widget.actions == null,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _isExpanded = !_isExpanded);
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: Avatar/Icon + Title + Status Pill
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Leading Status Icon Circle
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: statusBg,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.25),
                          width: 1,
                        ),
                      ),
                      child: Icon(statusIcon, color: statusColor, size: 18),
                    ),
                    const SizedBox(width: 10),

                    // Title & Room/LeaveType Subtitle
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            studentName ?? leaveType,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: ThemeColors.ink900,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              if (roomNo != null) ...[
                                Text(
                                  'Room $roomNo',
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  ' • ',
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                              Text(
                                leaveType,
                                style: TextStyle(
                                  color: ThemeColors.brand700,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Status Badge Chip
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3.5,
                      ),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.3),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: statusColor.withValues(alpha: 0.08),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // Middle Box: Travel Schedule
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.03)
                        : ThemeColors.surface100.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : Colors.black.withValues(alpha: 0.03),
                    ),
                  ),
                  child: Row(
                    children: [
                      // Out Date & Time
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 12,
                                  color: ThemeColors.brand700,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Departure',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: ThemeColors.ink500,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              depDate,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            Text(
                              depTime,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Connecting Arrow
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E2823)
                              : ThemeColors.mint100,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 14,
                          color: ThemeColors.brand700,
                        ),
                      ),

                      // Return Date & Time
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  'Return',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: ThemeColors.ink500,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 12,
                                  color: ThemeColors.statusWarning,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              retDate,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            Text(
                              retTime,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Expandable Details Section with AnimatedSize
                AnimatedSize(
                  duration: AppMotion.durationOf(context, AppMotion.standard),
                  curve: AppMotion.enter,
                  child: _isExpanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 12),
                            Divider(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : ThemeColors.borderCard,
                              height: 1,
                            ),
                            const SizedBox(height: 12),

                            // Destination & Purpose Tiles
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: _buildDetailTile(
                                    icon: Icons.location_on_rounded,
                                    iconColor: ThemeColors.brand700,
                                    label: 'Destination',
                                    value: destination,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _buildDetailTile(
                                    icon: Icons.info_outline_rounded,
                                    iconColor: ThemeColors.accentYellow,
                                    label: 'Purpose',
                                    value: purpose.isNotEmpty
                                        ? purpose
                                        : 'Not specified',
                                  ),
                                ),
                              ],
                            ),

                            if (widget.actions != null) ...[
                              const SizedBox(height: 12),
                              widget.actions!,
                            ],
                          ],
                        )
                      : const SizedBox.shrink(),
                ),

                const SizedBox(height: 10),

                // Footer: Monospace Token & Expand Toggle
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Token with Copy Action
                    GestureDetector(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: token));
                        HapticFeedback.lightImpact();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3.5,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF141C18)
                              : ThemeColors.surface100,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.04),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.confirmation_number_outlined,
                              size: 11,
                              color: ThemeColors.brand700,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              token,
                              style: TextStyle(
                                color: ThemeColors.brand700,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.copy_rounded,
                              size: 10,
                              color: ThemeColors.ink500,
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Expand / Collapse Indicator with Smooth Rotation
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isExpanded ? 'Less' : 'Details',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: ThemeColors.ink500,
                          ),
                        ),
                        const SizedBox(width: 2),
                        AnimatedRotation(
                          turns: _isExpanded ? 0.5 : 0.0,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.move,
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetailTile({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: ThemeColors.isDark
            ? const Color(0xFF161F1A)
            : ThemeColors.surface50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: iconColor),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: ThemeColors.ink500,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ThemeColors.ink900,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = ThemeColors.borderCard
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    double dashWidth = 5;
    double dashSpace = 3;
    double startX = 0;
    while (startX < size.width) {
      canvas.drawLine(
        Offset(startX, size.height / 2),
        Offset(startX + dashWidth, size.height / 2),
        paint,
      );
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

class BarcodeCustomPainter extends CustomPainter {
  final Color color;
  const BarcodeCustomPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    // Pattern of relative bar widths and gaps for realistic barcode
    const pattern = [
      3,
      1,
      2,
      2,
      4,
      1,
      2,
      3,
      1,
      4,
      2,
      1,
      3,
      2,
      1,
      2,
      4,
      1,
      2,
      3,
      1,
      2,
      3,
      4,
      1,
      2,
      1,
      3,
      2,
      4,
      1,
      2,
      3,
      1,
      2,
      4,
      2,
      1,
      3,
      2,
      4,
      1,
      2,
      1,
      3,
      2,
      1,
      4,
      2,
      3,
      1,
      2,
      1,
      4,
      3,
      2,
      1,
      2,
      4,
      1,
    ];

    double totalUnits = 0;
    for (int p in pattern) {
      totalUnits += p;
    }

    final unitWidth = size.width / totalUnits;
    double currentX = 0;
    bool isBar = true;

    for (int p in pattern) {
      final w = p * unitWidth;
      if (isBar) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(currentX, 0, w.clamp(1.0, 10.0), size.height),
            const Radius.circular(0.8),
          ),
          paint,
        );
      }
      currentX += w;
      isBar = !isBar;
    }
  }

  @override
  bool shouldRepaint(covariant BarcodeCustomPainter oldDelegate) =>
      oldDelegate.color != color;
}

class NewOutpassRequestForm extends StatefulWidget {
  final Map<String, dynamic>? profile;
  final Map<String, dynamic>? activePass;
  final VoidCallback? onViewActivePass;
  final VoidCallback? onPassCancelled;
  final VoidCallback onSubmitted;
  final bool enabled;

  const NewOutpassRequestForm({
    super.key,
    required this.profile,
    this.activePass,
    this.onViewActivePass,
    this.onPassCancelled,
    required this.onSubmitted,
    this.enabled = true,
  });

  @override
  State<NewOutpassRequestForm> createState() => _NewOutpassRequestFormState();
}

class _LeaveTypeMeta {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  const _LeaveTypeMeta({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });
}

class _NewOutpassRequestFormState extends State<NewOutpassRequestForm> {
  final _supabase = Supabase.instance.client;
  final _destinationController = TextEditingController();
  final _purposeController = TextEditingController();
  static final _dashedPainter = DashedLinePainter();

  // Cached formatters
  static final _shortDateFormatter = DateFormat('EEE, dd MMM');
  static final _timeFormatter = DateFormat('h:mm a');

  String _leaveType = 'Day Out';
  DateTime? _departureDate;
  TimeOfDay? _departureTime;
  DateTime? _returnDate;
  TimeOfDay? _returnTime;
  bool _isLoading = false;

  static const List<_LeaveTypeMeta> _leaveTypes = [
    _LeaveTypeMeta(
      title: 'Day Out',
      subtitle: 'Return same day before 9:00 PM',
      icon: Icons.wb_sunny_rounded,
      color: Color(0xFF10B981),
    ),
    _LeaveTypeMeta(
      title: 'Night Out',
      subtitle: 'Overnight stay outside hostel',
      icon: Icons.nightlight_round,
      color: Color(0xFF6366F1),
    ),
    _LeaveTypeMeta(
      title: 'Weekend',
      subtitle: 'Trip home or multi-day leave',
      icon: Icons.weekend_rounded,
      color: Color(0xFFF59E0B),
    ),
    _LeaveTypeMeta(
      title: 'Emergency',
      subtitle: 'Urgent medical or family need',
      icon: Icons.emergency_rounded,
      color: Color(0xFFEF4444),
    ),
    _LeaveTypeMeta(
      title: 'Late Curfew',
      subtitle: 'Extended entry beyond 9:00 PM',
      icon: Icons.more_time_rounded,
      color: Color(0xFF8B5CF6),
    ),
  ];

  static const List<Map<String, dynamic>> _quickDestinations = [
    {'name': 'Home', 'icon': Icons.home_rounded},
    {'name': 'City Mall', 'icon': Icons.local_mall_rounded},
    {'name': 'Library / Campus', 'icon': Icons.school_rounded},
    {'name': 'Hospital / Clinic', 'icon': Icons.local_hospital_rounded},
    {'name': 'Railway Station', 'icon': Icons.train_rounded},
    {'name': 'Nearby Cafe', 'icon': Icons.local_cafe_rounded},
  ];

  static const List<String> _quickPurposes = [
    'Family Visit',
    'Shopping',
    'Medical Checkup',
    'Project Work',
    'Personal Work',
  ];

  @override
  void initState() {
    super.initState();
    _applySmartDefaults('Day Out');
    _destinationController.addListener(() => setState(() {}));
    _purposeController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _destinationController.dispose();
    _purposeController.dispose();
    super.dispose();
  }

  void _applySmartDefaults(String leaveType) {
    final now = TimeService.now();
    _leaveType = leaveType;

    switch (leaveType) {
      case 'Day Out':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour >= 20) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
          _departureTime = const TimeOfDay(hour: 9, minute: 0);
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        } else {
          final nextHour = (now.minute > 30) ? (now.hour + 1) % 24 : now.hour;
          _departureTime = TimeOfDay(
            hour: nextHour < 8 ? 8 : nextHour,
            minute: (now.minute > 30) ? 0 : 30,
          );
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        }
        break;

      case 'Night Out':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
        }
        _departureTime = const TimeOfDay(hour: 18, minute: 30);
        _returnDate = _departureDate!.add(const Duration(days: 1));
        _returnTime = const TimeOfDay(hour: 8, minute: 0);
        break;

      case 'Weekend':
        int daysUntilSaturday = (DateTime.saturday - now.weekday) % 7;
        if (daysUntilSaturday == 0 && now.hour >= 9) {
          daysUntilSaturday = 7;
        }
        final sat = now.add(Duration(days: daysUntilSaturday));
        final sun = sat.add(const Duration(days: 1));
        _departureDate = DateTime(sat.year, sat.month, sat.day);
        _departureTime = const TimeOfDay(hour: 9, minute: 0);
        _returnDate = DateTime(sun.year, sun.month, sun.day);
        _returnTime = const TimeOfDay(hour: 20, minute: 30);
        break;

      case 'Emergency':
        _departureDate = DateTime(now.year, now.month, now.day);
        _departureTime = TimeOfDay(hour: now.hour, minute: now.minute);
        final emergencyReturn = now.add(const Duration(hours: 4));
        _returnDate = DateTime.utc(
          emergencyReturn.year,
          emergencyReturn.month,
          emergencyReturn.day,
        );
        _returnTime = TimeOfDay(
          hour: emergencyReturn.hour,
          minute: emergencyReturn.minute,
        );
        break;

      case 'Late Curfew':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour >= 19) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
        }
        _departureTime = const TimeOfDay(hour: 19, minute: 0);
        _returnDate = _departureDate;
        _returnTime = const TimeOfDay(hour: 22, minute: 30);
        break;
    }
  }

  String _formatTimeOfDay(TimeOfDay? time) {
    if (time == null) return '—';
    final dt = DateTime(2026, 1, 1, time.hour, time.minute);
    return _timeFormatter.format(dt);
  }

  String _calculateDuration() {
    if (_departureDate == null ||
        _departureTime == null ||
        _returnDate == null ||
        _returnTime == null) {
      return '—';
    }

    final dep = DateTime(
      _departureDate!.year,
      _departureDate!.month,
      _departureDate!.day,
      _departureTime!.hour,
      _departureTime!.minute,
    );
    final ret = DateTime(
      _returnDate!.year,
      _returnDate!.month,
      _returnDate!.day,
      _returnTime!.hour,
      _returnTime!.minute,
    );

    if (ret.isBefore(dep)) return 'Invalid';

    final diff = ret.difference(dep);
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;

    if (days > 0) {
      if (hours > 0) return '${days}d ${hours}h';
      return '${days}d';
    }
    if (hours > 0) {
      if (minutes > 0) return '${hours}h ${minutes}m';
      return '${hours}h';
    }
    return '${minutes}m';
  }

  Future<void> _pickDate({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final now = TimeService.now();
    final initialDate = isDeparture
        ? (_departureDate ?? now)
        : (_returnDate ?? _departureDate ?? now);
    final firstDate = now.subtract(const Duration(days: 1));
    final lastDate = now.add(const Duration(days: 45));

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate.isBefore(firstDate)
          ? firstDate
          : initialDate.isAfter(lastDate)
          ? lastDate
          : initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ThemeColors.isDark
              ? const ColorScheme.dark(
                  primary: Color(0xFF81C784),
                  onPrimary: Color(0xFF0F1A13),
                  surface: Color(0xFF19241E),
                  onSurface: Colors.white,
                )
              : ColorScheme.light(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  surface: Colors.white,
                  onSurface: ThemeColors.ink900,
                ),
        ),
        child: child!,
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        if (isDeparture) {
          _departureDate = picked;
          if (_returnDate != null && _returnDate!.isBefore(picked)) {
            _returnDate = picked;
          }
        } else {
          _returnDate = picked;
        }
      });
    }
  }

  Future<void> _pickTime({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final initialTime = isDeparture
        ? (_departureTime ?? TimeOfDay.now())
        : (_returnTime ?? const TimeOfDay(hour: 21, minute: 0));

    final picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ThemeColors.isDark
              ? const ColorScheme.dark(
                  primary: Color(0xFF81C784),
                  onPrimary: Color(0xFF0F1A13),
                  surface: Color(0xFF19241E),
                  onSurface: Colors.white,
                )
              : ColorScheme.light(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  surface: Colors.white,
                  onSurface: ThemeColors.ink900,
                ),
        ),
        child: child!,
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        if (isDeparture) {
          _departureTime = picked;
        } else {
          _returnTime = picked;
        }
      });
    }
  }

  Future<void> _submitOutpass() async {
    if (!mounted || _isLoading || !widget.enabled) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to submit an outpass.',
      );
      return;
    }

    final purpose = _purposeController.text.trim();
    final leaveType = _leaveType;
    final destination = _destinationController.text.trim();
    if (destination.isEmpty) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please specify your destination'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_departureDate == null ||
        _departureTime == null ||
        _returnDate == null ||
        _returnTime == null) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select departure and return times'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final departure = TimeService.utcFromIst(
      _departureDate!.year,
      _departureDate!.month,
      _departureDate!.day,
      _departureTime!.hour,
      _departureTime!.minute,
    );
    final returnDt = TimeService.utcFromIst(
      _returnDate!.year,
      _returnDate!.month,
      _returnDate!.day,
      _returnTime!.hour,
      _returnTime!.minute,
    );

    final nowUtc = TimeService.nowUtc();
    if (!returnDt.isAfter(departure) ||
        !returnDt.isAfter(nowUtc) ||
        departure.isBefore(nowUtc.subtract(const Duration(minutes: 1)))) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose a future departure and a later return time'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final qrPayload = json.encode({
      'student_id': user.id,
      'student_name': widget.profile?['name'] ?? 'Unknown',
      'room_no': widget.profile?['room_no'] ?? '',
      'destination': destination,
      'departure': departure.toIso8601String(),
      'return': returnDt.toIso8601String(),
      'leave_type': leaveType,
      'issued_at': TimeService.nowUtc().toIso8601String(),
    });

    try {
      FocusScope.of(context).unfocus();
      setState(() => _isLoading = true);
      unawaited(HapticFeedback.mediumImpact());

      // Guard: Enforce single active pass rule at database query level
      final activeCheck = await _supabase
          .from('outpasses')
          .select('id, status')
          .eq('student_id', user.id)
          .or(
            'status.eq.pending,status.eq.approved,status.eq.Pending,status.eq.Approved',
          )
          .gt('return_time', nowUtc.toIso8601String())
          .limit(1)
          .timeout(const Duration(seconds: 15));

      if (activeCheck.isNotEmpty) {
        unawaited(HapticFeedback.heavyImpact());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'You already have an active outpass. Only one pass is allowed at a time.',
            ),
            backgroundColor: ThemeColors.statusDanger,
            behavior: SnackBarBehavior.floating,
          ),
        );
        widget.onSubmitted();
        return;
      }

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;
      await _supabase
          .from('outpasses')
          .insert({
            'student_id': user.id,
            'leave_type': leaveType,
            'destination': destination,
            'purpose': purpose,
            'departure_time': departure.toIso8601String(),
            'return_time': returnDt.toIso8601String(),
            'status': 'pending',
            'qr_code_data': qrPayload,
          })
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      _destinationController.clear();
      _purposeController.clear();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Outpass request submitted.')),
      );

      widget.onSubmitted();

      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
    } catch (e) {
      if (!mounted) return;
      showActionFailure(context, e, fallback: 'Could not submit your outpass.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _confirmWithdrawPass(String passId) async {
    if (!mounted || _isLoading || !widget.enabled) return;
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to withdraw an outpass.',
      );
      return;
    }
    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ThemeColors.isDark
            ? const Color(0xFF1C2721)
            : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Withdraw Request?',
          style: TextStyle(
            color: ThemeColors.ink900,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to cancel this pending outpass request? You will be able to submit a new request immediately.',
          style: TextStyle(color: ThemeColors.ink500, fontSize: 13),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Keep It',
                style: TextStyle(color: ThemeColors.ink500),
              ),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeColors.statusDanger,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Withdraw',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true &&
        mounted &&
        !_isLoading &&
        _supabase.auth.currentUser?.id == userId) {
      try {
        setState(() => _isLoading = true);
        await withdrawPendingOutpass(
          _supabase,
          passId: passId,
          residentId: userId,
        );
        unawaited(HapticFeedback.lightImpact());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Outpass request withdrawn.')),
        );
        widget.onPassCancelled?.call();
      } catch (e) {
        if (!mounted) return;
        showActionFailure(
          context,
          e,
          fallback: 'Could not withdraw this request.',
        );
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Widget _buildActivePassBlockedState(
    bool isDark,
    Map<String, dynamic> activePass,
  ) {
    final status = (activePass['status'] as String? ?? 'pending').toLowerCase();
    final destination = activePass['destination'] as String? ?? '—';
    final leaveType = activePass['leave_type'] as String? ?? 'Day Out';
    final outpassId = shortOutpassId(activePass['id']);
    final token = '#OUT-$outpassId';

    final depRaw = activePass['departure_time'];
    final retRaw = activePass['return_time'];
    final depParsed = depRaw != null
        ? TimeService.parseIst(depRaw.toString())
        : null;
    final retParsed = retRaw != null
        ? TimeService.parseIst(retRaw.toString())
        : null;
    final depStr = depParsed != null
        ? _shortDateFormatter.format(depParsed)
        : '—';
    final retStr = retParsed != null
        ? _shortDateFormatter.format(retParsed)
        : '—';

    final isPending = status == 'pending';

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(22),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E2D25) : ThemeColors.mint100,
              shape: BoxShape.circle,
              border: Border.all(
                color: ThemeColors.brand700.withValues(alpha: 0.3),
                width: 1.5,
              ),
            ),
            child: Icon(
              isPending
                  ? Icons.hourglass_top_rounded
                  : Icons.lock_clock_rounded,
              size: 28,
              color: ThemeColors.brand700,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isPending ? 'Request Pending Approval' : 'Active Pass in Progress',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: ThemeColors.ink900,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Only one outpass can be active at a time per hostel policy. Complete or withdraw your current pass to request a new one.',
            style: TextStyle(
              fontSize: 13,
              color: ThemeColors.ink500,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : ThemeColors.borderCard,
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF26332C)
                            : ThemeColors.surface100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        token,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.brand700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isPending
                            ? (isDark
                                  ? const Color(0xFF332A1C)
                                  : ThemeColors.warningBg)
                            : (isDark
                                  ? const Color(0xFF1E2D25)
                                  : ThemeColors.mint100),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isPending
                                  ? ThemeColors.statusWarning
                                  : ThemeColors.brand700,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isPending ? 'Pending' : 'Approved',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isPending
                                  ? ThemeColors.statusWarning
                                  : ThemeColors.brand700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      Icons.location_on_rounded,
                      size: 14,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        destination,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      leaveType,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ThemeColors.ink500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: ThemeColors.ink500,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$depStr ➔ $retStr',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ThemeColors.ink500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          BouncingButton(
            onTap: widget.onViewActivePass,
            child: Container(
              width: double.infinity,
              height: 48,
              decoration: BoxDecoration(
                color: ThemeColors.brand700,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: ThemeColors.brand700.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.badge_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'View Active Gate Pass',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isPending) ...[
            const SizedBox(height: 12),
            MotionPress(
              child: TextButton.icon(
                onPressed: _isLoading || !widget.enabled
                    ? null
                    : () => _confirmWithdrawPass(activePass['id'].toString()),
                icon: Icon(
                  Icons.cancel_outlined,
                  size: 16,
                  color: ThemeColors.statusDanger,
                ),
                label: Text(
                  'Cancel & Withdraw Request',
                  style: TextStyle(
                    color: ThemeColors.statusDanger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeColors.isDark;

    // Guard: If student already has an active pass, show blocked state card
    if (widget.activePass != null) {
      return Column(
        children: [
          if (_isLoading)
            const MotionProgress(child: LinearProgressIndicator()),
          _buildActivePassBlockedState(isDark, widget.activePass!),
        ],
      );
    }

    final studentName =
        widget.profile?['name'] as String? ?? 'Resident Student';
    final roomNo = widget.profile?['room_no'] as String? ?? '—';
    final destinationText = _destinationController.text.trim();
    final durationStr = _calculateDuration();
    final isDurationValid = durationStr != 'Invalid';

    return AbsorbPointer(
      absorbing: _isLoading || !widget.enabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Main Form Card
          FrostedGlassCard(
            useBlur: false,
            padding: const EdgeInsets.all(18),
            borderRadius: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Section Title: Leave Type
                _buildSectionTitle(
                  icon: Icons.category_rounded,
                  title: 'Select Leave Type',
                  badge: _leaveType,
                ),
                const SizedBox(height: 12),

                // Leave Type Visual Grid / Cards
                _buildLeaveTypeSelector(isDark),
                const SizedBox(height: 22),

                // Section Title: Destination
                _buildSectionTitle(
                  icon: Icons.location_on_rounded,
                  title: 'Destination',
                  badge: destinationText.isNotEmpty ? 'Set' : null,
                ),
                const SizedBox(height: 10),

                // Destination Input Field
                _buildDestinationField(isDark),
                const SizedBox(height: 10),

                // Quick Destination Chips
                _buildQuickDestinationChips(isDark),
                const SizedBox(height: 22),

                // Section Title: Travel Schedule
                _buildSectionTitle(
                  icon: Icons.calendar_month_rounded,
                  title: 'Travel Schedule',
                  badge: isDurationValid ? null : 'Check Time',
                  badgeColor: ThemeColors.statusDanger,
                ),
                const SizedBox(height: 12),

                // Unified Travel Itinerary Box
                _buildItineraryCard(isDark, durationStr, isDurationValid),
                const SizedBox(height: 10),

                // Quick Preset Timing Buttons
                _buildTimingPresets(isDark),
                const SizedBox(height: 22),

                // Section Title: Purpose (Optional)
                _buildSectionTitle(
                  icon: Icons.edit_note_rounded,
                  title: 'Purpose / Notes',
                  badge: 'Optional',
                ),
                const SizedBox(height: 10),

                // Purpose Field
                _buildPurposeField(isDark),
                const SizedBox(height: 10),

                // Quick Purpose Tags
                _buildQuickPurposeTags(isDark),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 2. Live Gate Pass Ticket Preview
          MotionEntrance(
            index: 2,
            child: _buildLiveTicketPreview(
              isDark,
              studentName,
              roomNo,
              destinationText,
            ),
          ),

          const SizedBox(height: 20),

          // 3. Submit Request Button
          MotionEntrance(
            index: 3,
            child: _buildSubmitButton(isDark, destinationText),
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSectionTitle({
    required IconData icon,
    required String title,
    String? badge,
    Color? badgeColor,
  }) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 8,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ThemeColors.brand700),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
            ),
          ],
        ),
        if (badge != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: (badgeColor ?? ThemeColors.brand700).withValues(
                alpha: 0.12,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: badgeColor ?? ThemeColors.brand700,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLeaveTypeSelector(bool isDark) {
    return Column(
      children: _leaveTypes.map((meta) {
        final isSelected = _leaveType == meta.title;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: BouncingButton(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _applySmartDefaults(meta.title));
            },
            child: AnimatedContainer(
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.enter,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isSelected
                    ? (isDark
                          ? meta.color.withValues(alpha: 0.18)
                          : meta.color.withValues(alpha: 0.1))
                    : (isDark
                          ? const Color(0xFF141C18)
                          : ThemeColors.surface50),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected
                      ? meta.color.withValues(alpha: 0.8)
                      : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : ThemeColors.borderCard),
                  width: isSelected ? 1.4 : 1.0,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: meta.color.withValues(alpha: 0.15),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  // Coordinated selection scale.
                  AnimatedScale(
                    scale: isSelected ? 1.1 : 1.0,
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.move,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: meta.color.withValues(
                          alpha: isSelected ? 0.25 : 0.12,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(meta.icon, size: 18, color: meta.color),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Title & Subtitle
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          meta.title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.w600,
                            color: isSelected
                                ? ThemeColors.ink900
                                : ThemeColors.ink700,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          meta.subtitle,
                          style: TextStyle(
                            fontSize: 11,
                            color: isSelected ? meta.color : ThemeColors.ink500,
                            fontWeight: isSelected
                                ? FontWeight.w500
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Radio Check Indicator
                  AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.enter,
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: isSelected ? meta.color : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected ? meta.color : ThemeColors.ink300,
                        width: isSelected ? 2 : 1.5,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 12, color: Colors.white)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDestinationField(bool isDark) {
    return TextField(
      controller: _destinationController,
      enabled: !_isLoading && widget.enabled,
      style: TextStyle(color: ThemeColors.ink900, fontSize: 14),
      decoration: InputDecoration(
        hintText: 'e.g. Phoenix Marketcity, Home, Apollo Hospital...',
        hintStyle: TextStyle(color: ThemeColors.ink300, fontSize: 13),
        prefixIcon: Icon(
          Icons.pin_drop_rounded,
          color: ThemeColors.brand700,
          size: 20,
        ),
        suffixIcon: _destinationController.text.isNotEmpty
            ? MotionPress(
                child: IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  color: ThemeColors.ink500,
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    if (!mounted) return;
                    _destinationController.clear();
                  },
                ),
              )
            : null,
        filled: true,
        fillColor: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ThemeColors.brand700, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildQuickDestinationChips(bool isDark) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: _quickDestinations.map((dest) {
          final isCurrent =
              _destinationController.text.trim().toLowerCase() ==
              dest['name'].toString().toLowerCase();
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: BouncingButton(
              onTap: () {
                HapticFeedback.selectionClick();
                _destinationController.text = dest['name'] as String;
              },
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.micro),
                curve: AppMotion.enter,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? ThemeColors.brand700
                      : (isDark
                            ? const Color(0xFF1A2420)
                            : ThemeColors.surface100),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCurrent
                        ? ThemeColors.brand700
                        : (isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : ThemeColors.borderCard),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      dest['icon'] as IconData,
                      size: 13,
                      color: isCurrent ? Colors.white : ThemeColors.brand700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      dest['name'] as String,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isCurrent ? Colors.white : ThemeColors.ink700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildItineraryCard(
    bool isDark,
    String durationStr,
    bool isDurationValid,
  ) {
    final depDateStr = _departureDate != null
        ? _shortDateFormatter.format(_departureDate!)
        : 'Select Date';
    final depTimeStr = _formatTimeOfDay(_departureTime);
    final retDateStr = _returnDate != null
        ? _shortDateFormatter.format(_returnDate!)
        : 'Select Date';
    final retTimeStr = _formatTimeOfDay(_returnTime);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDurationValid
              ? (isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : ThemeColors.borderCard)
              : ThemeColors.statusDanger.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. DEPARTURE STEP
          _buildTimelineStep(
            isDark: isDark,
            stepName: 'Departure',
            sublabel: 'Exit Gate',
            icon: Icons.flight_takeoff_rounded,
            iconColor: ThemeColors.brand700,
            dateStr: depDateStr,
            timeStr: depTimeStr,
            onDateTap: () => _pickDate(isDeparture: true),
            onTimeTap: () => _pickTime(isDeparture: true),
          ),

          // Divider between Departure and Return
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              thickness: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : ThemeColors.borderCard,
            ),
          ),

          // 2. RETURN STEP
          _buildTimelineStep(
            isDark: isDark,
            stepName: 'Return Curfew',
            sublabel: 'Hostel Entry',
            icon: Icons.flight_land_rounded,
            iconColor: const Color(0xFFF59E0B),
            dateStr: retDateStr,
            timeStr: retTimeStr,
            onDateTap: () => _pickDate(isDeparture: false),
            onTimeTap: () => _pickTime(isDeparture: false),
          ),

          const SizedBox(height: 12),

          // 3. TRIP DURATION SUMMARY FOOTER
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
            decoration: BoxDecoration(
              color: isDurationValid
                  ? (isDark
                        ? const Color(0xFF1B2820)
                        : ThemeColors.mint100.withValues(alpha: 0.6))
                  : ThemeColors.statusDanger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDurationValid
                    ? (isDark
                          ? const Color(0xFF81C784).withValues(alpha: 0.25)
                          : ThemeColors.brand700.withValues(alpha: 0.2))
                    : ThemeColors.statusDanger.withValues(alpha: 0.3),
                width: 1,
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isDurationValid
                          ? Icons.timelapse_rounded
                          : Icons.warning_amber_rounded,
                      size: 15,
                      color: isDurationValid
                          ? (isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                          : ThemeColors.statusDanger,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Trip Duration',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFFB0C4B8)
                              : ThemeColors.ink500,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDurationValid
                        ? (isDark
                              ? const Color(0xFF263D30)
                              : ThemeColors.brand700.withValues(alpha: 0.12))
                        : ThemeColors.statusDanger.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isDurationValid
                        ? durationStr
                        : 'Return must be after departure',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: isDurationValid
                          ? (isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                          : ThemeColors.statusDanger,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineStep({
    required bool isDark,
    required String stepName,
    required String sublabel,
    required IconData icon,
    required Color iconColor,
    required String dateStr,
    required String timeStr,
    required VoidCallback onDateTap,
    required VoidCallback onTimeTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header Row: Icon + Step Name + Subtitle Badge
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: isDark ? 0.2 : 0.12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: iconColor.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                stepName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E2822)
                      : ThemeColors.surface100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sublabel,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: ThemeColors.ink500,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Date & Time Buttons Row
        Row(
          children: [
            // Date Picker Button (Flex 3)
            Expanded(
              flex: 3,
              child: BouncingButton(
                onTap: onDateTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1C2721) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : ThemeColors.borderCard,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_rounded,
                        size: 13,
                        color: iconColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          dateStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Time Picker Button (Flex 2)
            Expanded(
              flex: 2,
              child: BouncingButton(
                onTap: onTimeTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1C2721) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : ThemeColors.borderCard,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.access_time_rounded,
                        size: 13,
                        color: iconColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          timeStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimingPresets(bool isDark) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _buildPresetChip('⚡ Today 9 PM', () {
            final now = TimeService.now();
            // Round up to the next 15-minute slot (rolls the hour over correctly).
            final extra = (15 - now.minute % 15) % 15;
            final start = DateTime.utc(
              now.year,
              now.month,
              now.day,
              now.hour,
              now.minute,
            ).add(Duration(minutes: extra));
            setState(() {
              _departureDate = DateTime(start.year, start.month, start.day);
              _departureTime = TimeOfDay(
                hour: start.hour,
                minute: start.minute,
              );
              _returnDate = _departureDate;
              _returnTime = const TimeOfDay(hour: 21, minute: 0);
            });
          }),
          const SizedBox(width: 6),
          _buildPresetChip('🌙 Overnight', () {
            final now = TimeService.now();
            setState(() {
              _departureDate = DateTime(now.year, now.month, now.day);
              if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
                _departureDate = _departureDate!.add(const Duration(days: 1));
              }
              _departureTime = const TimeOfDay(hour: 18, minute: 30);
              _returnDate = _departureDate!.add(const Duration(days: 1));
              _returnTime = const TimeOfDay(hour: 8, minute: 0);
            });
          }),
          const SizedBox(width: 6),
          _buildPresetChip('🗓️ Weekend Trip', () {
            final now = TimeService.now();
            int daysUntilSat = (DateTime.saturday - now.weekday) % 7;
            if (daysUntilSat == 0 && now.hour >= 9) {
              daysUntilSat = 7;
            }
            final sat = now.add(Duration(days: daysUntilSat));
            final sun = sat.add(const Duration(days: 1));
            setState(() {
              _departureDate = DateTime(sat.year, sat.month, sat.day);
              _departureTime = const TimeOfDay(hour: 9, minute: 0);
              _returnDate = DateTime(sun.year, sun.month, sun.day);
              _returnTime = const TimeOfDay(hour: 20, minute: 30);
            });
          }),
        ],
      ),
    );
  }

  Widget _buildPresetChip(String label, VoidCallback onTap) {
    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: ThemeColors.isDark
              ? const Color(0xFF1A2420)
              : ThemeColors.surface100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: ThemeColors.isDark
                ? Colors.white.withValues(alpha: 0.06)
                : ThemeColors.borderCard,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: ThemeColors.ink700,
          ),
        ),
      ),
    );
  }

  Widget _buildPurposeField(bool isDark) {
    return TextField(
      controller: _purposeController,
      enabled: !_isLoading && widget.enabled,
      maxLines: 2,
      style: TextStyle(color: ThemeColors.ink900, fontSize: 13.5),
      decoration: InputDecoration(
        hintText: 'Brief explanation for warden approval (e.g. buying books, family dinner)...',
        hintStyle: TextStyle(color: ThemeColors.ink300, fontSize: 12.5),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Icon(
            Icons.edit_note_rounded,
            color: ThemeColors.brand700,
            size: 22,
          ),
        ),
        filled: true,
        fillColor: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ThemeColors.brand700, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildQuickPurposeTags(bool isDark) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: _quickPurposes.map((p) {
        final isCurrent = _purposeController.text.trim() == p;
        return BouncingButton(
          onTap: () {
            HapticFeedback.selectionClick();
            _purposeController.text = p;
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: isCurrent
                  ? ThemeColors.brand700
                  : (isDark ? const Color(0xFF1A2420) : ThemeColors.surface100),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isCurrent
                    ? ThemeColors.brand700
                    : (isDark
                          ? Colors.white.withValues(alpha: 0.06)
                          : ThemeColors.borderCard),
              ),
            ),
            child: Text(
              p,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isCurrent ? Colors.white : ThemeColors.ink700,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLiveTicketPreview(
    bool isDark,
    String name,
    String roomNo,
    String destination,
  ) {
    final depDateStr = _departureDate != null
        ? _shortDateFormatter.format(_departureDate!)
        : '—';
    final depTimeStr = _formatTimeOfDay(_departureTime);
    final retDateStr = _returnDate != null
        ? _shortDateFormatter.format(_returnDate!)
        : '—';
    final retTimeStr = _formatTimeOfDay(_returnTime);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : ThemeColors.borderCard,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          // Banner Top
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1C2721) : const Color(0xFF3A655B),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(15),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.confirmation_number_outlined,
                      color: Colors.white,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'GATE PASS PREVIEW • DRAFT',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _leaveType.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Ticket Body
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        Text(
                          'Room $roomNo • Hostelite',
                          style: TextStyle(
                            fontSize: 11,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF332A1C)
                            : ThemeColors.warningBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: ThemeColors.statusWarning.withValues(
                            alpha: 0.3,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: ThemeColors.statusWarning,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Draft / Pending',
                              style: TextStyle(
                                color: ThemeColors.statusWarning,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Route Row
                Row(
                  children: [
                    Icon(
                      Icons.radio_button_checked,
                      size: 13,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Hostel Gate',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ThemeColors.ink700,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: CustomPaint(painter: _dashedPainter),
                      ),
                    ),
                    const Icon(
                      Icons.location_on,
                      size: 13,
                      color: Color(0xFFEF4444),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        destination.isEmpty ? 'Your Destination' : destination,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: destination.isEmpty
                              ? ThemeColors.ink300
                              : ThemeColors.ink900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Timings Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Out: $depDateStr • $depTimeStr',
                        style: TextStyle(
                          fontSize: 11,
                          color: ThemeColors.ink500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'In: $retDateStr • $retTimeStr',
                        style: TextStyle(
                          fontSize: 11,
                          color: ThemeColors.tertiary,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Perforated Divider
          Row(
            children: [
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: ThemeColors.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(10),
                  ),
                ),
              ),
              Expanded(child: CustomPaint(painter: _dashedPainter)),
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: ThemeColors.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(10),
                  ),
                ),
              ),
            ],
          ),

          // Ticket Footer
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'TOKEN: #OUT-DRAFT',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: ThemeColors.ink500,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Verified by Security on Gate Exit',
                  style: TextStyle(fontSize: 10, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmitButton(bool isDark, String destination) {
    return BouncingButton(
      onTap: _isLoading || !widget.enabled ? null : _submitOutpass,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [const Color(0xFF4CAF50), const Color(0xFF2E7D32)]
                : [ThemeColors.brand700, const Color(0xFF235547)],
          ),
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: (isDark ? const Color(0xFF4CAF50) : ThemeColors.brand700)
                  .withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          child: _isLoading
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: MotionProgress(
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.2,
                    ),
                  ),
                )
              : const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.send_rounded, color: Colors.white, size: 19),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Submit Outpass Request',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
