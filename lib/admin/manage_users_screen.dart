import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../main.dart'; // To access AppColors
import '../shared/admin_actions_bus.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';
import '../shared/app_failure.dart';
import '../shared/app_error_handler.dart';

class ManageUsersScreen extends StatefulWidget {
  const ManageUsersScreen({super.key});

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
  late final _refresh = RefreshCoordinator(_loadUsers);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;

  @override
  void initState() {
    super.initState();
    _fetchUsers();
    _setupRealtime();
  }

  void _setupRealtime() {
    _adminSub = AdminActionsBus.instance.on('user_deleted').listen((_) {
      _refresh.schedule();
    });

    _realtimeChannel = _supabase
        .channel('admin_manage_users_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _refresh.schedule();
          }
        });
  }

  @override
  void dispose() {
    _loadState.dispose();
    _deleteState.dispose();
    _refresh.dispose();
    _adminSub?.cancel();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchUsers() => _refresh.refresh();

  Future<void> _loadUsers() async {
    if (!mounted) return;
    _loadState.begin();
    final uncertainAtStart = Set<String>.of(_uncertainDeletes);
    try {
      final response = await _supabase
          .from('profiles')
          .select('id, name, phone, guardian_phone, role, avatar_url')
          .inFilter('role', ['student', 'professional'])
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() {
        _users = List<Map<String, dynamic>>.from(response);
        _uncertainDeletes.removeAll(uncertainAtStart);
      });
      _loadState.succeed(empty: _users.isEmpty);
    } catch (e) {
      if (mounted) {
        _loadState.fail(e);
      }
    }
  }

  Future<void> _deleteUser(String userId, String userName) async {
    if (!mounted ||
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
        builder: (context) => AlertDialog(
          title: const Text('Delete Resident?'),
          content: Text(
            'Are you sure you want to permanently delete $userName? This action cannot be undone and will remove all their data.',
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.statusDanger,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Delete'),
              ),
            ),
          ],
        ),
      );

      if (confirm != true || !mounted) return;
      setState(() => _isDeleting = true);
      _deleteState.begin();

      try {
        // Call the RPC function we created in SQL
        await _supabase
            .rpc('delete_user_by_id', params: {'target_user_id': userId})
            .timeout(const Duration(seconds: 15));

        _deleteState.succeed();
        // Broadcast on the shared 'admin_actions' bus so student devices receive user_deleted
        try {
          await AdminActionsBus.instance.broadcast('user_deleted', {
            'user_id': userId,
          });
        } catch (e) {
          reportAppError(e, source: 'Resident deletion notification');
        }

        // Remove from local list
        if (!mounted) return;
        setState(() {
          _users.removeWhere((u) => u['id'] == userId);
        });
        _loadState.seed(empty: _users.isEmpty);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$userName deleted successfully.')),
          );
        }
      } catch (e) {
        if (mounted) {
          _deleteState.fail(e);
          if (AppFailure.from(e).isConnectionFailure) {
            setState(() => _uncertainDeletes.add(userId));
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
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        title: Text(
          'Manage Residents',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: ThemeColors.ink900,
          ),
        ),
        iconTheme: IconThemeData(color: ThemeColors.brand700),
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
                      padding: const EdgeInsets.all(16),
                      sliver: MotionSliverList<Map<String, dynamic>>(
                        items: _users,
                        itemKey: (user) => user['id'].toString(),
                        itemBuilder: (context, user, index) {
                          final name =
                              user['name']?.toString() ?? 'Unknown User';
                          final phone = user['phone']?.toString() ?? 'No phone';
                          final guardianPhone =
                              user['guardian_phone']?.toString() ??
                              'No guardian phone';
                          final role = user['role']?.toString() ?? 'Resident';
                          final avatarUrl = user['avatar_url']?.toString();

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: ThemeColors.cardColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: ThemeColors.isDark
                                    ? const Color(0xFF26322D)
                                    : ThemeColors.surfaceContainer,
                              ),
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
                              leading: CircleAvatar(
                                backgroundColor: ThemeColors.mint100,
                                backgroundImage: avatarUrl != null
                                    ? NetworkImage(avatarUrl)
                                    : null,
                                child: avatarUrl == null
                                    ? Text(
                                        name.isNotEmpty
                                            ? name[0].toUpperCase()
                                            : 'U',
                                        style: TextStyle(
                                          color: ThemeColors.brand700,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      )
                                    : null,
                              ),
                              title: Text(
                                name,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: ThemeColors.ink900,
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
                                        color: ThemeColors.ink500,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          phone,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: ThemeColors.ink700,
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
                                        color: ThemeColors.ink500,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          'Guardian: $guardianPhone',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: ThemeColors.ink700,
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
                                      color: ThemeColors.surface50,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      role.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: ThemeColors.ink500,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              trailing: MotionPress(
                                enabled:
                                    _deletingUsers.isEmpty &&
                                    !_uncertainDeletes.contains(
                                      user['id'].toString(),
                                    ),
                                child: IconButton(
                                  tooltip: 'Delete $name',
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: ThemeColors.statusDanger,
                                  ),
                                  onPressed:
                                      _deletingUsers.isNotEmpty ||
                                          _uncertainDeletes.contains(
                                            user['id'].toString(),
                                          )
                                      ? null
                                      : () => _deleteUser(
                                          user['id'].toString(),
                                          name,
                                        ),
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
