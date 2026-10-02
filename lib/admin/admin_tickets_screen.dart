import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import 'admin_ticket_detail_screen.dart';

class AdminTicketsScreen extends StatefulWidget {
  const AdminTicketsScreen({super.key});

  @override
  State<AdminTicketsScreen> createState() => _AdminTicketsScreenState();
}

class _AdminTicketsScreenState extends State<AdminTicketsScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _tickets = [];
  String _statusFilter = 'All'; 
  int _openCount = 0;
  int _inProgressCount = 0;

  @override
  void initState() {
    super.initState();
    _fetchTickets();
  }

  Future<void> _fetchTickets() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    
    try {
      final res = await _supabase
          .from('tickets')
          .select('id, display_id, title, status, priority, created_at, categories(name), profiles:student_id(name, room_no)')
          .neq('status', 'Resolved')
          .neq('status', 'Closed')
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _tickets = List<Map<String, dynamic>>.from(res);
          _calculateStats();
        });
      }
    } catch (e) {
      debugPrint('Error fetching admin tickets: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _calculateStats() {
    _openCount = _tickets.where((t) => t['status'] == 'Open').length;
    _inProgressCount = _tickets.where((t) => t['status'] == 'In Progress' || t['status'] == 'Assigned').length;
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
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading 
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : RefreshIndicator(
              onRefresh: _fetchTickets,
              color: ThemeColors.brand700,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Ticket Management', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                      ],
                    ),
                    const SizedBox(height: 24),
                    
                    // Stats Row
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildStatCard('Open', _openCount, ThemeColors.ink500),
                          const SizedBox(width: 12),
                          _buildStatCard('In Progress', _inProgressCount, ThemeColors.statusInfo),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    
                    // Filter Bar
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterChip('All'),
                          const SizedBox(width: 8),
                          _buildFilterChip('Open'),
                          const SizedBox(width: 8),
                          _buildFilterChip('In Progress'),
                          const SizedBox(width: 8),
                          _buildFilterChip('Urgent'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    
                    // List
                    if (_tickets.isEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(40.0),
                          child: Text("No tickets found.", style: TextStyle(color: ThemeColors.ink500, fontSize: 16)),
                        ),
                      )
                    // H5 Fix: Use ListView.builder for virtualized rendering
                    // instead of spread operator which eagerly builds all cards.
                    else
                      Builder(
                        builder: (context) {
                          final filtered = _tickets.where((t) {
                            if (_statusFilter == 'All') return true;
                            if (_statusFilter == 'Urgent') return t['priority'] == 'Urgent';
                            if (_statusFilter == 'In Progress') return t['status'] == 'In Progress' || t['status'] == 'Assigned';
                            return t['status'] == _statusFilter;
                          }).toList();
                          return ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: filtered.length,
                            itemBuilder: (context, index) => _buildAdminTicketCard(filtered[index]),
                          );
                        },
                      ),

                    const SizedBox(height: 100),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildStatCard(String title, int count, Color color) {
    return Container(
      width: 140,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ThemeColors.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: ThemeColors.ink500, fontSize: 12, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(count.toString(), style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label) {
    final isSelected = _statusFilter == label;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: ThemeColors.brand700.withValues(alpha: 0.15),
      backgroundColor: ThemeColors.surface0,
      labelStyle: TextStyle(
        color: isSelected ? ThemeColors.brand700 : ThemeColors.ink500,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
      side: BorderSide(color: isSelected ? ThemeColors.brand700 : ThemeColors.borderCard),
      onSelected: (val) {
        if (val) setState(() => _statusFilter = label);
      },
    );
  }

  Widget _buildAdminTicketCard(Map<String, dynamic> ticket) {
    final status = ticket['status'] as String;
    final priority = ticket['priority'] as String;
    final displayId = ticket['display_id'] ?? 'TKT-0000';
    final studentName = (ticket['profiles'] != null && ticket['profiles'] is Map) ? ticket['profiles']['name'] : 'Student';
    final studentRoom = (ticket['profiles'] != null && ticket['profiles'] is Map) ? ticket['profiles']['room_no'] : '?';
    final catName = (ticket['categories'] != null && ticket['categories'] is Map) ? ticket['categories']['name'] : 'Ticket';
    final timeAgo = _getTimeAgo(DateTime.parse(ticket['created_at']));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: BouncingButton(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => AdminTicketDetailScreen(ticketId: ticket['id']),
            ),
          ).then((_) => _fetchTickets()); // Refresh on return
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: ThemeColors.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ThemeColors.borderCard),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(displayId, style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink900, fontSize: 14)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: _getStatusColor(status).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
                        child: Text(status, style: TextStyle(color: _getStatusColor(status), fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                      if (priority == 'Urgent' || priority == 'High')
                        Padding(
                          padding: const EdgeInsets.only(left: 6.0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: ThemeColors.statusDanger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
                            child: Text(priority, style: TextStyle(color: ThemeColors.statusDanger, fontSize: 10, fontWeight: FontWeight.bold)),
                          ),
                        )
                    ],
                  ),
                  Text(timeAgo, style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                ],
              ),
              const SizedBox(height: 12),
              Text(ticket['title'], style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ThemeColors.ink900), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.person, size: 14, color: ThemeColors.ink500),
                  const SizedBox(width: 4),
                  Text('$studentName (Room $studentRoom)', style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                  const SizedBox(width: 12),
                  Icon(Icons.category, size: 14, color: ThemeColors.ink500),
                  const SizedBox(width: 4),
                  Text(catName, style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getTimeAgo(DateTime date) {
    // H6 Fix: Use TimeService.now() for timezone consistency
    final diff = TimeService.now().difference(date);
    if (diff.inDays > 1) return '${diff.inDays}d';
    if (diff.inDays == 1) return '1d';
    if (diff.inHours > 0) return '${diff.inHours}h';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m';
    return 'now';
  }
}
