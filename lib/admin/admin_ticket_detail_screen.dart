import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';

class AdminTicketDetailScreen extends StatefulWidget {
  final String ticketId;

  const AdminTicketDetailScreen({super.key, required this.ticketId});

  @override
  State<AdminTicketDetailScreen> createState() => _AdminTicketDetailScreenState();
}

class _AdminTicketDetailScreenState extends State<AdminTicketDetailScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  Map<String, dynamic>? _ticket;

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  Future<void> _fetchData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    try {
      final ticketRes = await _supabase
          .from('tickets')
          .select('id, display_id, title, description, status, priority, location, created_at, categories(name), profiles:student_id(name, room_no, phone, avatar_url)')
          .eq('id', widget.ticketId)
          .maybeSingle();




      if (mounted) {
        setState(() {
          _ticket = ticketRes;
        });
      }
    } catch (e) {
      debugPrint('Error fetching admin ticket details: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _updateTicket(String field, dynamic value) async {
    try {
      if (field == 'status' && (value == 'Resolved' || value == 'Closed')) {
        final oldValue = _ticket![field];
        await _supabase.from('tickets').update({field: value}).eq('id', widget.ticketId);
        final user = _supabase.auth.currentUser!;
        await _supabase.from('ticket_activity').insert({
          'ticket_id': widget.ticketId,
          'actor_id': user.id,
          'action': '${field}_changed',
          'old_value': oldValue?.toString(),
          'new_value': value?.toString(),
        });
        if (mounted) {
          Navigator.pop(context);
        }
        return;
      }

      final oldValue = _ticket![field];
      await _supabase.from('tickets').update({field: value}).eq('id', widget.ticketId);
      
      final user = _supabase.auth.currentUser!;
      await _supabase.from('ticket_activity').insert({
        'ticket_id': widget.ticketId,
        'actor_id': user.id,
        'action': '${field}_changed',
        'old_value': oldValue?.toString(),
        'new_value': value?.toString(),
      });
      
      await _fetchData();
    } catch (e) {
      debugPrint('Error updating ticket: $e');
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

    final displayId = _ticket!['display_id'] ?? 'TKT-0000';
    final status = _ticket!['status'] as String;
    final priority = _ticket!['priority'] as String;
    final studentName = _ticket!['profiles'] != null ? _ticket!['profiles']['name'] : 'Unknown';
    final studentRoom = _ticket!['profiles'] != null ? _ticket!['profiles']['room_no'] : '?';
    final studentAvatar = _ticket!['profiles'] != null ? _ticket!['profiles']['avatar_url'] : null;
    final catName = _ticket!['categories'] != null ? _ticket!['categories']['name'] : 'Other';

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        title: Text('Manage $displayId', style: TextStyle(color: ThemeColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        iconTheme: IconThemeData(color: ThemeColors.ink900),
      ),
      body: LayoutBuilder(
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
                      Text(_ticket!['title'], style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(Icons.category, size: 14, color: ThemeColors.ink500),
                          const SizedBox(width: 6),
                          Text(catName, style: TextStyle(color: ThemeColors.ink500, fontSize: 13, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      const SizedBox(height: 16),
                      
                      // Student Info
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: ThemeColors.surface0, borderRadius: BorderRadius.circular(12), border: Border.all(color: ThemeColors.borderCard)),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: ThemeColors.brand700.withValues(alpha: 0.2), 
                              backgroundImage: studentAvatar != null ? NetworkImage(studentAvatar) : null,
                              child: studentAvatar == null ? Icon(Icons.person, color: ThemeColors.brand700) : null,
                            ),
                            const SizedBox(width: 16),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(studentName, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                                Text('Room $studentRoom', style: TextStyle(color: ThemeColors.ink500, fontSize: 13)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      
                      Text('Description', style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: ThemeColors.cardColor, borderRadius: BorderRadius.circular(12), border: Border.all(color: ThemeColors.borderCard)),
                        child: Text(_ticket!['description'], style: TextStyle(color: ThemeColors.ink700, height: 1.5)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );

          final sidebarContent = Container(
            width: isDesktop ? 320 : double.infinity,
            decoration: BoxDecoration(
              border: isDesktop ? Border(left: BorderSide(color: ThemeColors.borderCard)) : Border(bottom: BorderSide(color: ThemeColors.borderCard)),
              color: ThemeColors.surface0,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Actions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: ThemeColors.ink900)),
                  const SizedBox(height: 24),
                  
                  // Status
                  Text('Status', style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink700, fontSize: 12)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: ThemeColors.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: ThemeColors.borderCard)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: status,
                        isExpanded: true,
                        dropdownColor: ThemeColors.surface,
                        items: ['Open', 'Assigned', 'In Progress', 'Resolved', 'Closed', 'On Hold', 'Rejected'].map((s) {
                          return DropdownMenuItem(value: s, child: Text(s, style: TextStyle(color: _getStatusColor(s), fontWeight: FontWeight.bold)));
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) _updateTicket('status', val);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Priority
                  Text('Priority', style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink700, fontSize: 12)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: ThemeColors.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: ThemeColors.borderCard)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: priority,
                        isExpanded: true,
                        dropdownColor: ThemeColors.surface,
                        items: ['Low', 'Medium', 'High', 'Urgent'].map((p) {
                          return DropdownMenuItem(
                            value: p, 
                            child: Text(p, style: TextStyle(color: p == 'Urgent' ? ThemeColors.statusDanger : ThemeColors.ink900, fontWeight: p == 'Urgent' ? FontWeight.bold : FontWeight.normal))
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) _updateTicket('priority', val);
                        },
                      ),
                    ),
                  ),

                ],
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
                sidebarContent,
                Expanded(child: mainContent),
              ],
            );
          }
        },
      ),
    );
  }
}
