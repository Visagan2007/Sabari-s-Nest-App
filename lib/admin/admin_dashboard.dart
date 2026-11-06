import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../shared/lazy_indexed_stack.dart';
import '../shared/adaptive_navigation_scaffold.dart';
import '../shared/liquid_glass_navigation_bar.dart';
import '../core/motion.dart';
import '../core/app_theme.dart';
import '../shared/admin_actions_bus.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/app_error_handler.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';
import '../shared/app_failure.dart';
import '../student/payments/payments_models.dart';
import '../features/mess_management_screen.dart';
import '../features/student_outpass_screen.dart';
import '../student/student_profile_screen.dart';
import 'admin_tickets_screen.dart';
import 'manage_users_screen.dart';
import 'admin_approvals_screen.dart';
import 'rent_ledger_screen.dart' as rent;
import 'room_matrix_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen>
    with WidgetsBindingObserver {
  final _supabase = Supabase.instance.client;
  int _occupiedBeds = 0;
  final int _totalBeds = 44;
  String _adminName = 'Admin';
  int _totalDiners = 0;
  int _optedOutDiners = 0;
  int _pendingOutpasses = 0;
  final _profileState = LoadStateController();
  final _occupancyState = LoadStateController();
  final _dinersState = LoadStateController();
  final _collectionsState = LoadStateController();
  final _outpassesState = LoadStateController();
  late final _occupancyRefresh = RefreshCoordinator(_fetchOccupancy);
  late final _dinersRefresh = RefreshCoordinator(_fetchDiners);
  late final _collectionsRefresh = RefreshCoordinator(_fetchCollections);
  late final _outpassesRefresh = RefreshCoordinator(_fetchPendingOutpasses);
  int _pendingApprovals = 0;
  late final _approvalsRefresh = RefreshCoordinator(_fetchPendingApprovals);

  StreamSubscription<AdminAction>? _adminSub;
  RealtimeChannel? _messChannel;
  RealtimeChannel? _outpassChannel;
  RealtimeChannel? _profilesChannel;
  RealtimeChannel? _rentChannel;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    // M4 Fix: Fire independent queries concurrently instead of sequentially
    _refreshDashboard();
    _setupAdminChannel();
  }

  void _setupAdminChannel() {
    _adminSub = AdminActionsBus.instance.on('rent_updated').listen((_) {
      if (mounted) {
        _collectionsRefresh.schedule();
      }
    });

    _messChannel = _supabase
        .channel('admin_dashboard:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (payload) {
            if (mounted) {
              _dinersRefresh.schedule();
            }
          },
        )
        .subscribe();

    _outpassChannel = _supabase
        .channel('admin_dashboard:outpasses')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'outpasses',
          callback: (payload) {
            if (mounted) {
              _outpassesRefresh.schedule();
            }
          },
        )
        .subscribe();

    _profilesChannel = _supabase
        .channel('admin_dashboard:profiles')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            if (mounted) {
              _occupancyRefresh.schedule();
              _dinersRefresh.schedule();
              _approvalsRefresh.schedule();
            }
          },
        )
        .subscribe();

    _rentChannel = _supabase
        .channel('admin_dashboard:rent_ledger')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          callback: (payload) {
            if (mounted) {
              _collectionsRefresh.schedule();
            }
          },
        )
        .subscribe();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final refresh in [
      _occupancyRefresh,
      _dinersRefresh,
      _collectionsRefresh,
      _outpassesRefresh,
      _approvalsRefresh,
    ]) {
      refresh.bindTo(context);
      refresh.setActive(_currentIndex == 0);
    }
  }

  void _selectTab(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    for (final refresh in [
      _occupancyRefresh,
      _dinersRefresh,
      _collectionsRefresh,
      _outpassesRefresh,
      _approvalsRefresh,
    ]) {
      refresh.setActive(index == 0);
    }
  }

  @override
  void dispose() {
    _profileState.dispose();
    _occupancyState.dispose();
    _dinersState.dispose();
    _collectionsState.dispose();
    _outpassesState.dispose();
    _occupancyRefresh.dispose();
    _dinersRefresh.dispose();
    _collectionsRefresh.dispose();
    _outpassesRefresh.dispose();
    _approvalsRefresh.dispose();
    _adminSub?.cancel();
    if (_messChannel != null) {
      _supabase.removeChannel(_messChannel!);
    }
    if (_outpassChannel != null) {
      _supabase.removeChannel(_outpassChannel!);
    }
    if (_profilesChannel != null) {
      _supabase.removeChannel(_profilesChannel!);
    }
    if (_rentChannel != null) {
      _supabase.removeChannel(_rentChannel!);
    }
    super.dispose();
  }

  Future<void> _refreshDashboard() async {
    await Future.wait<void>([
      _fetchProfile(),
      _occupancyRefresh.refresh(),
      _collectionsRefresh.refresh(),
      _dinersRefresh.refresh(),
      _outpassesRefresh.refresh(),
      _approvalsRefresh.refresh(),
    ]);
  }

  Future<void> _fetchPendingApprovals() async {
    if (!mounted) return;
    try {
      final countRes = await _supabase
          .from('profiles')
          .count(CountOption.exact)
          .inFilter('role', ['student', 'professional'])
          .eq('is_approved', false)
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() {
          _pendingApprovals = countRes;
        });
      }
    } catch (e) {
      reportAppError(e, source: 'Admin pending approvals');
    }
  }

  Future<void> _fetchProfile() async {
    if (!mounted) return;
    _profileState.begin();
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _profileState.fail(const AppSessionExpiredException());
      return;
    }
    try {
      final res = await _supabase
          .from('profiles')
          .select('name')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      if (res == null) throw const AppPermissionDeniedException();
      setState(() {
        final name = res['name']?.toString().trim() ?? '';
        _adminName = name.isEmpty ? 'Admin' : name.split(' ').first;
      });
      _profileState.succeed();
    } catch (e) {
      if (mounted) _profileState.fail(e);
    }
  }

  void _returnHome() {
    if (!mounted || _currentIndex == 0) return;
    _selectTab(0);
  }

  /// Optimization 1: Uses a server-side count-only query instead of fetching all profile
  /// rows and measuring the list length. This avoids downloading unnecessary data.
  Future<void> _fetchOccupancy() async {
    if (!mounted) return;
    _occupancyState.begin();
    try {
      // M5 Fix: Use Supabase server-side count instead of downloading all IDs
      final countRes = await _supabase
          .from('profiles')
          .count(CountOption.exact)
          .inFilter('role', ['student', 'professional'])
          .not('room_no', 'is', null)
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() {
          _occupiedBeds = countRes;
        });
        _occupancyState.succeed();
      }
    } catch (e) {
      reportAppError(e, source: 'Admin occupancy');
      if (mounted) _occupancyState.fail(e);
    }
  }

  Future<void> _fetchDiners() async {
    if (!mounted) return;
    _dinersState.begin();
    try {
      final todayStr = DateFormat('yyyy-MM-dd').format(TimeService.now());
      // The resident count and today's opt-ins are independent reads; issue
      // them together to reduce dashboard refresh latency by one round trip.
      final results = await Future.wait<Object>([
        _supabase.from('profiles').count(CountOption.exact).inFilter('role', [
          'student',
          'professional',
        ]),
        _supabase
            .from('mess_opt_ins')
            .select('resident_id')
            .eq('opt_in_date', todayStr),
      ]).timeout(const Duration(seconds: 15));
      final totalResidents = results[0] as int;
      final optInsRes = results[1] as List;

      final Set<String> dinerIds = {};
      for (final row in optInsRes) {
        final residentId = (row as Map)['resident_id']?.toString();
        if (residentId != null) dinerIds.add(residentId);
      }

      final dinersCount = dinerIds.length;
      final optedOutCount = totalResidents > dinersCount
          ? totalResidents - dinersCount
          : 0;

      if (mounted) {
        setState(() {
          _totalDiners = dinersCount;
          _optedOutDiners = optedOutCount;
        });
        _dinersState.succeed();
      }
    } catch (e) {
      reportAppError(e, source: 'Admin diners');
      if (mounted) _dinersState.fail(e);
    }
  }

  Future<void> _fetchPendingOutpasses() async {
    if (!mounted) return;
    _outpassesState.begin();
    try {
      final countRes = await _supabase
          .from('outpasses')
          .count(CountOption.exact)
          .inFilter('status', ['pending', 'Pending'])
          .gt('return_time', TimeService.nowUtc().toIso8601String())
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() {
          _pendingOutpasses = countRes;
        });
        _outpassesState.succeed();
      }
    } catch (e) {
      reportAppError(e, source: 'Admin pending outpasses');
      if (mounted) _outpassesState.fail(e);
    }
  }

  num _collectedAmount = 0;
  num _pendingAmount = 0;

  /// Optimization 1: Select only the two columns needed for the calculation
  /// instead of fetching all columns from the rent_ledger table.
  Future<void> _fetchCollections() async {
    if (!mounted) return;
    _collectionsState.begin();
    try {
      final currentMonthStr = DateFormat('MMMM yyyy').format(TimeService.now());
      final res = await _supabase
          .from('rent_ledger')
          .select('amount_due, amount_paid, status')
          .eq('month_year', currentMonthStr)
          .timeout(const Duration(seconds: 15));

      num collected = 0;
      num pending = 0;
      for (final invoice in res) {
        final inv = RentInvoice.fromJson(invoice);
        collected += inv.settled;
        pending += inv.outstanding;
      }

      if (mounted) {
        setState(() {
          _collectedAmount = collected;
          _pendingAmount = pending;
        });
        _collectionsState.succeed();
      }
    } catch (e) {
      reportAppError(e, source: 'Admin collections');
      if (mounted) _collectionsState.fail(e);
    }
  }

  String _formatAmount(num amount) {
    if (amount >= 100000) {
      return '\u20B9${(amount / 100000).toStringAsFixed(2)}L'.replaceAll(
        '.00L',
        'L',
      );
    } else if (amount >= 1000) {
      return '\u20B9${(amount / 1000).toStringAsFixed(1)}k'.replaceAll(
        '.0k',
        'k',
      );
    }
    return '\u20B9$amount';
  }

  @override
  Widget build(BuildContext context) {
    final int vacantBeds = (_totalBeds - _occupiedBeds).clamp(0, _totalBeds);
    final now = TimeService.now();
    final hour = now.hour;
    String greeting;
    String partOfDay;
    if (hour < 12) {
      greeting = 'Good morning';
      partOfDay = 'morning';
    } else if (hour < 17) {
      greeting = 'Good afternoon';
      partOfDay = 'afternoon';
    } else {
      greeting = 'Good evening';
      partOfDay = 'evening';
    }

    return ValueListenableBuilder<bool>(
      valueListenable: isBlackAndWhiteTheme,
      builder: (context, isBw, child) {
        // UI Colors matching the Student Dashboard ThemeColors exactly for Dark Mode,
        // and using standard AppColors for Light Mode.
        final Color cardColor = ThemeColors.isDark
            ? const Color(0xFF1B2520)
            : ThemeColors.cardColor;
        final Color brandColor = ThemeColors.brand700;
        final Color ink900 = ThemeColors.ink900;
        final Color ink500 = ThemeColors.ink500;
        final Color ink700 = ThemeColors.ink700;
        final Color statusDanger = ThemeColors.statusDanger;
        final Color accentYellow = ThemeColors.statusWarning;

        final Color actionTileBg = ThemeColors.mint100;
        final Color actionTileIconColor = ThemeColors.brand700;

        String pageTitle;
        IconData pageIcon;
        switch (_currentIndex) {
          case 1:
            pageTitle = 'Room Matrix';
            pageIcon = Icons.grid_view;
            break;
          case 2:
            pageTitle = 'Rent Ledger';
            pageIcon = Icons.account_balance_wallet;
            break;
          case 3:
            pageTitle = 'Tickets';
            pageIcon = Icons.confirmation_number;
            break;
          case 4:
            pageTitle = 'Outpass';
            pageIcon = Icons.badge;
            break;
          case 0:
          default:
            pageTitle = 'Dashboard';
            pageIcon = Icons.dashboard;
        }

        return PopScope(
          canPop: _currentIndex == 0,
          onPopInvokedWithResult: (bool didPop, dynamic result) {
            if (!didPop) _returnHome();
          },
          child: AdaptiveNavigationScaffold(
            backgroundColor: ThemeColors.surface,
            extendBody: true,
            appBar: AppBar(
              toolbarHeight:
                  (MediaQuery.textScalerOf(context).scale(30) * 1.2 + 8).clamp(
                    kToolbarHeight,
                    double.infinity,
                  ),
              backgroundColor: ThemeColors.surface0,
              elevation: 1,
              shadowColor: Colors.black.withValues(alpha: 0.2),
              title: MotionEntrance(
                child: Row(
                  children: [
                    Icon(pageIcon, color: brandColor),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Sabari's Nest Admin",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: brandColor,
                            ),
                          ),
                          Text(
                            pageTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: ink900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                MotionEntrance(
                  index: 1,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16.0, left: 4.0),
                    child: BouncingButton(
                      onTap: () {
                        Navigator.push(
                          context,
                          MotionPageRoute(
                            builder: (context) => const StudentProfileScreen(),
                          ),
                        ).then((_) => _returnHome());
                      },
                      child: CircleAvatar(
                        backgroundColor: brandColor.withValues(alpha: 0.2),
                        radius: 16,
                        child: Icon(Icons.person, color: brandColor, size: 20),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            body: LazyIndexedStack(
              index: _currentIndex,
              children: [
                RefreshIndicator(
                  onRefresh: _refreshDashboard,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20.0,
                      vertical: 16.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListenableBuilder(
                          listenable: _profileState,
                          builder: (context, child) =>
                              !_profileState.hasLoaded &&
                                  _profileState.error != null
                              ? AppFailureView(
                                  error: _profileState.error!,
                                  onRetry: _fetchProfile,
                                  fallback: 'Could not load the admin profile.',
                                )
                              : const SizedBox.shrink(),
                        ),
                        GroupedLoadStateBanner(
                          states: [
                            _profileState,
                            _occupancyState,
                            _collectionsState,
                            _dinersState,
                            _outpassesState,
                          ],
                          onRetry: _refreshDashboard,
                          errorFallback: 'Could not refresh the dashboard.',
                        ),
                        // SANCTUARY LIVE indicator
                        MotionEntrance(
                          index: 0,
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: brandColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  "SANCTUARY LIVE",
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: brandColor,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        MotionEntrance(
                          index: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ListenableBuilder(
                                listenable: _profileState,
                                builder: (context, _) => Text(
                                  _profileState.hasLoaded
                                      ? '$greeting, $_adminName \u{1F44B}'
                                      : greeting,
                                  style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.bold,
                                    color: ink900,
                                    letterSpacing: -0.5,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                "Here is your serene $partOfDay briefing at Sabari's Nest.",
                                style: TextStyle(fontSize: 14, color: ink500),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Stats Grid
                        MotionEntrance(
                          index: 2,
                          child: Padding(
                            padding: EdgeInsets.zero,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: BouncingButton(
                                    onTap: () {
                                      _selectTab(1);
                                    },
                                    child: _trackedStatCard(
                                      state: _occupancyState,
                                      onRetry: _occupancyRefresh.refresh,
                                      cardColor: cardColor,
                                      child: _buildNewStatCard(
                                        title: 'Occupancy',
                                        mainValue: '$_occupiedBeds',
                                        suffixValue: '/$_totalBeds',
                                        subValue:
                                            '$vacantBeds ${vacantBeds == 1 ? 'bed' : 'beds'} available',
                                        icon: Icons.bed,
                                        iconColor: brandColor,
                                        dotColor: brandColor,
                                        cardColor: cardColor,
                                        ink900: ink900,
                                        ink500: ink500,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: BouncingButton(
                                    onTap: () {
                                      _selectTab(2);
                                    },
                                    child: _trackedStatCard(
                                      state: _collectionsState,
                                      onRetry: _collectionsRefresh.refresh,
                                      cardColor: cardColor,
                                      child: _buildNewStatCard(
                                        title: 'Collected',
                                        mainValue: _formatAmount(
                                          _collectedAmount,
                                        ),
                                        suffixValue: '',
                                        subValue:
                                            '${_formatAmount(_pendingAmount)} pending',
                                        icon: Icons
                                            .account_balance_wallet_rounded,
                                        iconColor: statusDanger,
                                        dotColor: statusDanger,
                                        cardColor: cardColor,
                                        ink900: ink900,
                                        ink500: ink500,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        MotionEntrance(
                          index: 3,
                          child: Padding(
                            padding: EdgeInsets.zero,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: BouncingButton(
                                    onTap: () {
                                      _selectTab(4);
                                    },
                                    child: _trackedStatCard(
                                      state: _outpassesState,
                                      onRetry: _outpassesRefresh.refresh,
                                      cardColor: cardColor,
                                      child: _buildNewStatCard(
                                        title: 'Outpasses',
                                        mainValue: _pendingOutpasses.toString(),
                                        suffixValue: '',
                                        subValue: 'Pending approval',
                                        icon: Icons.assignment_ind_rounded,
                                        iconColor: accentYellow,
                                        dotColor: accentYellow,
                                        cardColor: cardColor,
                                        ink900: ink900,
                                        ink500: ink500,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: BouncingButton(
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MotionPageRoute(
                                          builder: (context) =>
                                              const MessManagementScreen(),
                                        ),
                                      );
                                    },
                                    child: _trackedStatCard(
                                      state: _dinersState,
                                      onRetry: _dinersRefresh.refresh,
                                      cardColor: cardColor,
                                      child: _buildNewStatCard(
                                        title: 'Diners',
                                        mainValue: '$_totalDiners',
                                        suffixValue: '',
                                        subValue: '$_optedOutDiners opted out',
                                        icon: Icons.restaurant,
                                        iconColor: ink500,
                                        dotColor: ink500,
                                        cardColor: cardColor,
                                        ink900: ink900,
                                        ink500: ink500,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        MotionEntrance(
                          index: 4,
                          child: _buildActionTile(
                            title: 'Residents',
                            subtitle: 'Delete Old Residents',
                            icon: Icons.people_alt_rounded,
                            bgColor: actionTileBg,
                            iconColor: actionTileIconColor,
                            cardColor: cardColor,
                            ink900: ink900,
                            ink500: ink500,
                            ink300: ink700,
                            onTap: () => Navigator.push(
                              context,
                              MotionPageRoute(
                                builder: (_) => const ManageUsersScreen(),
                              ),
                            ),
                          ),
                        ),
                        MotionEntrance(
                          index: 5,
                          child: _buildActionTile(
                            title: 'Resident Approvals',
                            subtitle: _pendingApprovals > 0
                                ? '$_pendingApprovals pending verification'
                                : 'Approve new signups',
                            icon: Icons.how_to_reg_rounded,
                            bgColor: actionTileBg,
                            iconColor: actionTileIconColor,
                            cardColor: cardColor,
                            ink900: ink900,
                            ink500: ink500,
                            ink300: ink700,
                            badgeCount: _pendingApprovals,
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MotionPageRoute(
                                  builder: (_) => const AdminApprovalsScreen(),
                                ),
                              );
                              await _approvalsRefresh.refresh();
                            },
                          ),
                        ),
                        MotionEntrance(
                          index: 6,
                          child: _buildActionTile(
                            title: 'Broadcast',
                            subtitle: 'Announce to all',
                            icon: Icons.campaign_rounded,
                            bgColor: actionTileBg,
                            iconColor: actionTileIconColor,
                            cardColor: cardColor,
                            ink900: ink900,
                            ink500: ink500,
                            ink300: ink700,
                            onTap: () {},
                          ),
                        ),
                        const SizedBox(height: 100), // Space for bottom nav
                      ],
                    ),
                  ),
                ),
                const RoomMatrixScreen(),
                const rent.RentLedgerScreen(),
                AdminTicketsScreen(onReturnHome: _returnHome),
                const StudentOutpassScreen(),
              ],
            ),
            currentIndex: _currentIndex,
            onDestinationSelected: _selectTab,
            destinations: const [
              LiquidGlassDestination(
                icon: CupertinoIcons.house,
                selectedIcon: CupertinoIcons.house_fill,
                label: 'Home',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.bed_double,
                selectedIcon: CupertinoIcons.bed_double_fill,
                label: 'Rooms',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.doc_text,
                selectedIcon: CupertinoIcons.doc_text_fill,
                label: 'Ledger',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.ticket,
                selectedIcon: CupertinoIcons.ticket_fill,
                label: 'Tickets',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.person_crop_rectangle,
                selectedIcon: CupertinoIcons.person_crop_rectangle_fill,
                label: 'Outpass',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _trackedStatCard({
    required LoadStateController state,
    required Future<void> Function() onRetry,
    required Color cardColor,
    required Widget child,
  }) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      if (state.hasLoaded) {
        return MotionSwitcher(
          retainOutgoing: false,
          child: KeyedSubtree(
            key: const ValueKey('briefing-content'),
            child: child,
          ),
        );
      }
      if (state.error != null) {
        return MotionSwitcher(
          retainOutgoing: false,
          child: AppFailureView(
            key: const ValueKey('briefing-error'),
            error: state.error!,
            onRetry: onRetry,
            fallback: 'Could not load this briefing.',
          ),
        );
      }
      return MotionSwitcher(
        retainOutgoing: false,
        child: Column(
          key: const ValueKey('briefing-loading'),
          children: [
            MotionShimmer(child: _buildSkeletonCard(cardColor)),
            Text(
              state.isSlow
                  ? 'This briefing is taking longer than expected. Please wait or check your connection.'
                  : 'Loading briefing...',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    },
  );

  Widget _buildSkeletonCard(Color cardColor) {
    return Container(
      width: double.infinity,
      height: 140,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(width: 60, height: 14, color: Colors.black12),
              Container(
                width: 24,
                height: 24,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black12,
                ),
              ),
            ],
          ),
          Container(width: 80, height: 32, color: Colors.black12),
          Container(width: 100, height: 12, color: Colors.black12),
        ],
      ),
    );
  }

  Widget _buildNewStatCard({
    required String title,
    required String mainValue,
    required String suffixValue,
    required String subValue,
    required IconData icon,
    required Color iconColor,
    required Color dotColor,
    required Color cardColor,
    required Color ink900,
    required Color ink500,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink900,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MotionSwitcher(
                retainOutgoing: false,
                child: RichText(
                  key: ValueKey(mainValue + suffixValue),
                  text: TextSpan(
                    children: [
                      TextSpan(
                        text: mainValue,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: ink900,
                          height: 1.1,
                        ),
                      ),
                      if (suffixValue.isNotEmpty)
                        TextSpan(
                          text: suffixValue,
                          style: TextStyle(
                            fontSize: 18,
                            color: ink500,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      subValue,
                      style: TextStyle(
                        fontSize: 11,
                        color: dotColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color bgColor,
    required Color iconColor,
    required Color cardColor,
    required Color ink900,
    required Color ink500,
    required Color ink300,
    int? badgeCount,
    VoidCallback? onTap,
  }) {
    return BouncingButton(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12.0),
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 18.0),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ThemeColors.borderCard, width: 1.0),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ink900,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(subtitle, style: TextStyle(color: ink500, fontSize: 13)),
                ],
              ),
            ),
            if (badgeCount != null && badgeCount > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Icon(Icons.arrow_forward_rounded, size: 22, color: ink300),
          ],
        ),
      ),
    );
  }
}
