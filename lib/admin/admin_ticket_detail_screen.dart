import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../features/tickets/ticket_activity_panel.dart';
import '../features/tickets/ticket_comments_panel.dart';
import '../shared/widgets/app_avatar.dart';
import '../shared/widgets/app_state_widgets.dart';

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
  int _fetchRevision = 0;
  int _ticketAmbiguityRevision = 0;
  bool _isUpdating = false;
  late final _refresh = RefreshCoordinator(_loadData);
  Map<String, dynamic>? _ticket;
  int _activityRevision = 0;
  int _commentsRevision = 0;
  RealtimeChannel? _ticketChannel;
  RealtimeChannel? _profileChannel;
  String? _subscribedStudentId;

  @override
  void initState() {
    super.initState();
    unawaited(_fetchData());
    _setupTicketRealtime();
  }

  void _subscribeWithReconnect(RealtimeChannel channel) {
    var needsResync = false;
    channel.subscribe((status, _) {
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

  void _setupTicketRealtime() {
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
          callback: (_) {
            if (mounted) _refresh.schedule();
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
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ticket_comments',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ticket_id',
            value: widget.ticketId,
          ),
          callback: (_) {
            if (mounted) setState(() => _commentsRevision++);
          },
        );
    _subscribeWithReconnect(_ticketChannel!);
  }

  void _syncProfileRealtime(String? studentId) {
    final normalized = studentId?.trim() ?? '';
    if (normalized.isEmpty || normalized == _subscribedStudentId) return;
    _subscribedStudentId = normalized;
    final previous = _profileChannel;
    if (previous != null) {
      unawaited(
        _supabase.removeChannel(previous).catchError((Object e, StackTrace s) {
          reportAppError(
            e,
            source: 'Ticket profile realtime cleanup',
            stackTrace: s,
          );
          return '';
        }),
      );
    }
    _profileChannel = _supabase
        .channel('admin_ticket_detail_profile_${widget.ticketId}_$normalized')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: normalized,
          ),
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        );
    _subscribeWithReconnect(_profileChannel!);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  void _removeChannel(RealtimeChannel? channel) {
    if (channel == null) return;
    unawaited(
      _supabase.removeChannel(channel).catchError((Object e, StackTrace s) {
        reportAppError(
          e,
          source: 'Ticket detail realtime cleanup',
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
    _removeChannel(_ticketChannel);
    _removeChannel(_profileChannel);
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
    final revision = ++_fetchRevision;
    final ambiguityAtStart = _ticketAmbiguityRevision;

    try {
      final ticketRes = await _supabase
          .from('tickets')
          .select(
            'id, student_id, display_id, title, description, status, priority, location, created_at, categories(name), profiles:student_id(name, room_no, phone, avatar_url)',
          )
          .eq('id', widget.ticketId)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (!mounted || revision != _fetchRevision) return;
      final profile = ticketRes?['profiles'] is Map
          ? ticketRes!['profiles'] as Map
          : null;
      final studentId =
          ticketRes?['student_id']?.toString() ?? profile?['id']?.toString();
      _syncProfileRealtime(studentId);
      setState(() {
        _ticket = ticketRes;
        _activityRevision++;
        _commentsRevision++;
        if (ambiguityAtStart == _ticketAmbiguityRevision) {
          _requiresTicketRefresh = false;
        }
      });
      _loadState.succeed(empty: _ticket == null);
    } catch (e) {
      if (mounted && revision == _fetchRevision) _loadState.fail(e);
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

  Future<void> _updateTicket(String field, String value) async {
    if (!mounted ||
        _isUpdating ||
        _requiresTicketRefresh ||
        !_loadState.hasLoaded ||
        _ticket == null) {
      return;
    }
    final options = field == 'status' ? _statuses : _priorities;
    final fallback = field == 'status' ? 'Open' : 'Medium';
    final oldRaw = _ticket?[field];
    final oldCanonical = _canonical(oldRaw, options, fallback);
    if (oldCanonical.toLowerCase() == value.trim().toLowerCase()) return;

    setState(() => _isUpdating = true);
    _actionState.begin();
    try {
      var query = _supabase
          .from('tickets')
          .update({field: value})
          .eq('id', widget.ticketId);
      if (oldRaw != null) {
        query = query.eq(field, oldRaw.toString());
      } else {
        query = query.filter(field, 'is', null);
      }
      await query.select('id').single().timeout(const Duration(seconds: 15));

      _actionState.succeed();
      await _logActivity(field, oldRaw ?? oldCanonical, value);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ticket updated successfully.')),
        );
      }

      if (field == 'status' && (value == 'Resolved' || value == 'Closed')) {
        if (mounted && await Navigator.maybePop(context)) return;
      }

      await _fetchData();
    } catch (e) {
      if (!mounted) return;
      _actionState.fail(e);
      if (AppFailure.from(e).isConnectionFailure) {
        setState(() {
          _requiresTicketRefresh = true;
          _ticketAmbiguityRevision++;
        });
        return;
      }
      if (e is PostgrestException && e.code == 'PGRST116') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ticket was updated by someone else. Refreshing latest details.',
            ),
          ),
        );
      } else {
        showActionFailure(context, e, fallback: 'Could not update the ticket.');
      }
      await _fetchData();
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  Future<void> _callResident(String? phone) async {
    final clean = phone?.replaceAll(RegExp(r'[^\d+]'), '') ?? '';
    final digits = clean.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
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

  Color _getStatusColor(AppPalette palette, String status) {
    switch (status) {
      case 'Open':
        return palette.ink500;
      case 'Assigned':
      case 'In Progress':
        return palette.statusInfo;
      case 'Resolved':
      case 'Closed':
        return palette.brand700;
      case 'Rejected':
        return palette.statusDanger;
      case 'On Hold':
        return palette.statusWarning;
      default:
        return palette.ink500;
    }
  }

  Widget _buildActionsPanel(
    AppPalette palette,
    String status,
    String priority, {
    required bool isDesktop,
  }) {
    final actionsDisabled = _isUpdating || _requiresTicketRefresh;
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Actions',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: palette.ink900,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Status',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: palette.ink700,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: 'Ticket status',
          value: status,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.borderCard),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: status,
                isExpanded: true,
                dropdownColor: palette.surface,
                items: _statuses
                    .map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(
                          s,
                          style: TextStyle(
                            color: _getStatusColor(palette, s),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: actionsDisabled
                    ? null
                    : (val) {
                        if (val != null) _updateTicket('status', val);
                      },
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Priority',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: palette.ink700,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: 'Ticket priority',
          value: priority,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.borderCard),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: priority,
                isExpanded: true,
                dropdownColor: palette.surface,
                items: _priorities
                    .map(
                      (p) => DropdownMenuItem(
                        value: p,
                        child: Text(
                          p,
                          style: TextStyle(
                            color: p == 'Urgent'
                                ? palette.statusDanger
                                : palette.ink900,
                            fontWeight: p == 'Urgent'
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: actionsDisabled
                    ? null
                    : (val) {
                        if (val != null) _updateTicket('priority', val);
                      },
              ),
            ),
          ),
        ),
      ],
    );

    if (isDesktop) {
      return MotionEntrance(
        index: 3,
        child: Container(
          width: 320,
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: palette.borderCard)),
            color: palette.surface0,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: controls,
          ),
        ),
      );
    }

    return MotionEntrance(
      index: 3,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.surface0,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.borderCard),
        ),
        child: controls,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (_ticket == null) {
      return Scaffold(
        backgroundColor: palette.surface,
        appBar: AppBar(backgroundColor: palette.surface, elevation: 0),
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
    final studentName = profile?['name']?.toString().trim().isNotEmpty == true
        ? profile!['name'].toString().trim()
        : 'Unknown';
    final rawRoom = profile?['room_no']?.toString().trim() ?? '';
    final studentRoomLabel = rawRoom.isNotEmpty
        ? 'Room $rawRoom'
        : 'Room not assigned';
    final studentPhone = profile?['phone']?.toString().trim();
    final studentAvatar = profile?['avatar_url']?.toString();
    final catName = category?['name']?.toString().trim().isNotEmpty == true
        ? category!['name'].toString().trim()
        : 'Other';
    final location = _ticket!['location']?.toString().trim() ?? '';
    final title = _ticket!['title']?.toString() ?? 'Untitled';
    final description =
        _ticket!['description']?.toString() ?? 'No description provided.';

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        backgroundColor: palette.surface0,
        elevation: 1,
        title: Text(
          'Manage $displayId',
          style: TextStyle(
            color: palette.ink900,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        iconTheme: IconThemeData(color: palette.ink900),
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
                              'Could not confirm the result. Check your connection and refresh before changing it again.',
                              style: TextStyle(
                                color: palette.statusDanger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          MotionPress(
                            child: TextButton(
                              onPressed: _fetchData,
                              child: const Text('Refresh ticket'),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isDesktop = constraints.maxWidth > 800;

                  final mainScroll = SingleChildScrollView(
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
                              color: palette.ink900,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.category,
                                  size: 14,
                                  color: palette.ink500,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    catName,
                                    style: TextStyle(
                                      color: palette.ink500,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (location.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.location_on_outlined,
                                    size: 14,
                                    color: palette.ink500,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      location,
                                      style: TextStyle(
                                        color: palette.ink500,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        MotionEntrance(
                          index: 1,
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: palette.surface0,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: palette.borderCard),
                            ),
                            child: Row(
                              children: [
                                AppAvatar(
                                  imageUrl: studentAvatar,
                                  name: studentName,
                                  backgroundColor: palette.brand700.withValues(
                                    alpha: 0.2,
                                  ),
                                  foregroundColor: palette.brand700,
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
                                          color: palette.ink900,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        studentRoomLabel,
                                        style: TextStyle(
                                          color: palette.ink500,
                                          fontSize: 13,
                                        ),
                                      ),
                                      if (studentPhone != null &&
                                          studentPhone.isNotEmpty)
                                        Text(
                                          studentPhone,
                                          style: TextStyle(
                                            color: palette.ink500,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (studentPhone != null &&
                                    studentPhone.isNotEmpty)
                                  MotionPress(
                                    child: IconButton(
                                      tooltip: 'Call $studentName',
                                      constraints: const BoxConstraints(
                                        minWidth: 48,
                                        minHeight: 48,
                                      ),
                                      onPressed: () =>
                                          _callResident(studentPhone),
                                      icon: Icon(
                                        Icons.call_outlined,
                                        color: palette.brand700,
                                      ),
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
                            color: palette.ink900,
                          ),
                        ),
                        const SizedBox(height: 8),
                        MotionEntrance(
                          index: 2,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: palette.cardColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: palette.borderCard),
                            ),
                            child: Text(
                              description,
                              style: TextStyle(
                                color: palette.ink700,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ),
                        if (!isDesktop) ...[
                          const SizedBox(height: 20),
                          _buildActionsPanel(
                            palette,
                            status,
                            priority,
                            isDesktop: false,
                          ),
                        ],
                        const SizedBox(height: 24),
                        TicketActivityPanel(
                          ticketId: widget.ticketId,
                          revision: _activityRevision,
                        ),
                        const SizedBox(height: 24),
                        TicketCommentsPanel(
                          ticketId: widget.ticketId,
                          isStaff: true,
                          revision: _commentsRevision,
                        ),
                      ],
                    ),
                  );

                  if (isDesktop) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: mainScroll),
                        _buildActionsPanel(
                          palette,
                          status,
                          priority,
                          isDesktop: true,
                        ),
                      ],
                    );
                  }
                  return mainScroll;
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
