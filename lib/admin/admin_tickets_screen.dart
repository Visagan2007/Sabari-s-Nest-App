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
    // Only show the full-screen spinner on the very first load; refreshes keep
    // the current list on screen.
    if (_tickets.isEmpty) setState(() => _isLoading = true);
    
    try {
      final res = await _supabase
          .from('tickets')
          .select('id, display_id, title, status, priority, created_at, categories(name), profiles:student_id(name, room_no)')
          .not('status', 'in', '(Resolved,Closed,resolved,closed)')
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
    _openCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'open';
    }).length;
    _inProgressCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'in progress' || s == 'assigned';
    }).length;
  }

  Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'open': return ThemeColors.ink500;
      case 'assigned':
      case 'in progress': return ThemeColors.statusInfo;
      case 'resolved':
      case 'closed': return ThemeColors.brand700;
      case 'rejected': return ThemeColors.statusDanger;
      case 'on hold': return ThemeColors.statusWarning;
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
                            final s = (t['status'] ?? '').toString().toLowerCase();
                            final p = (t['priority'] ?? '').toString().toLowerCase();
                            if (_statusFilter == 'Urgent') return p == 'urgent' || p == 'high';
                            if (_statusFilter == 'In Progress') return s == 'in progress' || s == 'assigned';
                            if (_statusFilter == 'Open') return s == 'open';
                            return s == _statusFilter.toLowerCase();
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
    final status = ticket['status']?.toString() ?? 'Open';
    final priority = ticket['priority']?.toString() ?? 'Medium';
    final displayId = ticket['display_id']?.toString() ?? 'TKT-0000';
    final profile = ticket['profiles'] is Map ? ticket['profiles'] as Map : null;
    final category = ticket['categories'] is Map ? ticket['categories'] as Map : null;
    final studentName = profile?['name']?.toString() ?? 'Student';
    final studentRoom = profile?['room_no']?.toString() ?? '?';
    final catName = category?['name']?.toString() ?? 'Ticket';
    final createdAt = DateTime.tryParse(ticket['created_at']?.toString() ?? '');
    final timeAgo = createdAt != null ? _getTimeAgo(createdAt) : '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: BouncingButton(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => AdminTicketDetailScreen(ticketId: ticket['id'].toString()),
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
              Text(ticket['title']?.toString() ?? 'Untitled', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ThemeColors.ink900), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.person, size: 14, color: ThemeColors.ink500),
                  const SizedBox(width: 4),
                  Flexible(child: Text('$studentName (Room $studentRoom)', style: TextStyle(color: ThemeColors.ink500, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 12),
                  Icon(Icons.category, size: 14, color: ThemeColors.ink500),
                  const SizedBox(width: 4),
                  Flexible(child: Text(catName, style: TextStyle(color: ThemeColors.ink500, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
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
    final diff = TimeService.nowUtc().difference(date);
    if (diff.inDays > 1) return '${diff.inDays}d';
    if (diff.inDays == 1) return '1d';
    if (diff.inHours > 0) return '${diff.inHours}h';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m';
    return 'now';
  }
}
