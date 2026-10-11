import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';
import '../shared/refresh_coordinator.dart';

class StudentTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const StudentTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<StudentTicketDetailScreen> createState() => _StudentTicketDetailScreenState();
}

class _StudentTicketDetailScreenState extends State<StudentTicketDetailScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  late final _refresh = RefreshCoordinator(_loadTicketDetails);
  Map<String, dynamic>? _ticket;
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
        .subscribe();
  }

  @override
  void dispose() {
    _refresh.dispose();
    if (_ticketChannel != null) {
      _supabase.removeChannel(_ticketChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchTicketDetails() => _refresh.refresh();

  Future<void> _loadTicketDetails() async {
    if (!mounted) return;
    if (_ticket == null) {
      setState(() => _isLoading = true);
    }

    try {
      final ticketRes = await _supabase
          .from('tickets')
          .select('id, display_id, title, description, status, priority, location, created_at, categories(name)')
          .eq('id', widget.ticketId)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _ticket = ticketRes;
        });
      }
    } catch (e) {
      debugPrint('Error fetching ticket details: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _changeStatus(String newStatus) async {
    try {
      final s = newStatus.trim().toLowerCase();
      if (s == 'resolved' || s == 'closed') {
        await _supabase.from('tickets').update({'status': newStatus}).eq('id', widget.ticketId).select('id').single();
        final user = _supabase.auth.currentUser;
        if (user != null) {
          try {
            await _supabase.from('ticket_activity').insert({
              'ticket_id': widget.ticketId,
              'actor_id': user.id,
              'action': 'status_changed',
              'new_value': newStatus,
            });
          } catch (_) {}
        }
        if (mounted) {
          Navigator.pop(context);
        }
        return;
      }

      await _supabase.from('tickets').update({'status': newStatus}).eq('id', widget.ticketId).select('id').single();
      
      final user = _supabase.auth.currentUser;
      if (user != null) {
        try {
          await _supabase.from('ticket_activity').insert({
            'ticket_id': widget.ticketId,
            'actor_id': user.id,
            'action': 'status_changed',
            'new_value': newStatus,
          });
        } catch (_) {}
      }
      
      await _fetchTicketDetails();
    } catch (e) {
      debugPrint('Error changing status: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update ticket: $e')),
        );
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'open': return const Color(0xFFF59E0B);
      case 'assigned':
      case 'in progress': return const Color(0xFF0284C7);
      case 'resolved':
      case 'closed': return const Color(0xFF10B981);
      case 'rejected': return ThemeColors.statusDanger;
      case 'on hold': return ThemeColors.statusWarning;
      default: return ThemeColors.ink500;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _ticket == null) {
      return Scaffold(
        backgroundColor: ThemeColors.surface,
        appBar: AppBar(backgroundColor: ThemeColors.surface, elevation: 0),
        body: Center(child: CircularProgressIndicator(color: ThemeColors.brand700)),
      );
    }

    if (_ticket == null) {
      return Scaffold(
        backgroundColor: ThemeColors.surface,
        appBar: AppBar(backgroundColor: ThemeColors.surface, elevation: 0),
        body: Center(child: Text("Ticket not found.", style: TextStyle(color: ThemeColors.ink500))),
      );
    }

    final status = (_ticket!['status'] ?? 'Open').toString();
    final rawDisplayId = _ticket!['display_id']?.toString().trim();
    final displayId = (rawDisplayId != null && rawDisplayId.isNotEmpty)
        ? rawDisplayId
        : (_ticket!['id'] != null
            ? 'TKT-${_ticket!['id'].toString().substring(0, 6).toUpperCase()}'
            : 'TKT-0000');
    final priority = (_ticket!['priority'] ?? 'Medium').toString();
    final s = status.trim().toLowerCase();
    final p = priority.trim().toLowerCase();
    final catName = _ticket!['categories'] != null ? (_ticket!['categories']['name'] ?? 'Other').toString() : 'Other';
    final title = _ticket!['title']?.toString() ?? 'Maintenance Request';
    final location = _ticket!['location']?.toString() ?? 'Hostel';
    final description = _ticket!['description']?.toString() ?? 'No additional description provided.';

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        title: Text(displayId, style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        iconTheme: IconThemeData(color: ThemeColors.ink900),
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: _getStatusColor(status).withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                        child: Text(status, style: TextStyle(color: _getStatusColor(status), fontWeight: FontWeight.bold)),
                      ),
                      if (p == 'urgent' || p == 'high')
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: ThemeColors.statusDanger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                          child: Text(priority, style: TextStyle(color: ThemeColors.statusDanger, fontWeight: FontWeight.bold)),
                        )
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                  const SizedBox(height: 16),
                  
                  // Details block
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ThemeColors.borderCard),
                    ),
                    child: Column(
                      children: [
                        _buildDetailRow(Icons.category, 'Category', catName),
                        const Divider(height: 24),
                        _buildDetailRow(Icons.location_on, 'Location', location),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Description
                  Text('Description', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: ThemeColors.cardColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ThemeColors.borderCard),
                    ),
                    child: Text(description, style: TextStyle(color: ThemeColors.ink700, height: 1.5)),
                  ),
                  const SizedBox(height: 32),

                  // Actions
                  if (s == 'open') ...[
                    Center(
                      child: TextButton(
                        onPressed: () => _changeStatus('Closed'),
                        child: Text("Cancel Ticket", style: TextStyle(color: ThemeColors.statusDanger)),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 20, color: ThemeColors.ink500),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.w600, fontSize: 14)),
          ],
        )
      ],
    );
  }
}
