import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/student_read_cache.dart';
import '../core/services/time_service.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../features/tickets/ticket_activity_panel.dart';
import '../features/tickets/ticket_comments_panel.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'tickets/ticket_styles.dart';

class StudentTicketDetailScreen extends StatefulWidget {
  final String ticketId;
  final Map<String, dynamic>? initialTicket;
  final String? initialTicketScope;
  final SupabaseClient? client;

  const StudentTicketDetailScreen({
    super.key,
    required this.ticketId,
    this.initialTicket,
    this.initialTicketScope,
    this.client,
  });

  @override
  State<StudentTicketDetailScreen> createState() =>
      _StudentTicketDetailScreenState();
}

class _StudentTicketDetailScreenState extends State<StudentTicketDetailScreen> {
  static final _submittedFormat = DateFormat('d MMM y, h:mm a');

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;

  final _load = LoadStateController();
  late final String? _ownerId;
  late final String? _ownerScope;
  late final StreamSubscription<AuthState> _authChanges;
  bool _isUpdating = false;
  bool _confirmingCancel = false;
  bool _writeUncertain = false;
  late final _refresh = RefreshCoordinator(_loadTicketDetails);
  Map<String, dynamic>? _ticket;
  int _activityRevision = 0;
  int _commentsRevision = 0;
  RealtimeChannel? _ticketChannel;
  bool _hasSubscribedOnce = false;
  bool _resyncOnJoin = false;
  bool _disposed = false;

  bool get _ownsCurrentSession {
    final session = _supabase.auth.currentSession;
    if (session == null || _ownerId == null || session.user.id != _ownerId) {
      return false;
    }
    if (_ownerScope != null) {
      return StudentReadCache.scopeFor(session) == _ownerScope;
    }
    return true;
  }

  Object get _ownershipFailure => _ownerId == null
      ? const AppSessionExpiredException()
      : const AppPermissionDeniedException();

  @override
  void initState() {
    super.initState();
    final session = _supabase.auth.currentSession;
    _ownerId = session?.user.id;
    _ownerScope = StudentReadCache.scopeFor(session);
    final initialTicket = widget.initialTicket;
    if (_ownerScope != null &&
        _ownerScope == widget.initialTicketScope &&
        initialTicket?['id']?.toString() == widget.ticketId) {
      _ticket = initialTicket;
      _load.seedCached();
    }
    _authChanges = _supabase.auth.onAuthStateChange.listen(
      (_) {
        if (!mounted || _ownsCurrentSession) return;
        setState(() => _ticket = null);
        _load.fail(_ownershipFailure);
      },
      onError: (Object error) =>
          reportAppError(error, source: 'Ticket detail auth events'),
    );
    unawaited(_fetchTicketDetails());
    _setupRealtime();
  }

  void _setupRealtime() {
    _removeRealtimeChannel();
    final user = _supabase.auth.currentUser;
    if (user == null || !_ownsCurrentSession || _disposed) return;

    try {
      late final RealtimeChannel channel;
      channel = _supabase
          .channel('student_ticket_detail_${widget.ticketId}')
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
      _ticketChannel = channel;
      channel.subscribe((status, error) {
        if (error != null) {
          reportAppError(error, source: 'Ticket detail realtime');
        }
        if (!mounted || _disposed || !identical(_ticketChannel, channel)) {
          return;
        }
        switch (status) {
          case RealtimeSubscribeStatus.subscribed:
            if (_hasSubscribedOnce ||
                _resyncOnJoin ||
                _load.phase == LoadPhase.failed) {
              _refresh.schedule();
            }
            _hasSubscribedOnce = true;
            _resyncOnJoin = false;
          case RealtimeSubscribeStatus.channelError:
          case RealtimeSubscribeStatus.timedOut:
          case RealtimeSubscribeStatus.closed:
            _resyncOnJoin = true;
        }
      });
    } catch (error) {
      reportAppError(error, source: 'Ticket detail realtime setup');
    }
  }

