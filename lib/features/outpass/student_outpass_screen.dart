import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_theme.dart' show ThemeColors;
import '../../core/theme/motion.dart';
import '../../core/network/app_failure.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/utils/bed_number.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../../core/network/external_uri.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../core/state/load_state.dart';
import '../../shared/widgets/page_content.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/services/time_service.dart';
import 'outpass_actions.dart';
import 'outpass_format.dart';
import 'outpass_history_card.dart';
import 'outpass_painters.dart';
import 'outpass_request_form.dart';

export 'outpass_history_card.dart' show OutpassHistoryCard;
export 'outpass_painters.dart' show BarcodeCustomPainter, DashedLinePainter;
export 'outpass_request_form.dart' show NewOutpassRequestForm;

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

  static final _dashedLinePainter = DashedLinePainter();
  static final _dayMonthFormat = DateFormat('EEE, dd MMM');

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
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
        body: PageContent(
          child: LoadStateView(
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
                    backgroundColor: ThemeColors.cardColor,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: [
                        SliverToBoxAdapter(
                          child: MotionEntrance(
                            child: _buildSegmentedControl(),
                          ),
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
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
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
              opacity: 1,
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
                          style: Theme.of(context).textTheme.labelLarge!
                              .copyWith(
                                fontSize: 11,
                                fontWeight: isActive
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                                letterSpacing: -0.15,
                                color: isActive
                                    ? (isDark
                                          ? Colors.white
                                          : ThemeColors.ink900)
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
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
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
            padding: const EdgeInsets.symmetric(horizontal: 20.0),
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
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_circle_outline_rounded,
                            color: ThemeColors.onBrand,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Request New Outpass',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: ThemeColors.onBrand,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: ThemeColors.onBrand,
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
    final bedNo = normalizedBedNumber(_profile?['bed_no']?.toString() ?? '—');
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
        ? formatOutpassTime(depDateTime)
        : '—';
    final retDateStr = retDateTime != null
        ? _dayMonthFormat.format(retDateTime)
        : '—';
    final retTimeStr = retDateTime != null
        ? formatOutpassTime(retDateTime)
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
        curfewStatusColor = ThemeColors.statusInfo;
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
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            color: ThemeColors.onBrand,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Copy Token',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: ThemeColors.onBrand,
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
                  Icon(
                    Icons.phone_rounded,
                    size: 12,
                    color: ThemeColors.onBrand,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    phone,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: ThemeColors.onBrand,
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
          padding: const EdgeInsets.symmetric(horizontal: 20.0),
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
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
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
        padding: const EdgeInsets.symmetric(horizontal: 20.0),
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
