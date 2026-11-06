import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../core/app_theme.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/app_failure.dart';
import '../shared/app_state_widgets.dart';
import '../shared/load_state.dart';
import '../shared/ticket_activity_panel.dart';

class StudentTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const StudentTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<StudentTicketDetailScreen> createState() =>
      _StudentTicketDetailScreenState();
}

class _StudentTicketDetailScreenState extends State<StudentTicketDetailScreen> {
  final _supabase = Supabase.instance.client;
  final _load = LoadStateController();
  bool _isUpdating = false;
  bool _writeUncertain = false;
  late final _refresh = RefreshCoordinator(_loadTicketDetails);
  Map<String, dynamic>? _ticket;
  int _activityRevision = 0;
  RealtimeChannel? _ticketChannel;

  @override
  void initState() {
    super.initState();
    _fetchTicketDetails();
    _setupRealtime();
  }

  void _setupRealtime() {
    _ticketChannel = _supabase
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
          if (status == RealtimeSubscribeStatus.subscribed) _refresh.schedule();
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
    _load.dispose();
    if (_ticketChannel != null) {
      _supabase.removeChannel(_ticketChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchTicketDetails() => _refresh.refresh();

  Future<void> _loadTicketDetails() async {
    if (!mounted) return;
    _load.begin();

    try {
      final user = _supabase.auth.currentUser;
      if (user == null) throw const AppSessionExpiredException();
      final ticketRes = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, status, priority, location, created_at, categories(name)',
          )
          .eq('id', widget.ticketId)
          .eq('student_id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (mounted) {
        if (_supabase.auth.currentUser?.id != user.id) {
          _load.fail(const AppSessionExpiredException());
          return;
        }
        setState(() {
          _ticket = ticketRes;
          _activityRevision++;
          _writeUncertain = false;
        });
        _load.succeed(empty: ticketRes == null);
      }
    } catch (e) {
      if (mounted) _load.fail(e);
    }
  }

  Future<void> _changeStatus(String newStatus) async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }
    final previousStatus = _ticket?['status']?.toString();
    if (_isUpdating ||
        _writeUncertain ||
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
      if (mounted && _supabase.auth.currentUser?.id == user.id) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Ticket cancelled.')));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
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

  Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'open':
        return const Color(0xFFF59E0B);
      case 'assigned':
      case 'in progress':
        return const Color(0xFF0284C7);
      case 'resolved':
      case 'closed':
        return const Color(0xFF10B981);
      case 'rejected':
        return ThemeColors.statusDanger;
      case 'on hold':
        return ThemeColors.statusWarning;
      default:
        return ThemeColors.ink500;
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
    if (!_load.hasLoaded || _ticket == null) {
      return Scaffold(
        backgroundColor: ThemeColors.surface,
        appBar: AppBar(backgroundColor: ThemeColors.surface, elevation: 0),
        body: LoadStateView(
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
      );
    }

    final status = (_ticket!['status'] ?? 'Open').toString();
    final rawDisplayId = _ticket!['display_id']?.toString().trim();
    final rawId = _ticket!['id']?.toString() ?? '';
    final displayId = (rawDisplayId != null && rawDisplayId.isNotEmpty)
        ? rawDisplayId
        : (rawId.isNotEmpty
              ? 'TKT-${rawId.substring(0, rawId.length < 6 ? rawId.length : 6).toUpperCase()}'
              : 'TKT-0000');
    final priority = (_ticket!['priority'] ?? 'Medium').toString();
    final s = status.trim().toLowerCase();
    final p = priority.trim().toLowerCase();
    final category = _ticket!['categories'];
    final catName = category is Map
        ? (category['name'] ?? 'Other').toString()
        : 'Other';
    final title = _ticket!['title']?.toString() ?? 'Maintenance Request';
    final location = _ticket!['location']?.toString() ?? 'Hostel';
    final description =
        _ticket!['description']?.toString() ??
        'No additional description provided.';

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        title: Text(
          displayId,
          style: TextStyle(
            color: ThemeColors.ink900,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        iconTheme: IconThemeData(color: ThemeColors.ink900),
      ),
      body: LoadStateView(
        state: _load,
        onRetry: _fetchTicketDetails,
        loadingLabel: 'Loading ticket…',
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    MotionEntrance(
                      index: 0,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _getStatusColor(status)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              status,
                              style: TextStyle(
                                color: _getStatusColor(status),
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
                                color: ThemeColors.statusDanger.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                priority,
                                style: TextStyle(
                                  color: ThemeColors.statusDanger,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink900,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Details block
                    MotionEntrance(
                      index: 1,
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: ThemeColors.surface0,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: ThemeColors.borderCard),
                        ),
                        child: Column(
                          children: [
                            _buildDetailRow(
                              Icons.category,
                              'Category',
                              catName,
                            ),
                            const Divider(height: 24),
                            _buildDetailRow(
                              Icons.location_on,
                              'Location',
                              location,
                            ),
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
                          color: ThemeColors.ink900,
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
                          color: ThemeColors.cardColor,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: ThemeColors.borderCard),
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
                    const SizedBox(height: 32),

                    // Actions
                    if (_writeUncertain) ...[
                      const Text(
                        'Could not confirm cancellation. Refresh to check this ticket before trying again.',
                      ),
                      MotionPress(
                        enabled: true,
                        child: TextButton(
                          onPressed: _fetchTicketDetails,
                          child: const Text('Refresh ticket'),
                        ),
                      ),
                    ],
                    if (s == 'open') ...[
                      Center(
                        child: MotionPress(
                          enabled: !_isUpdating && !_writeUncertain,
                          child: TextButton(
                            onPressed: _isUpdating || _writeUncertain
                                ? null
                                : () => _changeStatus('Closed'),
                            child: Text(
                              _isUpdating ? 'Cancelling…' : 'Cancel Ticket',
                              style: TextStyle(color: ThemeColors.statusDanger),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    TicketActivityPanel(
                      ticketId: widget.ticketId,
                      revision: _activityRevision,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: ThemeColors.ink500),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(color: ThemeColors.ink500, fontSize: 12),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: ThemeColors.ink900,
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
