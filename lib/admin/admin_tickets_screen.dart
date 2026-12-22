import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/student_read_cache.dart';
import '../core/services/time_service.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/utils/phone_utils.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/loading_skeletons.dart';
import '../shared/widgets/swipe_action_reveal.dart';
import 'admin_ticket_detail_screen.dart';
import 'tickets/admin_ticket_card.dart';
import 'tickets/admin_ticket_styles.dart';
import 'tickets/admin_tickets_filters.dart';
import 'tickets/admin_tickets_widgets.dart';
import 'tickets_repository.dart';

class AdminTicketsScreen extends StatefulWidget {
  const AdminTicketsScreen({
    super.key,
    @visibleForTesting this.client,
    @visibleForTesting this.offlineSyncService,
  });

  final SupabaseClient? client;
  final OfflineSyncService? offlineSyncService;

  @override
  State<AdminTicketsScreen> createState() => _AdminTicketsScreenState();
}

class _AdminTicketsScreenState extends State<AdminTicketsScreen> {
  static const _profilesThrottleDuration = Duration(seconds: 5);
  static const _snapshotCollection = 'admin_tickets_snapshot';

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  late TicketsRepository _repository = TicketsRepository(_supabase);

  final _loadState = LoadStateController();
  final _actionState = LoadStateController();
  final Set<String> _uncertainUpdates = {};
  final Set<String> _updatingTickets = {};
  late final _refresh = RefreshCoordinator(_loadTickets);
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  Timer? _searchDebounce;
  Timer? _profilesThrottleTimer;
  bool _profilesRefreshQueued = false;
  bool _isShowingOfflineSnapshot = false;
  int _queryRevision = 0;
  int _ambiguityRevision = 0;
  TicketCursor? _nextPage;
  bool _loadingMore = false;
  Object? _pageError;
  bool _statsAvailable = false;
  Object? _statsError;
  bool _hasServerCategories = false;

  List<Map<String, dynamic>> _tickets = [];
  List<String> _categories = ['All', ...defaultTicketCategories];
  RealtimeChannel? _realtimeChannel;

  // Filter state: 'All', 'Open', 'In Progress', 'Urgent', 'On Hold'
  String _statusFilter = 'All';
  String _categoryFilter = 'All';
  String _sortBy = 'newest'; // 'newest', 'priority', 'oldest'
  String _searchQuery = '';