  void _removeRealtimeChannel([SupabaseClient? client]) {
    final channel = _ticketChannel;
    _ticketChannel = null;
    _hasSubscribedOnce = false;
    _resyncOnJoin = false;
    if (channel != null) {
      try {
        unawaited(
          (client ?? _supabase)
              .removeChannel(channel)
              .then<void>((_) {})
              .catchError((Object error) {
                reportAppError(error, source: 'Ticket detail realtime cleanup');
              }),
        );
      } catch (error) {
        reportAppError(error, source: 'Ticket detail realtime cleanup');
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(StudentTicketDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ticketId != widget.ticketId ||
        oldWidget.client != widget.client) {
      _removeRealtimeChannel(oldWidget.client ?? Supabase.instance.client);
      _load.reset();
      _ticket = null;
      _writeUncertain = false;
      _setupRealtime();
      unawaited(_fetchTicketDetails());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _refresh.dispose();
    _load.dispose();
    unawaited(
      _authChanges.cancel().catchError((Object error) {
        reportAppError(error, source: 'Ticket detail auth cancel');
      }),
    );
    _removeRealtimeChannel();
    super.dispose();
  }

  Future<void> _fetchTicketDetails() => _refresh.refresh();

  Future<void> _loadTicketDetails() async {
    if (!mounted) return;
    _load.begin();

    try {
      final user = _supabase.auth.currentUser;
      if (user == null || !_ownsCurrentSession) {
        throw _ownershipFailure;
      }
      final ticketRes = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, status, priority, location, created_at, categories(name)',
          )
          .eq('id', widget.ticketId)
          .eq('student_id', user.id)
          .maybeSingle()
          .retry(enabled: false)
          .timeout(StudentReadCache.requestTimeout);

      if (mounted) {
        if (!_ownsCurrentSession) {
          _load.fail(_ownershipFailure);
          return;
        }
        setState(() {
          _ticket = ticketRes;
          _activityRevision++;
          _commentsRevision++;
          _writeUncertain = false;
        });
        _load.succeed(empty: ticketRes == null);
      }
    } catch (e) {
      if (mounted) _load.fail(_ownsCurrentSession ? e : _ownershipFailure);
    }
  }

  Future<void> _confirmAndCloseTicket(String ticketTitle) async {
    if (_confirmingCancel ||
        _isUpdating ||
        _writeUncertain ||
        _load.hasCachedSnapshot ||
        !mounted) {
      return;
    }
    final user = _supabase.auth.currentUser;
    if (user == null || !_ownsCurrentSession) {
      showAppFailure(context, _ownershipFailure);
      return;
    }
    final previousStatus = _ticket?['status']?.toString();
    if (previousStatus?.trim().toLowerCase() != 'open') return;

    _confirmingCancel = true;
    bool? confirm;
    try {
      confirm = await showMotionDialog<bool>(
        context: context,
        builder: (ctx) {
          final palette = AppPalette.of(ctx);
          return AlertDialog(
            backgroundColor: palette.surface0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(
              'Cancel Ticket?',
              style: TextStyle(
                color: palette.ink900,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            content: SingleChildScrollView(
              child: Text(
                'Are you sure you want to cancel ticket "$ticketTitle"? This action will close the request.',
                style: TextStyle(color: palette.ink700, fontSize: 14),
              ),
            ),
            actions: [
              MotionPress(
                enabled: true,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(
                    'Keep Ticket',
                    style: TextStyle(
                      color: palette.ink700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              MotionPress(
                enabled: true,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.statusDanger,
                    foregroundColor: palette.isDark
                        ? const Color(0xFF2B0B0A)
                        : Colors.white,
                    elevation: 0,
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Yes, Cancel',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          );
        },
      );
    } finally {
      _confirmingCancel = false;
    }

    if (confirm == true && mounted) {
      await _changeStatus('Closed');
    }
  }

  Future<void> _changeStatus(String newStatus) async {
    final user = _supabase.auth.currentUser;
    if (user == null || !_ownsCurrentSession) {
      showAppFailure(context, _ownershipFailure);
      return;
    }
    final previousStatus = _ticket?['status']?.toString();
    if (_isUpdating ||
        _writeUncertain ||
        _load.hasCachedSnapshot ||
        newStatus != 'Closed' ||
        previousStatus?.trim().toLowerCase() != 'open') {
      return;
    }
    setState(() => _isUpdating = true);
    try {
      await _supabase
          .from('tickets')
          .update({'status': newStatus})
          .eq('id', widget.ticketId)
          .eq('student_id', user.id)
          .eq('status', previousStatus!)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));
      if (!_ownsCurrentSession) return;
      try {
        await _supabase
            .from('ticket_activity')
            .insert({
              'ticket_id': widget.ticketId,
              'actor_id': user.id,
              'action': 'status_changed',
              'new_value': newStatus,
            })
            .timeout(const Duration(seconds: 15));
      } catch (_) {}
      if (mounted && _ownsCurrentSession) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Ticket cancelled.')));
        if (Navigator.canPop(context)) {
          Navigator.pop(context, true);
        } else {
          unawaited(_fetchTicketDetails());
        }
      }
    } catch (e) {
      if (mounted && _ownsCurrentSession) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() => _writeUncertain = true);
        }
        showActionFailure(
          context,
          e,
          fallback:
              'Could not update this ticket. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isUpdating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _load,
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final palette = AppPalette.of(context);
    final toolbarHeight =
        (MediaQuery.textScalerOf(context).scale(24) * 1.45 + 16).clamp(
          kToolbarHeight,
          double.infinity,
        );

    if (!_load.hasLoaded || _ticket == null) {
      return Scaffold(
        backgroundColor: palette.surface,
        appBar: AppBar(
          toolbarHeight: toolbarHeight,
          backgroundColor: palette.surface0,
          foregroundColor: palette.ink900,
          title: const Text(
            'Ticket details',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          elevation: 0,
        ),
        body: SafeArea(
          top: false,
          child: LoadStateView(
            state: _load,
            onRetry: _fetchTicketDetails,
            loadingLabel: 'Loading ticket…',
            empty: AppEmptyState(
              title: 'Ticket not found',
              message: 'This request may have been removed or closed.',
              onAction: _fetchTicketDetails,
              actionLabel: 'Refresh',
            ),
            child: const SizedBox.shrink(),
          ),
        ),
      );
    }

    final status = nonEmptyTicketText(_ticket!['status']) ?? 'Open';
    final displayId = formatTicketDisplayId(_ticket!);
    final priority = nonEmptyTicketText(_ticket!['priority']) ?? 'Medium';
    final s = status.toLowerCase();
    final p = priority.toLowerCase();
    final category = _ticket!['categories'];
    final catName = category is Map
        ? (nonEmptyTicketText(category['name']) ?? 'Other')
        : 'Other';
    final title =
        nonEmptyTicketText(_ticket!['title']) ?? 'Maintenance Request';
    final location = nonEmptyTicketText(_ticket!['location']) ?? 'Hostel';
    final description =
        nonEmptyTicketText(_ticket!['description']) ??
        'No additional description provided.';
    final createdAtIst = TimeService.parseIst(_ticket!['created_at']);
    final submittedLabel = createdAtIst == null
        ? null
        : _submittedFormat.format(createdAtIst);
    final statusColor = ticketStatusColor(palette, status);
    final priorityColor = ticketPriorityColor(palette, priority);

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        toolbarHeight: toolbarHeight,
        backgroundColor: palette.surface0,
        elevation: 1,
        title: Text(
          displayId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.ink900,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        iconTheme: IconThemeData(color: palette.ink900),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: LoadStateView(
              state: _load,
              onRetry: _fetchTicketDetails,
              loadingLabel: 'Loading ticket…',
              child: RefreshIndicator(
                onRefresh: _fetchTicketDetails,
                color: palette.brand700,
                backgroundColor: palette.surface0,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      MotionEntrance(
                        index: 0,
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  status,
                                  style: TextStyle(
                                    color: statusColor,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              if (p == 'urgent' || p == 'high')
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: priorityColor.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    priority,
                                    style: TextStyle(
                                      color: priorityColor,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: palette.ink900,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Details block
                      MotionEntrance(
                        index: 1,
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: palette.surface0,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: palette.borderCard),
                          ),
                          child: Column(
                            children: [
                              _buildDetailRow(
                                palette,
                                Icons.category,
                                'Category',
                                catName,
                              ),
                              const Divider(height: 24),
                              _buildDetailRow(
                                palette,
                                Icons.location_on,
                                'Location',
                                location,
                              ),
                              if (submittedLabel != null) ...[
                                const Divider(height: 24),
                                _buildDetailRow(
                                  palette,
                                  Icons.schedule_rounded,
                                  'Submitted',
                                  submittedLabel,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // Description
                      MotionEntrance(
                        index: 2,
                        child: Text(
                          'Description',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: palette.ink900,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      MotionEntrance(
                        index: 3,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: palette.cardColor,
                            borderRadius: BorderRadius.circular(16),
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
                      const SizedBox(height: 28),

                      // Uncertain write feedback
                      if (_writeUncertain) ...[
                        Semantics(
                          liveRegion: true,
                          container: true,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: palette.pink100,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: palette.statusDanger.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Could not confirm cancellation. Refresh to check this ticket before trying again.',
                                  style: TextStyle(
                                    color: palette.ink900,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                MotionPress(
                                  enabled: true,
                                  child: TextButton(
                                    onPressed: _fetchTicketDetails,
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                      foregroundColor: palette.statusDanger,
                                    ),
                                    child: const Text('Refresh ticket'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Actions (Open tickets only)
                      if (s == 'open' && !_load.hasCachedSnapshot) ...[
                        Center(
                          child: MotionPress(
                            enabled: !_isUpdating && !_writeUncertain,
                            child: TextButton(
                              onPressed: _isUpdating || _writeUncertain
                                  ? null
                                  : () => _confirmAndCloseTicket(title),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                              child: Text(
                                _isUpdating ? 'Cancelling…' : 'Cancel Ticket',
                                style: TextStyle(
                                  color: (_isUpdating || _writeUncertain)
                                      ? palette.ink500
                                      : palette.statusDanger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_load.hasCachedSnapshot)
                        Semantics(
                          liveRegion: true,
                          container: true,
                          child: Text(
                            'Connect to see the latest ticket activity.',
                            style: TextStyle(
                              color: palette.ink700,
                              fontSize: 13,
                            ),
                          ),
                        )
                      else ...[
                        TicketActivityPanel(
                          ticketId: widget.ticketId,
                          revision: _activityRevision,
                          client: widget.client,
                        ),
                        const SizedBox(height: 16),
                        TicketCommentsPanel(
                          ticketId: widget.ticketId,
                          isStaff: false,
                          canReply: s != 'closed' && s != 'rejected',
                          revision: _commentsRevision,
                          client: widget.client,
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
    );
  }

  Widget _buildDetailRow(
    AppPalette palette,
    IconData icon,
    String label,
    String value,
  ) {
    return Row(
      children: [
        Icon(icon, size: 20, color: palette.ink500),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(color: palette.ink500, fontSize: 12),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: palette.ink900,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
