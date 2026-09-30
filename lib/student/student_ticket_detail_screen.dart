import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';

class StudentTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const StudentTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<StudentTicketDetailScreen> createState() => _StudentTicketDetailScreenState();
}

class _StudentTicketDetailScreenState extends State<StudentTicketDetailScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  Map<String, dynamic>? _ticket;

  @override
  void initState() {
    super.initState();
    _fetchTicketDetails();
  }

  Future<void> _fetchTicketDetails() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    try {
      final ticketRes = await _supabase
          .from('tickets')
          .select('*, categories(name)')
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
      await _supabase.from('tickets').update({'status': newStatus}).eq('id', widget.ticketId);
      
      final user = _supabase.auth.currentUser!;
      await _supabase.from('ticket_activity').insert({
        'ticket_id': widget.ticketId,
        'actor_id': user.id,
        'action': 'status_changed',
        'new_value': newStatus,
      });
      
      await _fetchTicketDetails();
    } catch (e) {
      debugPrint('Error changing status: $e');
    }
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Open': return ThemeColors.ink500;
      case 'Assigned':
      case 'In Progress': return ThemeColors.statusInfo;
      case 'Resolved':
      case 'Closed': return ThemeColors.brand700;
      case 'Rejected': return ThemeColors.statusDanger;
      case 'On Hold': return ThemeColors.statusWarning;
      default: return ThemeColors.ink500;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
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

    final status = _ticket!['status'] as String;
    final displayId = _ticket!['display_id'] ?? 'TKT-0000';
    final priority = _ticket!['priority'] as String;
    final catName = _ticket!['categories'] != null ? _ticket!['categories']['name'] : 'Other';
    final bool canComment = status != 'Closed' && status != 'Rejected';
    final bool canClose = status == 'Resolved' || status == 'Open';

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
                        decoration: BoxDecoration(color: _getStatusColor(status).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                        child: Text(status, style: TextStyle(color: _getStatusColor(status), fontWeight: FontWeight.bold)),
                      ),
                      if (priority == 'Urgent' || priority == 'High')
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: ThemeColors.statusDanger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Text(priority, style: TextStyle(color: ThemeColors.statusDanger, fontWeight: FontWeight.bold)),
                        )
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(_ticket!['title'], style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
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
                        _buildDetailRow(Icons.location_on, 'Location', _ticket!['location']),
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
                    child: Text(_ticket!['description'], style: TextStyle(color: ThemeColors.ink700, height: 1.5)),
                  ),
                  const SizedBox(height: 32),

                  // Actions
                  if (status == 'Resolved') ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: ThemeColors.brand700.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
                      child: Column(
                        children: [
                          Text("Has this issue been completely resolved?", style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () => _changeStatus('Reopened'),
                                  style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.surface, foregroundColor: ThemeColors.ink900),
                                  child: const Text('No, Reopen'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () => _changeStatus('Closed'),
                                  style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.brand700, foregroundColor: Colors.white),
                                  child: const Text('Yes, Close'),
                                ),
                              ),
                            ],
                          )
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                  if (status == 'Open') ...[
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
