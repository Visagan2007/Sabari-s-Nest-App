import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/widgets/app_avatar.dart';
import '../shared/widgets/app_state_widgets.dart';

class ManageUsersScreen extends StatefulWidget {
  const ManageUsersScreen({super.key, @visibleForTesting this.adminActionsBus});

  final AdminActionsBus? adminActionsBus;

  @override
  State<ManageUsersScreen> createState() => _ManageUsersScreenState();
}

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  final _supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _users = [];
  final _loadState = LoadStateController();
  final _deleteState = LoadStateController();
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
    unawaited(_fetchUsers());
    _setupRealtime();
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
      setState(() {
        _users = List<Map<String, dynamic>>.from(response);
        if (ambiguityAtStart == _ambiguityRevision) {
          _uncertainDeletes.removeAll(uncertainAtStart);
        }
      });
      _loadState.succeed(empty: _users.isEmpty);
    } catch (e) {
      if (mounted && revision == _fetchRevision) {
        _loadState.fail(e);
      }
    }
  }

  Future<void> _deleteUser(String rawUserId, String userName) async {
    final userId = rawUserId.trim();
    if (!mounted ||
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

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final disabledColor = Theme.of(context).disabledColor;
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
      body: LoadStateView(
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
              Expanded(
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  semanticChildCount: _users.length,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(20),
                      sliver: MotionSliverList<Map<String, dynamic>>(
                        items: _users,
                        itemKey: (user) {
                          final id = user['id']?.toString().trim() ?? '';
                          return id.isNotEmpty
                              ? id
                              : Object.hash(
                                  user['name'],
                                  user['phone'],
                                  user['role'],
                                ).toString();
                        },
                        itemBuilder: (context, user, index) {
                          final userId = user['id']?.toString().trim() ?? '';
                          final name =
                              user['name']?.toString().trim().isNotEmpty == true
                              ? user['name'].toString().trim()
                              : 'Unknown User';
                          final phone =
                              user['phone']?.toString().trim().isNotEmpty ==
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
                              user['role']?.toString().trim().isNotEmpty == true
                              ? user['role'].toString().trim()
                              : 'Resident';
                          final avatarUrl = user['avatar_url']?.toString();
                          final canDelete =
                              userId.isNotEmpty &&
                              _deletingUsers.isEmpty &&
                              !_uncertainDeletes.contains(userId);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: palette.cardColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: palette.borderCard),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.02),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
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
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                      borderRadius: BorderRadius.circular(6),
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
                                  icon: const Icon(Icons.delete_outline),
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
    );
  }
}
