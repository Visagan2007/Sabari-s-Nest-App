import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/state/load_state.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../core/network/app_failure.dart';
import '../core/network/app_error_handler.dart';
import '../shared/widgets/app_avatar.dart';
import '../features/tickets/ticket_activity_panel.dart';

class AdminTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const AdminTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<AdminTicketDetailScreen> createState() =>
      _AdminTicketDetailScreenState();
}

class _AdminTicketDetailScreenState extends State<AdminTicketDetailScreen> {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();
  final _actionState = LoadStateController();
  bool _requiresTicketRefresh = false;
  int _ticketAmbiguityRevision = 0;
  bool _isUpdating = false;
  late final _refresh = RefreshCoordinator(_loadData);
  Map<String, dynamic>? _ticket;
  int _activityRevision = 0;
  RealtimeChannel? _ticketChannel;

  @override
  void initState() {
    super.initState();
    _fetchData();
    _setupRealtime();
  }

  void _setupRealtime() {
    _ticketChannel = _supabase
        .channel('admin_ticket_detail_${widget.ticketId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.ticketId,
          ),
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ticket_activity',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ticket_id',
            value: widget.ticketId,
          ),
          callback: (_) => _refresh.schedule(),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _refresh.schedule();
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
    _actionState.dispose();
    _refresh.dispose();
    if (_ticketChannel != null) {
      _supabase.removeChannel(_ticketChannel!);
    }
    super.dispose();
  }

  static const _statuses = [
    'Open',
    'Assigned',
    'In Progress',
    'Resolved',
    'Closed',
    'On Hold',
    'Rejected',
  ];
  static const _priorities = ['Low', 'Medium', 'High', 'Urgent'];

  /// Maps a DB value onto one of [options] case-insensitively so the
  /// DropdownButton never receives a value that isn't in its item list.
  static String _canonical(dynamic raw, List<String> options, String fallback) {
    final v = raw?.toString().trim().toLowerCase();
    for (final o in options) {
      if (o.toLowerCase() == v) return o;
    }
    return fallback;
  }

  Future<void> _fetchData() => _refresh.refresh();

  Future<void> _loadData() async {
    if (!mounted) return;
    _loadState.begin();
    final ambiguityAtStart = _ticketAmbiguityRevision;

    try {
      final ticketRes = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, status, priority, location, created_at, categories(name), profiles:student_id(name, room_no, phone, avatar_url)',
          )
          .eq('id', widget.ticketId)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (mounted) {
        setState(() {
          _ticket = ticketRes;
          _activityRevision++;
          if (ambiguityAtStart == _ticketAmbiguityRevision) {
            _requiresTicketRefresh = false;
          }
        });
        _loadState.succeed(empty: _ticket == null);
      }
    } catch (e) {
      if (mounted) _loadState.fail(e);
    }
  }

  Future<void> _logActivity(
    String field,
    dynamic oldValue,
    dynamic value,
  ) async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      await _supabase
          .from('ticket_activity')
          .insert({
            'ticket_id': widget.ticketId,
            'actor_id': user.id,
            'action': '${field}_changed',
            'old_value': oldValue?.toString(),
            'new_value': value?.toString(),
          })
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      reportAppError(e, source: 'Ticket activity');
    }
  }

  Future<void> _updateTicket(String field, dynamic value) async {
    if (!mounted ||
        _isUpdating ||
        _requiresTicketRefresh ||
        !_loadState.hasLoaded ||
        _ticket == null) {
      return;
    }
    final oldValue = _ticket?[field];
    if (oldValue?.toString() == value?.toString()) return;
    setState(() => _isUpdating = true);
    _actionState.begin();
    try {
      await _supabase
          .from('tickets')
          .update({field: value})
          .eq('id', widget.ticketId)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));
      _actionState.succeed();
      await _logActivity(field, oldValue, value);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ticket updated successfully.')),
        );
      }

      if (field == 'status' && (value == 'Resolved' || value == 'Closed')) {
        if (mounted) Navigator.pop(context);
        return;
      }

      await _fetchData();
    } catch (e) {
      if (mounted) {
        _actionState.fail(e);
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() {
            _requiresTicketRefresh = true;
            _ticketAmbiguityRevision++;
          });
        }
        showActionFailure(context, e, fallback: 'Could not update the ticket.');
        await _fetchData();
      }
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Open':
        return ThemeColors.ink500;
      case 'Assigned':
      case 'In Progress':
        return ThemeColors.statusInfo;
      case 'Resolved':
      case 'Closed':
        return ThemeColors.brand700;
      case 'Rejected':
        return ThemeColors.statusDanger;
      case 'On Hold':
        return ThemeColors.statusWarning;
      default:
        return ThemeColors.ink500;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ticket == null) {
      return Scaffold(
        backgroundColor: ThemeColors.surface,
        appBar: AppBar(backgroundColor: ThemeColors.surface, elevation: 0),
        body: LoadStateView(
          state: _loadState,
          onRetry: _fetchData,
          loadingLabel: 'Loading ticket…',
          empty: AppEmptyState(
            title: 'Ticket not found.',
            message: 'It may have been removed.',
            onAction: _fetchData,
            actionLabel: 'Refresh',
          ),
          child: const SizedBox.shrink(),
        ),
      );
    }

    final displayId = _ticket!['display_id']?.toString() ?? 'TKT-0000';
    final status = _canonical(_ticket!['status'], _statuses, 'Open');
    final priority = _canonical(_ticket!['priority'], _priorities, 'Medium');
    final profile = _ticket!['profiles'] is Map
        ? _ticket!['profiles'] as Map
        : null;
    final category = _ticket!['categories'] is Map
        ? _ticket!['categories'] as Map
        : null;
    final studentName = profile?['name']?.toString() ?? 'Unknown';
    final studentRoom = profile?['room_no']?.toString() ?? '?';
    final studentAvatar = profile?['avatar_url']?.toString();
    final catName = category?['name']?.toString() ?? 'Other';
    final title = _ticket!['title']?.toString() ?? 'Untitled';
    final description =
        _ticket!['description']?.toString() ?? 'No description provided.';

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        title: Text(
          'Manage $displayId',
          style: TextStyle(
            color: ThemeColors.ink900,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        iconTheme: IconThemeData(color: ThemeColors.ink900),
      ),
      body: LoadStateView(
        state: _loadState,
        onRetry: _fetchData,
        loadingLabel: 'Loading ticket…',
        child: Column(
          children: [
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _isUpdating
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
              child: _requiresTicketRefresh
                  ? MotionPress(
                      child: TextButton(
                        onPressed: _fetchData,
                        child: const Text(
                          'Refresh ticket before changing it again',
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isDesktop = constraints.maxWidth > 800;

                  final mainContent = Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MotionEntrance(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.ink900,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Icon(
                                    Icons.category,
                                    size: 14,
                                    color: ThemeColors.ink500,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      catName,
                                      style: TextStyle(
                                        color: ThemeColors.ink500,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),

                              // Student Info
                              MotionEntrance(
                                index: 1,
                                child: Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: ThemeColors.surface0,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: ThemeColors.borderCard,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      AppAvatar(
                                        imageUrl: studentAvatar,
                                        name: studentName,
                                        backgroundColor: ThemeColors.brand700
                                            .withValues(alpha: 0.2),
                                        foregroundColor: ThemeColors.brand700,
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              studentName,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 16,
                                                color: ThemeColors.ink900,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              'Room $studentRoom',
                                              style: TextStyle(
                                                color: ThemeColors.ink500,
                                                fontSize: 13,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),

                              Text(
                                'Description',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: ThemeColors.ink900,
                                ),
                              ),
                              const SizedBox(height: 8),
                              MotionEntrance(
                                index: 2,
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: ThemeColors.cardColor,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: ThemeColors.borderCard,
                                    ),
                                  ),
                                  child: Text(
                                    description,
                                    style: TextStyle(
                                      color: ThemeColors.ink700,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 24),
                              TicketActivityPanel(
                                ticketId: widget.ticketId,
                                revision: _activityRevision,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );

                  final sidebarContent = MotionEntrance(
                    index: 3,
                    child: Container(
                      width: isDesktop ? 320 : double.infinity,
                      decoration: BoxDecoration(
                        border: isDesktop
                            ? Border(
                                left: BorderSide(color: ThemeColors.borderCard),
                              )
                            : Border(
                                bottom: BorderSide(
                                  color: ThemeColors.borderCard,
                                ),
                              ),
                        color: ThemeColors.surface0,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Actions',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: ThemeColors.ink900,
                              ),
                            ),
                            const SizedBox(height: 24),

                            // Status
                            Text(
                              'Status',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink700,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                color: ThemeColors.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: ThemeColors.borderCard,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: status,
                                  isExpanded: true,
                                  dropdownColor: ThemeColors.surface,
                                  items: _statuses.map((s) {
                                    return DropdownMenuItem(
                                      value: s,
                                      child: Text(
                                        s,
                                        style: TextStyle(
                                          color: _getStatusColor(s),
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged:
                                      _isUpdating || _requiresTicketRefresh
                                      ? null
                                      : (val) {
                                          if (val != null) {
                                            _updateTicket('status', val);
                                          }
                                        },
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),

                            // Priority
                            Text(
                              'Priority',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink700,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                color: ThemeColors.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: ThemeColors.borderCard,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: priority,
                                  isExpanded: true,
                                  dropdownColor: ThemeColors.surface,
                                  items: _priorities.map((p) {
                                    return DropdownMenuItem(
                                      value: p,
                                      child: Text(
                                        p,
                                        style: TextStyle(
                                          color: p == 'Urgent'
                                              ? ThemeColors.statusDanger
                                              : ThemeColors.ink900,
                                          fontWeight: p == 'Urgent'
                                              ? FontWeight.bold
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                  onChanged:
                                      _isUpdating || _requiresTicketRefresh
                                      ? null
                                      : (val) {
                                          if (val != null) {
                                            _updateTicket('priority', val);
                                          }
                                        },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );

                  if (isDesktop) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: mainContent),
                        sidebarContent,
                      ],
                    );
                  } else {
                    return Column(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: constraints.maxHeight * 0.5,
                          ),
                          child: sidebarContent,
                        ),
                        Expanded(child: mainContent),
                      ],
                    );
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