  // Stats
  int _openCount = 0;
  int _inProgressCount = 0;
  int _urgentCount = 0;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    unawaited(_fetchTickets());
    unawaited(_loadCategories());
    _setupRealtime();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(AdminTicketsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _repository = TicketsRepository(_supabase);
      _hasServerCategories = false;
      _removeChannel(_realtimeChannel);
      _realtimeChannel = null;
      _setupRealtime();
      unawaited(_fetchTickets());
      unawaited(_loadCategories());
    }
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final nextQuery = _searchController.text.trim();
    if (nextQuery == _searchQuery) return;
    _searchDebounce?.cancel();
    setState(() {
      _searchQuery = nextQuery;
      _queryRevision++;
      _nextPage = null;
    });
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) unawaited(_fetchTickets());
    });
  }

  void _onProfilesChanged(PostgresChangePayload payload) {
    if (!mounted) return;
    if (payload.eventType == PostgresChangeEvent.insert) return;
    final changedId = (payload.newRecord['id'] ?? payload.oldRecord['id'])
        ?.toString()
        .trim();
    if (changedId != null &&
        changedId.isNotEmpty &&
        _tickets.isNotEmpty &&
        !_tickets.any((t) {
          final profile = t['profiles'];
          final profileId =
              (t['student_id'] ?? (profile is Map ? profile['id'] : null))
                  ?.toString()
                  .trim();
          return profileId == changedId;
        })) {
      return;
    }
    if (_profilesThrottleTimer?.isActive ?? false) {
      _profilesRefreshQueued = true;
      return;
    }
    _refresh.schedule();
    _profilesThrottleTimer = Timer(_profilesThrottleDuration, () {
      _profilesThrottleTimer = null;
      if (mounted && _profilesRefreshQueued) {
        _profilesRefreshQueued = false;
        _refresh.schedule();
      }
    });
  }

  void _setupRealtime() {
    var needsResync = false;
    _realtimeChannel = _supabase
        .channel('admin_tickets_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tickets',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: _onProfilesChanged,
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

  void _removeChannel(RealtimeChannel? channel) {
    if (channel == null) return;
    unawaited(
      _supabase.removeChannel(channel).catchError((Object error, StackTrace s) {
        reportAppError(
          error,
          source: 'Admin tickets realtime cleanup',
          stackTrace: s,
        );
        return '';
      }),
    );
  }

  @override
  void dispose() {
    _loadState.dispose();
    _actionState.dispose();
    _refresh.dispose();
    _removeChannel(_realtimeChannel);
    _searchDebounce?.cancel();
    _profilesThrottleTimer?.cancel();
    _profilesThrottleTimer = null;
    _scrollController.dispose();
    _queryRevision++;
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchTickets() => _refresh.refresh();

  Future<void> _loadCategories() async {
    try {
      final fetched = await _repository.fetchCategories();
      if (!mounted || fetched.isEmpty) return;
      final next = ['All', ...fetched];
      setState(() {
        _categories = next;
        _hasServerCategories = true;
        if (!next.contains(_categoryFilter)) {
          _categoryFilter = 'All';
        }
      });
    } catch (e) {
      reportAppError(e, source: 'Ticket categories');
    }
  }

  TicketFilters get _filters => TicketFilters(
    status: _statusFilter,
    category: _categoryFilter,
    search: _searchQuery,
    sort: _sortBy,
  );

  void _changeFilters(VoidCallback change) {
    _searchDebounce?.cancel();
    setState(() {
      change();
      _queryRevision++;
      _nextPage = null;
    });
    unawaited(_fetchTickets());
  }

  void _resetFilters() {
    _searchDebounce?.cancel();
    setState(() {
      _searchQuery = '';
      _statusFilter = 'All';
      _categoryFilter = 'All';
      _queryRevision++;
      _nextPage = null;
    });
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    unawaited(_fetchTickets());
  }

  bool get _isDefaultInitialView =>
      _statusFilter == 'All' &&
      _categoryFilter == 'All' &&
      _searchQuery.isEmpty &&
      _sortBy == 'newest';

  Future<void> _loadTickets() async {
    if (!mounted) return;
    final revision = ++_queryRevision;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    final ambiguityAtStart = _ambiguityRevision;
    final filters = _filters;
    final shouldPersistSnapshot = _isDefaultInitialView;
    _loadState.begin();
    setState(() {
      _loadingMore = false;
      _pageError = null;
    });
    if (!_hasServerCategories) {
      unawaited(_loadCategories());
    }
    final uncertainAtStart = Set<String>.of(_uncertainUpdates);
    // Stats describe all accessible tickets, independently of the current page
    // or filters. A stats failure must not discard a successfully loaded list.
    final statsFuture = _repository.fetchStats().then<TicketStats?>(
      (value) {
        if (mounted && revision == _queryRevision) {
          setState(() {
            _openCount = value.open;
            _inProgressCount = value.inProgress;
            _urgentCount = value.urgent;
            _statsAvailable = true;
            _statsError = null;
          });
        }
        return value;
      },
      onError: (Object error, StackTrace stack) {
        reportAppError(error, source: 'Ticket counts');
        if (mounted &&
            revision == _queryRevision &&
            !_isShowingOfflineSnapshot) {
          setState(() => _statsError = error);
        }
        return null;
      },
    );
    try {
      final page = await _repository.fetchPage(filters);
      if (!mounted || revision != _queryRevision) return;
      setState(() {
        _isShowingOfflineSnapshot = false;
        _tickets = page.items;
        _nextPage = page.next;
      });
      _loadState.succeed(empty: _tickets.isEmpty);
      if (scope != null && shouldPersistSnapshot) {
        unawaited(
          _persistOfflineSnapshot(
            scope: scope,
            tickets: page.items,
            statsFuture: statsFuture,
          ),
        );
      }
      // A changed ticket may live on a later page. Confirm those specific rows
      // before lifting ambiguity guards instead of treating page one as proof.
      if (uncertainAtStart.isNotEmpty) {
        await _supabase
            .from('tickets')
            .select('id, status')
            .inFilter('id', uncertainAtStart.toList())
            .timeout(const Duration(seconds: 15));
        if (mounted &&
            revision == _queryRevision &&
            ambiguityAtStart == _ambiguityRevision) {
          setState(() => _uncertainUpdates.removeAll(uncertainAtStart));
        }
      }
    } catch (e) {
      if (scope != null &&
          AppFailure.from(e).isConnectionFailure &&
          await _restoreOfflineSnapshot(
            scope: scope,
            filters: filters,
            revision: revision,
          )) {
        return;
      }
      reportAppError(e, source: 'Admin tickets');
      if (mounted && revision == _queryRevision) {
        if (_isShowingOfflineSnapshot) {
          setState(() => _isShowingOfflineSnapshot = false);
        }
        _loadState.fail(e);
      }
    }
    unawaited(statsFuture.then<void>((_) {}));
  }

  Future<void> _persistOfflineSnapshot({
    required String scope,
    required List<Map<String, dynamic>> tickets,
    required Future<TicketStats?> statsFuture,
  }) async {
    final stats = await statsFuture;
    if (!mounted ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return;
    }
    await _offlineSync.upsertSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      rows: [
        (
          id: 'initial',
          searchText: 'admin_tickets',
          payload: {
            'tickets': tickets,
            'categories': _categories,
            'open': stats?.open ?? _openCount,
            'in_progress': stats?.inProgress ?? _inProgressCount,
            'urgent': stats?.urgent ?? _urgentCount,
            'stats_available': stats != null || _statsAvailable,
          },
        ),
      ],
    );
  }

  Future<bool> _restoreOfflineSnapshot({
    required String scope,
    required TicketFilters filters,
    required int revision,
  }) async {
    final hit = await _offlineSync.readExactSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      id: 'initial',
    );
    if (!mounted ||
        revision != _queryRevision ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return false;
    }
    final data = hit?.tryDecodePayload();
    final rawTickets = data?['tickets'];
    if (rawTickets is! List) return false;
    final restoredTickets = <Map<String, dynamic>>[
      for (final item in rawTickets)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    final rawCategories = data?['categories'];
    final restoredCategories = rawCategories is List
        ? [for (final item in rawCategories) item.toString()]
        : const <String>[];
    final visibleTickets = _filterAndSortCachedTickets(
      restoredTickets,
      filters,
    );
    setState(() {
      _isShowingOfflineSnapshot = true;
      _tickets = visibleTickets;
      _nextPage = null;
      _pageError = null;
      _statsError = null;
      if (restoredCategories.isNotEmpty && !_hasServerCategories) {
        _categories = restoredCategories;
      }
      _openCount = data?['open'] is int ? data!['open'] as int : _openCount;
      _inProgressCount = data?['in_progress'] is int
          ? data!['in_progress'] as int
          : _inProgressCount;
      _urgentCount = data?['urgent'] is int
          ? data!['urgent'] as int
          : _urgentCount;
      _statsAvailable = data?['stats_available'] == true;
    });
    _loadState.succeed(empty: _tickets.isEmpty);
    return true;
  }

  List<Map<String, dynamic>> _filterAndSortCachedTickets(
    List<Map<String, dynamic>> source,
    TicketFilters filters,
  ) {
    final searchLower = filters.search.trim().toLowerCase();
    final categoryLower = filters.category.trim().toLowerCase();
    final filtered = source
        .where((ticket) {
          final status = (ticket['status'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          final priority = (ticket['priority'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          final category = ticket['categories'] is Map
              ? ((ticket['categories'] as Map)['name'] ?? '')
                    .toString()
                    .trim()
                    .toLowerCase()
              : '';
          if (filters.category != 'All' && !category.contains(categoryLower)) {
            return false;
          }
          switch (filters.status) {
            case 'Open':
              if (status != 'open') return false;
            case 'In Progress':
              if (status != 'in progress' && status != 'assigned') return false;
            case 'Urgent':
              if (priority != 'urgent' && priority != 'high') return false;
            case 'On Hold':
              if (status != 'on hold') return false;
          }
          if (searchLower.isNotEmpty) {
            final profile = ticket['profiles'] is Map
                ? ticket['profiles'] as Map
                : null;
            final haystack = [
              ticket['display_id'],
              ticket['title'],
              ticket['description'],
              ticket['location'],
              profile?['name'],
              profile?['room_no'],
            ].map((v) => (v ?? '').toString().toLowerCase()).join(' ');
            if (!haystack.contains(searchLower)) return false;
          }
          return true;
        })
        .toList(growable: false);

    int compareCreatedDesc(Map<String, dynamic> a, Map<String, dynamic> b) {
      final timeCmp = (b['created_at']?.toString() ?? '').compareTo(
        a['created_at']?.toString() ?? '',
      );
      if (timeCmp != 0) return timeCmp;
      return (b['id']?.toString() ?? '').compareTo(a['id']?.toString() ?? '');
    }

    switch (filters.sort) {
      case 'oldest':
        return [...filtered]..sort((a, b) => compareCreatedDesc(b, a));
      case 'priority':
        return [...filtered]..sort((a, b) {
          final bucketCmp = TicketCursor.bucketFor(a['priority'])
              .compareTo(TicketCursor.bucketFor(b['priority']));
          return bucketCmp != 0 ? bucketCmp : compareCreatedDesc(a, b);
        });
      default:
        return [...filtered]..sort(compareCreatedDesc);
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextPage;
    if (cursor == null || _loadingMore || _loadState.isLoading) return;
    final revision = _queryRevision;
    final filters = _filters;
    setState(() {
      _loadingMore = true;
      _pageError = null;
    });
    try {
      final page = await _repository.fetchPage(filters, after: cursor);
      if (!mounted || revision != _queryRevision) return;
      final known = _tickets.map((t) => t['id'].toString()).toSet();
      setState(() {
        _tickets = [
          ..._tickets,
          ...page.items.where((t) => known.add(t['id'].toString())),
        ];
        _nextPage = page.next;
      });
    } catch (error) {
      if (mounted && revision == _queryRevision) {
        setState(() => _pageError = error);
      }
    } finally {
      if (mounted && revision == _queryRevision) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _callStudent(String? phone) async {
    if (!mounted) return;
    final cleanPhone = sanitizeDialPhone(phone);
    if (cleanPhone == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No phone number available for this resident.'),
        ),
      );
      return;
    }
    final uri = Uri.parse('tel:$cleanPhone');
    try {
      if (await canLaunchUrl(uri) && await launchUrl(uri)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the phone dialer.')),
      );
    }
  }

  Future<void> _quickUpdateStatus(
    Map<String, dynamic> ticket,
    String newStatus,
  ) async {
    final ticketId = ticket['id']?.toString().trim() ?? '';
    final oldStatus = ticket['status']?.toString();
    final sameStatus =
        (oldStatus ?? '').trim().toLowerCase() ==
        newStatus.trim().toLowerCase();
    if (!mounted ||
        _isShowingOfflineSnapshot ||
        ticketId.isEmpty ||
        !_loadState.hasLoaded ||
        _uncertainUpdates.contains(ticketId) ||
        _updatingTickets.isNotEmpty ||
        sameStatus ||
        !_updatingTickets.add(ticketId)) {
      return;
    }

    _actionState.begin();
    setState(() {
      ticket['status'] = newStatus;
    });

    var updated = false;
    try {
      await _supabase
          .from('tickets')
          .update({
            'status': newStatus,
            'updated_at': TimeService.nowUtc().toIso8601String(),
          })
          .eq('id', ticketId)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      updated = true;
      _actionState.succeed();
      final user = _supabase.auth.currentUser;
      if (user != null) {
        try {
          await _supabase
              .from('ticket_activity')
              .insert({
                'ticket_id': ticketId,
                'actor_id': user.id,
                'action': 'status_changed',
                'old_value': oldStatus,
                'new_value': newStatus,
              })
              .timeout(const Duration(seconds: 15));
        } catch (activityError) {
          reportAppError(activityError, source: 'Ticket activity');
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${ticket['display_id'] ?? 'Ticket'} updated to $newStatus',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      reportAppError(e, source: 'Ticket status');
      _actionState.fail(e);
      if (mounted) {
        setState(() {
          if (AppFailure.from(e).isConnectionFailure) {
            _uncertainUpdates.add(ticketId);
            _ambiguityRevision++;
          }
          // Refreshes can replace the map originally passed by the card.
          for (final current in _tickets) {
            if (current['id']?.toString().trim() == ticketId &&
                current['status'] == newStatus) {
              current['status'] = oldStatus;
            }
          }
        });
        showActionFailure(
          context,
          e,
          fallback: 'Could not update ticket status.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingTickets.remove(ticketId));
      } else {
        _updatingTickets.remove(ticketId);
      }
    }
    if (updated && mounted) {
      await _fetchTickets();
    }
  }

  void _openTicketDetail(Map<String, dynamic> ticket) {
    final ticketId = ticket['id']?.toString().trim() ?? '';
    if (ticketId.isEmpty) return;
    Navigator.push(
      context,
      MotionPageRoute(
        builder: (context) => AdminTicketDetailScreen(ticketId: ticketId),
      ),
    ).then((_) {
      if (mounted) unawaited(_fetchTickets());
    });
  }

  Widget _buildAdminTicketItem(Map<String, dynamic> ticket) {
    final ticketId = ticket['id']?.toString().trim() ?? '';
    return SwipeActionReveal(
      key: ValueKey('ticket-actions-$ticketId'),
      borderRadius: 18,
      onAction: () => _openTicketDetail(ticket),
      child: AdminTicketCard(
        ticket: ticket,
        canQuickUpdate:
            !_isShowingOfflineSnapshot &&
            _updatingTickets.isEmpty &&
            !_uncertainUpdates.contains(ticketId),
        onOpenDetail: () => _openTicketDetail(ticket),
        onCallStudent: _callStudent,
        onQuickUpdateStatus: (newStatus) =>
            _quickUpdateStatus(ticket, newStatus),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final filteredTickets = _tickets;
    final hasActiveFilters =
        _searchQuery.isNotEmpty ||
        _statusFilter != 'All' ||
        _categoryFilter != 'All';

    return Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: [
          MotionSwitcher(
            animateSize: true,
            retainOutgoing: false,
            child: _isShowingOfflineSnapshot
                ? OfflineSnapshotBanner(onRetry: _fetchTickets)
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: LoadStateView(
              state: _loadState,
              onRetry: _fetchTickets,
              loadingLabel: 'Loading tickets…',
              loadingSkeleton: const AppLoadingSkeleton.tickets(),
              child: Column(
                children: [
                  MotionSwitcher(
                    animateSize: true,
                    retainOutgoing: false,
                    child: _updatingTickets.isNotEmpty
                        ? ListenableBuilder(
                            listenable: _actionState,
                            builder: (context, _) => Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                _actionState.isSlow
                                    ? 'The ticket update is taking longer than expected. Please wait before trying again.'
                                    : 'Updating ticket…',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  MotionSwitcher(
                    animateSize: true,
                    retainOutgoing: false,
                    child: _uncertainUpdates.isNotEmpty
                        ? Container(
                            width: double.infinity,
                            color: palette.pink100,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Refresh tickets to confirm the last result before changing it again.',
                                    style: TextStyle(
                                      color: palette.statusDanger,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                MotionPress(
                                  child: TextButton(
                                    onPressed: _fetchTickets,
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                    ),
                                    child: const Text('Refresh tickets'),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _fetchTickets,
                      color: palette.brand700,
                      backgroundColor: palette.surface0,
                      child: CustomScrollView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  MotionEntrance(
                                    index: 0,
                                    child: AdminTicketsHeader(
                                      sortBy: _sortBy,
                                      onSortChanged: (val) =>
                                          _changeFilters(() => _sortBy = val),
                                      onRefresh: () =>
                                          unawaited(_fetchTickets()),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  MotionEntrance(
                                    index: 1,
                                    child: AdminTicketStatsOverview(
                                      openCount: _openCount,
                                      inProgressCount: _inProgressCount,
                                      urgentCount: _urgentCount,
                                      statsAvailable: _statsAvailable,
                                      statusFilter: _statusFilter,
                                      onToggleStatus: (next) => _changeFilters(
                                        () => _statusFilter = next,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  if (_statsError != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Text(
                                        _statsAvailable
                                            ? 'Ticket totals could not be refreshed. Previous totals are shown.'
                                            : 'Ticket totals are unavailable. Refresh to try again.',
                                        style: TextStyle(color: palette.ink500),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          PinnedHeaderSliver(
                            child: Container(
                              color: palette.surface,
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AdminTicketSearchBar(
                                    controller: _searchController,
                                    hasQuery: _searchQuery.isNotEmpty,
                                  ),
                                  const SizedBox(height: 12),
                                  AdminTicketFilterDropdowns(
                                    statusFilter: _statusFilter,
                                    categoryFilter: _categoryFilter,
                                    categories: _categories,
                                    openCount: _openCount,
                                    inProgressCount: _inProgressCount,
                                    urgentCount: _urgentCount,
                                    onStatusChanged: (val) => _changeFilters(
                                      () => _statusFilter = val,
                                    ),
                                    onCategoryChanged: (val) => _changeFilters(
                                      () => _categoryFilter = val,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  AdminTicketResultsHeader(
                                    count: filteredTickets.length,
                                    hasMore: _nextPage != null,
                                    hasActiveFilters: hasActiveFilters,
                                    onResetFilters: _resetFilters,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: filteredTickets.isEmpty
                                ? EdgeInsets.zero
                                : const EdgeInsets.fromLTRB(20, 0, 20, 0),
                            sliver: SliverLayoutBuilder(
                              builder: (context, constraints) {
                                final isWide =
                                    constraints.crossAxisExtent >= 900;
                                if (isWide) {
                                  final minCardHeight =
                                      MediaQuery.textScalerOf(context)
                                          .scale(120) +
                                      130;
                                  final cardHeight =
                                      ((constraints.crossAxisExtent - 16) /
                                              2 /
                                              2.2)
                                          .clamp(
                                            minCardHeight,
                                            math.max(minCardHeight, 300.0),
                                          )
                                          .toDouble();
                                  final ticketIndexById = <Object?, int>{};
                                  for (
                                    var i = 0;
                                    i < filteredTickets.length;
                                    i++
                                  ) {
                                    final id = filteredTickets[i]['id']
                                        ?.toString();
                                    if (id != null) {
                                      ticketIndexById.putIfAbsent(id, () => i);
                                    }
                                  }
                                  return SliverGrid(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: 2,
                                          mainAxisExtent: cardHeight,
                                          crossAxisSpacing: 16,
                                          mainAxisSpacing: 16,
                                        ),
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) {
                                        final ticket = filteredTickets[index];
                                        final keyId =
                                            ticket['id']?.toString() ??
                                            'row-$index';
                                        return MotionEntrance(
                                          key: ValueKey(keyId),
                                          index: index,
                                          child: _buildAdminTicketItem(ticket),
                                        );
                                      },
                                      childCount: filteredTickets.length,
                                      findChildIndexCallback: (key) =>
                                          key is ValueKey
                                          ? ticketIndexById[key.value]
                                          : null,
                                    ),
                                  );
                                }
                                return MotionSliverList<Map<String, dynamic>>(
                                  items: filteredTickets,
                                  itemKey: (ticket) =>
                                      (ticket['id'] ??
                                              ticket['display_id'] ??
                                              '')
                                          .toString(),
                                  itemBuilder: (context, ticket, index) =>
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 14,
                                        ),
                                        child: _buildAdminTicketItem(ticket),
                                      ),
                                );
                              },
                            ),
                          ),
                          if (filteredTickets.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  120,
                                ),
                                child: Column(
                                  children: [
                                    if (_pageError != null)
                                      const Padding(
                                        padding: EdgeInsets.only(bottom: 8),
                                        child: Text(
                                          'More tickets could not be loaded. Your current list is kept.',
                                        ),
                                      ),
                                    if (_nextPage != null)
                                      FilledButton.tonalIcon(
                                        onPressed: _loadingMore
                                            ? null
                                            : _loadMore,
                                        icon: _loadingMore
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child: MotionProgress(
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                ),
                                              )
                                            : const Icon(
                                                Icons.expand_more_rounded,
                                              ),
                                        label: Text(
                                          _loadingMore
                                              ? 'Loading tickets…'
                                              : _pageError != null
                                              ? 'Retry loading more'
                                              : 'Load more tickets',
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          if (filteredTickets.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 120),
                                child: MotionEntrance(
                                  child: AdminTicketsEmptyState(
                                    hasFilters: hasActiveFilters,
                                    onResetFilters: _resetFilters,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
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
