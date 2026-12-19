import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/services/time_service.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../features/mess/mess_management_screen.dart';
import '../features/notifications/notifications_sheet.dart';
import '../features/outpass/student_outpass_screen.dart';
import '../shared/glass/liquid_glass_navigation_bar.dart';
import '../shared/navigation/adaptive_navigation_scaffold.dart';
import '../shared/navigation/lazy_indexed_stack.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/bouncing_button.dart';
import 'admin_approvals_screen.dart';
import 'admin_tickets_screen.dart';
import 'dashboard/admin_dashboard_repository.dart';
import 'dashboard/admin_dashboard_widgets.dart';
import 'dashboard/admin_profile_screen.dart';
import 'manage_users_screen.dart';
import 'rent_ledger_screen.dart' as rent;
import 'room_matrix_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _supabase = Supabase.instance.client;
  late final _repository = AdminDashboardRepository(_supabase);

  int _occupiedBeds = 0;
  int _totalBeds = 0;
  int _notificationsRevision = 0;
  String _adminName = 'Admin';
  int _totalDiners = 0;
  int _optedOutDiners = 0;
  int _pendingOutpasses = 0;
  num _collectedAmount = 0;
  num _pendingAmount = 0;
  int _pendingApprovals = 0;

  final _profileState = LoadStateController();
  final _occupancyState = LoadStateController();
  final _dinersState = LoadStateController();
  final _collectionsState = LoadStateController();
  final _outpassesState = LoadStateController();
  final _approvalsState = LoadStateController();

  late final _occupancyRefresh = RefreshCoordinator(_fetchOccupancy);
  late final _dinersRefresh = RefreshCoordinator(_fetchDiners);
  late final _collectionsRefresh = RefreshCoordinator(_fetchCollections);
  late final _outpassesRefresh = RefreshCoordinator(_fetchPendingOutpasses);
  late final _approvalsRefresh = RefreshCoordinator(_fetchPendingApprovals);

  StreamSubscription<AdminAction>? _adminSub;
  RealtimeChannel? _messChannel;
  RealtimeChannel? _outpassChannel;
  RealtimeChannel? _profilesChannel;
  RealtimeChannel? _rentChannel;
  RealtimeChannel? _bedsChannel;
  int _currentIndex = 0;
  bool _openingProfile = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshDashboard());
    _setupAdminChannels();
  }

  void _subscribeWithReconnect(
    RealtimeChannel channel,
    VoidCallback onReconnect,
  ) {
    var needsResync = false;
    channel.subscribe((status, _) {
      if (!mounted) return;
      switch (status) {
        case RealtimeSubscribeStatus.subscribed:
          if (needsResync) {
            needsResync = false;
            onReconnect();
          }
        case RealtimeSubscribeStatus.channelError:
        case RealtimeSubscribeStatus.timedOut:
        case RealtimeSubscribeStatus.closed:
          needsResync = true;
      }
    });
  }

  void _setupAdminChannels() {
    _adminSub = AdminActionsBus.instance.stream.listen((action) {
      if (!mounted) return;
      switch (action.event) {
        case 'rent_updated':
          _collectionsRefresh.schedule();
        case 'room_updated':
          _occupancyRefresh.schedule();
        case 'user_approved':
        case 'user_deleted':
          _occupancyRefresh.schedule();
          _dinersRefresh.schedule();
          _approvalsRefresh.schedule();
        case AdminActionsBus.reconnectEvent:
          _occupancyRefresh.schedule();
          _dinersRefresh.schedule();
          _collectionsRefresh.schedule();
          _outpassesRefresh.schedule();
          _approvalsRefresh.schedule();
      }
    });

    _messChannel = _supabase
        .channel('admin_dashboard:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (_) {
            if (mounted) _dinersRefresh.schedule();
          },
        );
    _subscribeWithReconnect(_messChannel!, _dinersRefresh.schedule);

    _outpassChannel = _supabase
        .channel('admin_dashboard:outpasses')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'outpasses',
          callback: (_) {
            if (mounted) _outpassesRefresh.schedule();
          },
        );
    _subscribeWithReconnect(_outpassChannel!, _outpassesRefresh.schedule);

    _profilesChannel = _supabase
        .channel('admin_dashboard:profiles')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (mounted) {
              _occupancyRefresh.schedule();
              _dinersRefresh.schedule();
              _approvalsRefresh.schedule();
            }
          },
        );
    _subscribeWithReconnect(_profilesChannel!, () {
      _occupancyRefresh.schedule();
      _dinersRefresh.schedule();
      _approvalsRefresh.schedule();
    });

    _rentChannel = _supabase
        .channel('admin_dashboard:rent_ledger')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          callback: (_) {
            if (mounted) _collectionsRefresh.schedule();
          },
        );
    _subscribeWithReconnect(_rentChannel!, _collectionsRefresh.schedule);

    _bedsChannel = _supabase
        .channel('admin_dashboard:beds')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'beds',
          callback: (_) {
            if (mounted) _occupancyRefresh.schedule();
          },
        );
    _subscribeWithReconnect(_bedsChannel!, _occupancyRefresh.schedule);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final refresh in _coordinators) {
      refresh.bindTo(context);
      refresh.setActive(_currentIndex == 0);
    }
  }

  List<RefreshCoordinator> get _coordinators => [
    _occupancyRefresh,
    _dinersRefresh,
    _collectionsRefresh,
    _outpassesRefresh,
    _approvalsRefresh,
  ];

  void _selectTab(int index) {
    if (index == _currentIndex) return;
    setState(() => _currentIndex = index);
    for (final refresh in _coordinators) {
      refresh.setActive(index == 0);
    }
  }

  void _removeChannel(RealtimeChannel? channel) {
    if (channel == null) return;
    unawaited(
      _supabase.removeChannel(channel).catchError((Object error, StackTrace s) {
        reportAppError(
          error,
          source: 'Admin dashboard realtime cleanup',
          stackTrace: s,
        );
        return '';
      }),
    );
  }

  @override
  void dispose() {
    _profileState.dispose();
    _occupancyState.dispose();
    _dinersState.dispose();
    _collectionsState.dispose();
    _outpassesState.dispose();
    _approvalsState.dispose();
    for (final refresh in _coordinators) {
      refresh.dispose();
    }
    unawaited(_adminSub?.cancel());
    _removeChannel(_messChannel);
    _removeChannel(_outpassChannel);
    _removeChannel(_profilesChannel);
    _removeChannel(_rentChannel);
    _removeChannel(_bedsChannel);
    super.dispose();
  }

  Future<void> _refreshDashboard() async {
    if (mounted) {
      setState(() => _notificationsRevision++);
    }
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
    _approvalsState.begin();
    try {
      final count = await _repository.fetchPendingApprovals();
      if (!mounted) return;
      setState(() => _pendingApprovals = count);
      _approvalsState.succeed();
    } catch (error) {
      reportAppError(error, source: 'Admin pending approvals');
      if (mounted) _approvalsState.fail(error);
    }
  }

  Future<void> _fetchProfile() async {
    if (!mounted) return;
    _profileState.begin();
    try {
      final firstName = await _repository.fetchAdminFirstName();
      if (!mounted) return;
      setState(() => _adminName = firstName);
      _profileState.succeed();
    } catch (error) {
      if (mounted) _profileState.fail(error);
    }
  }

  Future<void> _fetchOccupancy() async {
    if (!mounted) return;
    _occupancyState.begin();
    try {
      final data = await _repository.fetchOccupancy();
      if (!mounted) return;
      setState(() {
        _occupiedBeds = data.occupiedBeds;
        _totalBeds = data.totalBeds;
      });
      _occupancyState.succeed();
    } catch (error) {
      reportAppError(error, source: 'Admin occupancy');
      if (mounted) _occupancyState.fail(error);
    }
  }

  Future<void> _fetchDiners() async {
    if (!mounted) return;
    _dinersState.begin();
    try {
      final data = await _repository.fetchDiners();
      if (!mounted) return;
      setState(() {
        _totalDiners = data.diners;
        _optedOutDiners = data.optedOut;
      });
      _dinersState.succeed();
    } catch (error) {
      reportAppError(error, source: 'Admin diners');
      if (mounted) _dinersState.fail(error);
    }
  }

  Future<void> _fetchPendingOutpasses() async {
    if (!mounted) return;
    _outpassesState.begin();
    try {
      final count = await _repository.fetchPendingOutpasses();
      if (!mounted) return;
      setState(() => _pendingOutpasses = count);
      _outpassesState.succeed();
    } catch (error) {
      reportAppError(error, source: 'Admin pending outpasses');
      if (mounted) _outpassesState.fail(error);
    }
  }

  Future<void> _fetchCollections() async {
    if (!mounted) return;
    _collectionsState.begin();
    try {
      final data = await _repository.fetchCollections();
      if (!mounted) return;
      setState(() {
        _collectedAmount = data.collected;
        _pendingAmount = data.pending;
      });
      _collectionsState.succeed();
    } catch (error) {
      reportAppError(error, source: 'Admin collections');
      if (mounted) _collectionsState.fail(error);
    }
  }

  Future<void> _openProfile() async {
    if (_openingProfile || !mounted) return;
    _openingProfile = true;
    try {
      await Navigator.push(
        context,
        MotionPageRoute(builder: (context) => const AdminProfileScreen()),
      );
      if (mounted) unawaited(_fetchProfile());
    } finally {
      _openingProfile = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final int vacantBeds = _totalBeds > 0
        ? (_totalBeds - _occupiedBeds).clamp(0, _totalBeds)
        : 0;
    final now = TimeService.now();
    final hour = now.hour;
    final (greeting, partOfDay) = switch (hour) {
      < 12 => ('Good morning', 'morning'),
      < 17 => ('Good afternoon', 'afternoon'),
      _ => ('Good evening', 'evening'),
    };

    final (pageTitle, pageIcon) = switch (_currentIndex) {
      1 => ('Room Matrix', Icons.grid_view),
      2 => ('Rent Ledger', Icons.account_balance_wallet),
      3 => ('Tickets', Icons.confirmation_number),
      4 => ('Outpass', Icons.badge),
      _ => ('Dashboard', Icons.dashboard),
    };

    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop && _currentIndex != 0) {
          _selectTab(0);
        }
      },
      child: AdaptiveNavigationScaffold(
        backgroundColor: palette.surface,
        extendBody: true,
        appBar: AppBar(
          toolbarHeight: (MediaQuery.textScalerOf(context).scale(30) * 1.2 + 8)
              .clamp(kToolbarHeight, double.infinity),
          backgroundColor: palette.surface0,
          elevation: 1,
          shadowColor: Colors.black.withValues(alpha: 0.2),
          title: MotionEntrance(
            child: Row(
              children: [
                Icon(pageIcon, color: palette.brand700),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Sabari's Nest Admin",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: palette.brand700,
                        ),
                      ),
                      Text(
                        pageTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: palette.ink900,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            NotificationsBellButton(
              enabled: true,
              revision: _notificationsRevision,
              iconColor: palette.ink900,
            ),
            MotionEntrance(
              index: 1,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 16, start: 4),
                child: Tooltip(
                  message: 'Profile & Settings',
                  child: BouncingButton(
                    onTap: _openProfile,
                    semanticLabel: 'Open profile and settings',
                    excludeChildSemantics: true,
                    child: CircleAvatar(
                      backgroundColor: palette.brand700.withValues(alpha: 0.2),
                      radius: 16,
                      child: Icon(
                        Icons.person,
                        color: palette.brand700,
                        size: 20,
                      ),
                    ),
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
                  horizontal: 20,
                  vertical: 16,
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
                        _approvalsState,
                      ],
                      onRetry: _refreshDashboard,
                      errorFallback: 'Could not refresh the dashboard.',
                    ),
                    MotionEntrance(
                      index: 0,
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: palette.brand700,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'SANCTUARY LIVE',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: palette.brand700,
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
                                color: palette.ink900,
                                letterSpacing: -0.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            "Here is your serene $partOfDay briefing at Sabari's Nest.",
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.ink500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    MotionEntrance(
                      index: 2,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: BouncingButton(
                              onTap: () => _selectTab(1),
                              child: DashboardTrackedStatCard(
                                state: _occupancyState,
                                onRetry: _occupancyRefresh.refresh,
                                child: DashboardStatCard(
                                  title: 'Occupancy',
                                  mainValue: '$_occupiedBeds',
                                  suffixValue: _totalBeds > 0
                                      ? '/$_totalBeds'
                                      : '',
                                  subValue: _totalBeds > 0
                                      ? '$vacantBeds ${vacantBeds == 1 ? 'bed' : 'beds'} available'
                                      : '$_occupiedBeds occupied',
                                  icon: Icons.bed,
                                  iconColor: palette.brand700,
                                  dotColor: palette.brand700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: BouncingButton(
                              onTap: () => _selectTab(2),
                              child: DashboardTrackedStatCard(
                                state: _collectionsState,
                                onRetry: _collectionsRefresh.refresh,
                                child: DashboardStatCard(
                                  title: 'Collected',
                                  mainValue: formatCompactRupees(
                                    _collectedAmount,
                                  ),
                                  suffixValue: '',
                                  subValue:
                                      '${formatCompactRupees(_pendingAmount)} pending',
                                  icon: Icons.account_balance_wallet_rounded,
                                  iconColor: palette.statusDanger,
                                  dotColor: palette.statusDanger,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    MotionEntrance(
                      index: 3,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: BouncingButton(
                              onTap: () => _selectTab(4),
                              child: DashboardTrackedStatCard(
                                state: _outpassesState,
                                onRetry: _outpassesRefresh.refresh,
                                child: DashboardStatCard(
                                  title: 'Outpasses',
                                  mainValue: _pendingOutpasses.toString(),
                                  suffixValue: '',
                                  subValue: 'Pending approval',
                                  icon: Icons.assignment_ind_rounded,
                                  iconColor: palette.statusWarning,
                                  dotColor: palette.statusWarning,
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
                              child: DashboardTrackedStatCard(
                                state: _dinersState,
                                onRetry: _dinersRefresh.refresh,
                                child: DashboardStatCard(
                                  title: 'Diners',
                                  mainValue: '$_totalDiners',
                                  suffixValue: '',
                                  subValue: '$_optedOutDiners opted out',
                                  icon: Icons.restaurant,
                                  iconColor: palette.ink500,
                                  dotColor: palette.ink500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    MotionEntrance(
                      index: 4,
                      child: DashboardActionTile(
                        title: 'Residents',
                        subtitle: 'Delete Old Residents',
                        icon: Icons.people_alt_rounded,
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
                      child: DashboardActionTile(
                        title: 'Resident Approvals',
                        subtitle: _pendingApprovals > 0
                            ? '$_pendingApprovals pending verification'
                            : 'Approve new signups',
                        icon: Icons.how_to_reg_rounded,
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
                    const SizedBox(height: 100),
                  ],
                ),
              ),
            ),
            const RoomMatrixScreen(),
            const rent.RentLedgerScreen(),
            const AdminTicketsScreen(),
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
  }
}
