import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/utils/phone_utils.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'approvals/admin_approvals_repository.dart';
import 'approvals/applicant_card.dart';

class AdminApprovalsScreen extends StatefulWidget {
  const AdminApprovalsScreen({
    super.key,
    @visibleForTesting this.adminActionsBus,
  });

  final AdminActionsBus? adminActionsBus;

  @override
  State<AdminApprovalsScreen> createState() => _AdminApprovalsScreenState();
}

class _AdminApprovalsScreenState extends State<AdminApprovalsScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final _repository = AdminApprovalsRepository(
    _supabase,
    adminActionsBus: widget.adminActionsBus,
  );
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();

  final _loadState = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadResidents);
  List<Map<String, dynamic>> _allResidents = [];
  List<Map<String, dynamic>> _cachedPending = const [];
  List<Map<String, dynamic>> _cachedApproved = const [];
  bool _residentListsDirty = true;
  RealtimeChannel? _realtimeChannel;

  final Set<String> _processingUsers = {};
  final Set<String> _uncertainUsers = {};
  int _fetchRevision = 0;
  int _ambiguityRevision = 0;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _searchController.addListener(_onSearchChanged);
    unawaited(_fetchResidents());
    _setupRealtime();
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final next = _searchController.text.trim().toLowerCase();
    if (next == _searchQuery) return;
    setState(() {
      _searchQuery = next;
      _invalidateResidentLists();
    });
  }

  void _setupRealtime() {
    var needsResync = false;
    _realtimeChannel = _supabase
        .channel('admin_approvals_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (!mounted) return;
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              if (needsResync) {
                needsResync = false;
                _refresh.schedule();
              }
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              needsResync = true;
          }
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
    if (_realtimeChannel != null) {
      unawaited(
        _supabase.removeChannel(_realtimeChannel!).catchError((
          Object error,
          StackTrace stack,
        ) {
          reportAppError(
            error,
            source: 'Admin approvals realtime cleanup',
            stackTrace: stack,
          );
          return '';
        }),
      );
    }
    _tabController.dispose();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _loadState.dispose();
    super.dispose();
  }

  Future<void> _fetchResidents() => _refresh.refresh();

  Future<void> _loadResidents() async {
    if (!mounted) return;
    final revision = ++_fetchRevision;
    final ambiguityAtStart = _ambiguityRevision;
    final uncertainAtStart = Set<String>.of(_uncertainUsers);
    _loadState.begin();
    try {
      final residents = await _repository.fetchResidents();
      if (!mounted || revision != _fetchRevision) return;
      setState(() {
        _allResidents = residents;
        _invalidateResidentLists();
        if (ambiguityAtStart == _ambiguityRevision) {
          _uncertainUsers.removeAll(uncertainAtStart);
        }
      });
      _loadState.succeed();
    } catch (e) {
      reportAppError(e, source: 'Admin fetch approvals');
      if (mounted && revision == _fetchRevision) _loadState.fail(e);
    }
  }

  bool _matchesSearch(Map<String, dynamic> r) {
    if (_searchQuery.isEmpty) return true;
    final name = (r['name'] ?? '').toString().toLowerCase();
    final phone = (r['phone'] ?? '').toString().toLowerCase();
    final inst = (r['institution'] ?? '').toString().toLowerCase();
    return name.contains(_searchQuery) ||
        phone.contains(_searchQuery) ||
        inst.contains(_searchQuery);
  }

  void _invalidateResidentLists() {
    _residentListsDirty = true;
  }

  void _ensureResidentLists() {
    if (!_residentListsDirty) return;
    final pending = <Map<String, dynamic>>[];
    final approved = <Map<String, dynamic>>[];
    for (final r in _allResidents) {
      if (!_matchesSearch(r)) continue;
      if (r['is_approved'] == false) {
        pending.add(r);
      } else {
        approved.add(r);
      }
    }
    _cachedPending = List.unmodifiable(pending);
    _cachedApproved = List.unmodifiable(approved);
    _residentListsDirty = false;
  }

  List<Map<String, dynamic>> get _pendingList {
    _ensureResidentLists();
    return _cachedPending;
  }

  List<Map<String, dynamic>> get _approvedList {
    _ensureResidentLists();
    return _cachedApproved;
  }

  Future<void> _approveUser(Map<String, dynamic> user) async {
    final userId = user['id']?.toString().trim();
    final userName = user['name']?.toString().trim().isNotEmpty == true
        ? user['name'].toString().trim()
        : 'Resident';
    if (userId == null ||
        userId.isEmpty ||
        !mounted ||
        !_loadState.hasLoaded ||
        _uncertainUsers.contains(userId) ||
        !_processingUsers.add(userId)) {
      return;
    }

    setState(() {});

    try {
      await _repository.approveResident(userId);
      if (!mounted) return;
      setState(() {
        for (final resident in _allResidents) {
          if (resident['id']?.toString().trim() == userId) {
            resident['is_approved'] = true;
          }
        }
        _invalidateResidentLists();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: AppPalette.of(context).onBrand,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$userName approved! They can now log in.',
                  style: TextStyle(color: AppPalette.of(context).onBrand),
                ),
              ),
            ],
          ),
          backgroundColor: AppPalette.of(context).brand700,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    } catch (e) {
      reportAppError(e, source: 'Admin approve user');
      if (mounted) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() {
            _uncertainUsers.add(userId);
            _ambiguityRevision++;
          });
        }
        showActionFailure(
          context,
          e,
          fallback: 'Unable to approve $userName. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingUsers.remove(userId));
      } else {
        _processingUsers.remove(userId);
      }
    }
  }

  Future<void> _declineUser(Map<String, dynamic> user) async {
    final userId = user['id']?.toString().trim();
    final userName = user['name']?.toString().trim().isNotEmpty == true
        ? user['name'].toString().trim()
        : 'Applicant';
    if (userId == null ||
        userId.isEmpty ||
        !mounted ||
        !_loadState.hasLoaded ||
        _uncertainUsers.contains(userId) ||
        !_processingUsers.add(userId)) {
      return;
    }
    setState(() {});

    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (ctx) {
          final palette = AppPalette.of(ctx);
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text('Decline Registration?'),
            content: SingleChildScrollView(
              child: Text(
                'Are you sure you want to decline $userName? This will permanently remove their registration and account data.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.statusDanger,
                  foregroundColor: palette.isDark
                      ? const Color(0xFF2A0C0B)
                      : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text('Decline & Remove'),
              ),
            ],
          );
        },
      );

      if (confirm != true || !mounted) return;
      await _repository.declineResident(userId);
      if (!mounted) return;
      setState(() {
        _allResidents = _allResidents
            .where((r) => r['id']?.toString().trim() != userId)
            .toList();
        _invalidateResidentLists();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Registration for $userName was declined.'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    } catch (e) {
      reportAppError(e, source: 'Admin decline user');
      if (mounted) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() {
            _uncertainUsers.add(userId);
            _ambiguityRevision++;
          });
        }
        showActionFailure(
          context,
          e,
          fallback: 'Unable to decline $userName. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingUsers.remove(userId));
      } else {
        _processingUsers.remove(userId);
      }
    }
  }

  Future<void> _makePhoneCall(String? phoneNumber) async {
    final clean = sanitizeDialPhone(phoneNumber);
    if (clean == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No valid phone number available.')),
        );
      }
      return;
    }
    final uri = Uri.parse('tel:$clean');
    try {
      if (await canLaunchUrl(uri) && await launchUrl(uri)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open phone dialer.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final pending = _pendingList;
    final approved = _approvedList;
    final tabScrollable =
        MediaQuery.sizeOf(context).width < 600 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final tabBarHeight = (MediaQuery.textScalerOf(context).scale(14) * 1.6 + 24)
        .clamp(kTextTabBarHeight, double.infinity);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        backgroundColor: palette.surface0,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back_rounded, color: palette.ink900),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Resident Approvals',
          style: TextStyle(
            color: palette.ink900,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(tabBarHeight),
          child: TabBar(
            controller: _tabController,
            isScrollable: tabScrollable,
            tabAlignment: tabScrollable
                ? TabAlignment.start
                : TabAlignment.fill,
            indicatorColor: palette.brand700,
            indicatorWeight: 3,
            labelColor: palette.brand700,
            unselectedLabelColor: palette.ink500,
            labelStyle: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
            tabs: [
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Flexible(
                      child: Text('Pending', overflow: TextOverflow.ellipsis),
                    ),
                    if (pending.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${pending.length}',
                          style: TextStyle(
                            color: palette.ink900,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Flexible(
                      child: Text(
                        'Verified Residents',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '(${approved.length})',
                      style: TextStyle(
                        color: palette.ink500,
                        fontSize: 12,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            color: palette.surface0,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Container(
                decoration: BoxDecoration(
                  color: palette.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: palette.borderCard, width: 1),
                ),
                child: TextField(
                  controller: _searchController,
                  style: TextStyle(color: palette.ink900, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Search by name, phone, institution...',
                    hintStyle: TextStyle(color: palette.ink500, fontSize: 13.5),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: palette.ink500,
                      size: 20,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            icon: Icon(
                              Icons.clear_rounded,
                              color: palette.ink500,
                              size: 18,
                            ),
                            onPressed: () => _searchController.clear(),
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: LoadStateView(
              state: _loadState,
              onRetry: _fetchResidents,
              loadingLabel: 'Loading applicant signups...',
              errorFallback: 'Unable to load signups. Please try again.',
              child: Column(
                children: [
                  if (_uncertainUsers.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      color: palette.warningBg,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Refresh signups to confirm the last verification change before trying again.',
                              style: TextStyle(
                                color: palette.ink900,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _fetchResidents,
                            child: const Text('Refresh'),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        RefreshIndicator(
                          onRefresh: _fetchResidents,
                          color: palette.brand700,
                          child: pending.isEmpty
                              ? AppEmptyState(
                                  icon: Icons.verified_user_rounded,
                                  title: 'All Caught Up!',
                                  message: _searchQuery.isNotEmpty
                                      ? 'No pending signups match your search.'
                                      : 'No new resident registrations waiting for approval.',
                                )
                              : ListView.builder(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    16,
                                    20,
                                    90,
                                  ),
                                  itemCount: pending.length,
                                  itemBuilder: (context, index) {
                                    final user = pending[index];
                                    final rawId =
                                        user['id']?.toString().trim() ?? '';
                                    final rowKey = rawId.isEmpty
                                        ? 'row-$index'
                                        : rawId;
                                    return MotionEntrance(
                                      key: ValueKey('pending-$rowKey'),
                                      index: index,
                                      child: ApplicantCard(
                                        user: user,
                                        isPending: true,
                                        isProcessing:
                                            rawId.isNotEmpty &&
                                            _processingUsers.contains(rawId),
                                        isUncertain:
                                            rawId.isNotEmpty &&
                                            _uncertainUsers.contains(rawId),
                                        onApprove: () => _approveUser(user),
                                        onDecline: () => _declineUser(user),
                                        onCallPhone: _makePhoneCall,
                                      ),
                                    );
                                  },
                                ),
                        ),
                        RefreshIndicator(
                          onRefresh: _fetchResidents,
                          color: palette.brand700,
                          child: approved.isEmpty
                              ? AppEmptyState(
                                  icon: Icons.people_outline_rounded,
                                  title: 'No Verified Residents',
                                  message: _searchQuery.isNotEmpty
                                      ? 'No verified residents match your search.'
                                      : 'Approved residents will appear here.',
                                )
                              : ListView.builder(
                                  physics:
                                      const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    16,
                                    20,
                                    90,
                                  ),
                                  itemCount: approved.length,
                                  itemBuilder: (context, index) {
                                    final user = approved[index];
                                    final rawId =
                                        user['id']?.toString().trim() ?? '';
                                    final rowKey = rawId.isEmpty
                                        ? 'row-$index'
                                        : rawId;
                                    return MotionEntrance(
                                      key: ValueKey('approved-$rowKey'),
                                      index: index,
                                      child: ApplicantCard(
                                        user: user,
                                        isPending: false,
                                        isProcessing:
                                            rawId.isNotEmpty &&
                                            _processingUsers.contains(rawId),
                                        isUncertain:
                                            rawId.isNotEmpty &&
                                            _uncertainUsers.contains(rawId),
                                        onApprove: () => _approveUser(user),
                                        onDecline: () => _declineUser(user),
                                        onCallPhone: _makePhoneCall,
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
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
}
