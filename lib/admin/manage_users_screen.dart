import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/student_read_cache.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/widgets/app_avatar.dart';
import '../shared/widgets/app_state_widgets.dart';

class ManageUsersScreen extends StatefulWidget {
  const ManageUsersScreen({
    super.key,
    @visibleForTesting this.adminActionsBus,
    @visibleForTesting this.offlineSyncService,
  });

  final AdminActionsBus? adminActionsBus;
  final OfflineSyncService? offlineSyncService;

  @override
  State<ManageUsersScreen> createState() => _ManageUsersScreenState();
}

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  static const _snapshotCollection = 'manage_users_snapshot';
  static const _searchCollection = 'manage_users_residents';

  final _supabase = Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>>? _cachedVisibleUsers;
  List<Map<String, dynamic>>? _cachedUsersSource;
  String? _cachedSearchQuery;
  String? _cachedFtsSearchKey;
  Set<String>? _cachedFtsMatchedIds;
  final _loadState = LoadStateController();
  final _deleteState = LoadStateController();
  final _searchController = TextEditingController();
  String _searchQuery = '';
  String? _ftsSearchKey;
  Set<String>? _ftsMatchedIds;
  int _ftsRevision = 0;
  bool _isShowingOfflineSnapshot = false;
  bool _isDeleting = false;
  final Set<String> _deletingUsers = {};
  final Set<String> _uncertainDeletes = {};
  int _fetchRevision = 0;
  int _ambiguityRevision = 0;
  late final _refresh = RefreshCoordinator(_loadUsers);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    unawaited(_fetchUsers());
    _setupRealtime();
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final next = _searchController.text.trim();
    if (next == _searchQuery) return;
    final rev = ++_ftsRevision;
    setState(() {
      _searchQuery = next;
      _ftsSearchKey = null;
      _ftsMatchedIds = null;
    });
    final nextLower = next.toLowerCase();
    if (nextLower.isEmpty || !_offlineSync.isInitialized) return;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    if (scope == null) return;
    unawaited(_runFtsResidentSearch(scope, nextLower, rev));
  }

  Future<void> _runFtsResidentSearch(
    String scope,
    String queryLower,
    int revision,
  ) async {
    final hits = await _offlineSync.searchSnapshot(
      scope: scope,
      collection: _searchCollection,
      query: queryLower,
      limit: 200,
    );
    if (!mounted ||
        revision != _ftsRevision ||
        _searchQuery.toLowerCase() != queryLower ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return;
    }
    setState(() {
      _ftsSearchKey = queryLower;
      _ftsMatchedIds = {for (final hit in hits) hit.id};
    });
  }

  AdminActionsBus get _bus =>
      widget.adminActionsBus ?? AdminActionsBus.instance;

  void _setupRealtime() {
    _adminSub = _bus.on('user_deleted').listen((_) {
      if (mounted) _refresh.schedule();
    });

    var needsResync = false;
    _realtimeChannel = _supabase
        .channel('admin_manage_users_realtime')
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
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _loadState.dispose();
    _deleteState.dispose();
    _refresh.dispose();
    unawaited(_adminSub?.cancel());
    if (_realtimeChannel != null) {
      unawaited(
        _supabase.removeChannel(_realtimeChannel!).catchError((
          Object error,
          StackTrace stack,
        ) {
          reportAppError(
            error,
            source: 'Manage users realtime cleanup',
            stackTrace: stack,
          );
          return '';
        }),
      );
    }
    super.dispose();
  }

  Future<void> _fetchUsers() => _refresh.refresh();

  Future<void> _loadUsers() async {
    if (!mounted) return;
    final revision = ++_fetchRevision;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    final ambiguityAtStart = _ambiguityRevision;
    final uncertainAtStart = Set<String>.of(_uncertainDeletes);
    _loadState.begin();
    try {
      final response = await _supabase
          .from('profiles')
          .select('id, name, phone, guardian_phone, role, avatar_url')
          .inFilter('role', ['student', 'professional'])
          .order('name', ascending: true)
          .order('id', ascending: true)
          .limit(500)
          .timeout(const Duration(seconds: 15));
      if (!mounted || revision != _fetchRevision) return;
      final loadedUsers = List<Map<String, dynamic>>.from(response);
      setState(() {
        _isShowingOfflineSnapshot = false;
        _users = loadedUsers;
        if (ambiguityAtStart == _ambiguityRevision) {
          _uncertainDeletes.removeAll(uncertainAtStart);
        }
      });
      _loadState.succeed(empty: _users.isEmpty);
      if (scope != null) {
        unawaited(_persistOfflineSnapshot(scope: scope, users: loadedUsers));
      }
    } catch (e) {
      if (scope != null &&
          AppFailure.from(e).isConnectionFailure &&
          await _restoreOfflineSnapshot(scope: scope, revision: revision)) {
        return;
      }
      if (mounted && revision == _fetchRevision) {
        if (_isShowingOfflineSnapshot) {
          setState(() => _isShowingOfflineSnapshot = false);
        }
        _loadState.fail(e);
      }
    }
  }

  Future<void> _persistOfflineSnapshot({
    required String scope,
    required List<Map<String, dynamic>> users,
  }) async {
    await _offlineSync.upsertSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      rows: [
        (
          id: 'residents',
          searchText: 'manage_users',
          payload: {'users': users},
        ),
      ],
    );
    final indexed = [
      for (final user in users)
        if ((user['id'] ?? '').toString().trim().isNotEmpty)
          (
            id: (user['id'] ?? '').toString().trim(),
            searchText:
                '${user['name'] ?? ''} ${user['phone'] ?? ''} ${user['guardian_phone'] ?? ''} ${user['role'] ?? ''}',
            payload: user,
          ),
    ];
    if (indexed.isNotEmpty) {
      await _offlineSync.upsertSnapshot(
        scope: scope,
        collection: _searchCollection,
        rows: indexed,
      );
    }
  }

  Future<bool> _restoreOfflineSnapshot({
    required String scope,
    required int revision,
  }) async {
    final hit = await _offlineSync.readExactSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      id: 'residents',
    );
    if (!mounted ||
        revision != _fetchRevision ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return false;
    }
    final data = hit?.tryDecodePayload();
    final rawUsers = data?['users'];
    if (rawUsers is! List) return false;
    final restoredUsers = <Map<String, dynamic>>[
      for (final item in rawUsers)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    setState(() {
      _isShowingOfflineSnapshot = true;
      _users = restoredUsers;
    });
    _loadState.succeed(empty: _users.isEmpty);
    return true;
  }

  Future<void> _deleteUser(String rawUserId, String userName) async {
    final userId = rawUserId.trim();
    if (!mounted ||
        _isShowingOfflineSnapshot ||
        userId.isEmpty ||
        _uncertainDeletes.contains(userId) ||
        !_loadState.hasLoaded ||
        _deletingUsers.isNotEmpty ||
        !_deletingUsers.add(userId)) {
      return;
    }
    setState(() {});
    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final palette = AppPalette.of(dialogContext);
          return AlertDialog(
            title: const Text('Delete Resident?'),
            content: SingleChildScrollView(
              child: Text(
                'Are you sure you want to permanently delete $userName? This action cannot be undone and will remove all their data.',
              ),
            ),
            actions: [
              MotionPress(
                child: TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
              ),
              MotionPress(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.statusDanger,
                    foregroundColor: palette.isDark
                        ? const Color(0xFF2A0C0B)
                        : Colors.white,
                  ),
                  child: const Text('Delete'),
                ),
              ),
            ],
          );
        },
      );

      if (confirm != true || !mounted) return;
      setState(() => _isDeleting = true);
      _deleteState.begin();

      try {
        await _supabase
            .rpc('delete_user_by_id', params: {'target_user_id': userId})
            .timeout(const Duration(seconds: 15));

        _deleteState.succeed();
        unawaited(
          _bus.broadcast('user_deleted', {'user_id': userId}).catchError((
            Object e,
            StackTrace stack,
          ) {
            reportAppError(
              e,
              source: 'Resident deletion notification',
              stackTrace: stack,
            );
          }),
        );

        if (!mounted) return;
        setState(() {
          _users = _users
              .where((u) => u['id']?.toString().trim() != userId)
              .toList();
        });
        _loadState.seed(empty: _users.isEmpty);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$userName deleted successfully.')),
        );
        await _fetchUsers();
      } catch (e) {
        if (mounted) {
          _deleteState.fail(e);
          if (AppFailure.from(e).isConnectionFailure) {
            setState(() {
              _uncertainDeletes.add(userId);
              _ambiguityRevision++;
            });
          }
          showActionFailure(
            context,
            e,
            fallback: 'Could not delete this resident.',
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _deletingUsers.remove(userId);
          _isDeleting = false;
        });
      } else {
        _deletingUsers.remove(userId);
      }
    }
  }

  List<Map<String, dynamic>> get _visibleUsers {
    if (_cachedVisibleUsers != null &&
        identical(_cachedUsersSource, _users) &&
        _cachedSearchQuery == _searchQuery &&
        _cachedFtsSearchKey == _ftsSearchKey &&
        identical(_cachedFtsMatchedIds, _ftsMatchedIds)) {
      return _cachedVisibleUsers!;
    }
    final List<Map<String, dynamic>> result;
    if (_searchQuery.isEmpty) {
      result = _users;
    } else {
      final queryLower = _searchQuery.toLowerCase();
      final activeFtsIds = _ftsSearchKey == queryLower ? _ftsMatchedIds : null;
      result = _users
          .where((user) {
            final userId = user['id']?.toString().trim() ?? '';
            final name = (user['name'] ?? '').toString().toLowerCase();
            final phone = (user['phone'] ?? '').toString().toLowerCase();
            final guardianPhone = (user['guardian_phone'] ?? '')
                .toString()
                .toLowerCase();
            final role = (user['role'] ?? '').toString().toLowerCase();
            return name.contains(queryLower) ||
                phone.contains(queryLower) ||
                guardianPhone.contains(queryLower) ||
                role.contains(queryLower) ||
                (activeFtsIds != null &&
                    userId.isNotEmpty &&
                    activeFtsIds.contains(userId));
          })
          .toList(growable: false);
    }
    _cachedUsersSource = _users;
    _cachedSearchQuery = _searchQuery;
    _cachedFtsSearchKey = _ftsSearchKey;
    _cachedFtsMatchedIds = _ftsMatchedIds;
    _cachedVisibleUsers = result;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final disabledColor = Theme.of(context).disabledColor;
    final visibleUsers = _visibleUsers;
    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        backgroundColor: palette.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        title: Text(
          'Manage Residents',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: palette.ink900,
          ),
        ),
        iconTheme: IconThemeData(color: palette.brand700),
      ),
      body: Column(
        children: [
          MotionSwitcher(
            animateSize: true,
            retainOutgoing: false,
            child: _isShowingOfflineSnapshot
                ? OfflineSnapshotBanner(onRetry: _fetchUsers)
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: LoadStateView(
              state: _loadState,
              onRetry: _fetchUsers,
              loadingLabel: 'Loading residents…',
              empty: AppEmptyState(
                title: 'No residents found.',
                onAction: _fetchUsers,
                actionLabel: 'Refresh',
              ),
              child: RefreshIndicator(
                onRefresh: _fetchUsers,
                child: Column(
                  children: [
                    MotionSwitcher(
                      animateSize: true,
                      retainOutgoing: false,
                      child: _isDeleting
                          ? ListenableBuilder(
                              listenable: _deleteState,
                              builder: (context, _) => Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  _deleteState.isSlow
                                      ? 'Deletion is taking longer than expected. Please wait before trying again.'
                                      : 'Deleting resident…',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    MotionSwitcher(
                      animateSize: true,
                      retainOutgoing: false,
                      child: _uncertainDeletes.isNotEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                children: [
                                  const Text(
                                    'Refresh residents to confirm the last deletion before trying it again.',
                                    textAlign: TextAlign.center,
                                  ),
                                  MotionPress(
                                    child: TextButton(
                                      onPressed: _fetchUsers,
                                      child: const Text('Refresh residents'),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.cardColor,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: palette.borderCard),
                        ),
                        child: TextField(
                          controller: _searchController,
                          style: TextStyle(color: palette.ink900, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: 'Search resident, phone, or role...',
                            hintStyle: TextStyle(
                              color: palette.ink500,
                              fontSize: 13,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: palette.ink500,
                              size: 20,
                            ),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? MotionPress(
                                    child: IconButton(
                                      constraints: const BoxConstraints(
                                        minWidth: 48,
                                        minHeight: 48,
                                      ),
                                      tooltip: 'Clear search',
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: palette.ink500,
                                      ),
                                      onPressed: _searchController.clear,
                                    ),
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        semanticChildCount: visibleUsers.length,
                        slivers: [
                          if (visibleUsers.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'No residents match your search.',
                                        style: TextStyle(
                                          color: palette.ink700,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextButton(
                                        onPressed: _searchController.clear,
                                        child: const Text('Clear search'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                              sliver: MotionSliverList<Map<String, dynamic>>(
                                items: visibleUsers,
                                itemKey: (user) {
                                  final id =
                                      user['id']?.toString().trim() ?? '';
                                  return id.isNotEmpty
                                      ? id
                                      : Object.hash(
                                          user['name'],
                                          user['phone'],
                                          user['role'],
                                        ).toString();
                                },
                                itemBuilder: (context, user, index) {
                                  final userId =
                                      user['id']?.toString().trim() ?? '';
                                  final name =
                                      user['name']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true
                                      ? user['name'].toString().trim()
                                      : 'Unknown User';
                                  final phone =
                                      user['phone']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true
                                      ? user['phone'].toString().trim()
                                      : 'No phone';
                                  final guardianPhone =
                                      user['guardian_phone']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true
                                      ? user['guardian_phone'].toString().trim()
                                      : 'No guardian phone';
                                  final role =
                                      user['role']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true
                                      ? user['role'].toString().trim()
                                      : 'Resident';
                                  final avatarUrl = user['avatar_url']
                                      ?.toString();
                                  final canDelete =
                                      !_isShowingOfflineSnapshot &&
                                      userId.isNotEmpty &&
                                      _deletingUsers.isEmpty &&
                                      !_uncertainDeletes.contains(userId);

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    decoration: BoxDecoration(
                                      color: palette.cardColor,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: palette.borderCard,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.02,
                                          ),
                                          blurRadius: 4,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 8,
                                          ),
                                      leading: AppAvatar(
                                        imageUrl: avatarUrl,
                                        name: name,
                                        backgroundColor: palette.mint100,
                                        foregroundColor: palette.brand700,
                                        fallback: 'U',
                                      ),
                                      title: Text(
                                        name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: palette.ink900,
                                        ),
                                      ),
                                      subtitle: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.phone,
                                                size: 12,
                                                color: palette.ink500,
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  phone,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: palette.ink700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.family_restroom,
                                                size: 12,
                                                color: palette.ink500,
                                              ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  'Guardian: $guardianPhone',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: palette.ink700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: palette.surface50,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              role.toUpperCase(),
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: palette.ink500,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      trailing: MotionPress(
                                        enabled: canDelete,
                                        child: IconButton(
                                          tooltip: 'Delete $name',
                                          color: palette.statusDanger,
                                          disabledColor: disabledColor,
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                          onPressed: canDelete
                                              ? () => _deleteUser(userId, name)
                                              : null,
                                        ),
                                      ),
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
          ),
        ],
      ),
    );
  }
}
