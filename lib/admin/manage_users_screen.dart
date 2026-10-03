import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart'; // To access AppColors

class ManageUsersScreen extends StatefulWidget {
  const ManageUsersScreen({super.key});

  @override
  State<ManageUsersScreen> createState() => _ManageUsersScreenState();
}

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  final _supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _users = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchUsers();
  }

  Future<void> _fetchUsers() async {
    setState(() => _isLoading = true);
    try {
      // Assuming you have a 'profiles' table that stores user data.
      // If not, this might fail and need adjustment depending on your DB schema.
      final response = await _supabase.from('profiles').select('id, name, phone, guardian_phone, role, avatar_url').neq('role', 'admin').neq('role', 'warden');
      setState(() {
        _users = List<Map<String, dynamic>>.from(response);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error fetching users: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _deleteUser(String userId, String userName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete Resident?'),
        content: Text('Are you sure you want to permanently delete $userName? This action cannot be undone and will remove all their data.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.statusDanger,
              foregroundColor: Colors.white,
            ),
            child: Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      // Call the RPC function we created in SQL
      await _supabase.rpc('delete_user_by_id', params: {'target_user_id': userId});
      
      // Broadcast on the SAME channel name students subscribe to ('admin_actions')
      // so their StudentDashboard realtime listener actually receives user_deleted.
      final channel = _supabase.channel('admin_actions');
      bool cleaned = false;
      Future<void> cleanup() async {
        if (cleaned) return;
        cleaned = true;
        try { await _supabase.removeChannel(channel); } catch (_) {}
      }
      Future.delayed(const Duration(seconds: 4), cleanup);
      channel.subscribe((status, error) async {
        if (error != null) { await cleanup(); return; }
        if (status == RealtimeSubscribeStatus.subscribed) {
          try {
            await channel.sendBroadcastMessage(event: 'user_deleted', payload: {'user_id': userId});
          } catch (_) {}
          await cleanup();
        } else if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut ||
            status == RealtimeSubscribeStatus.closed) {
          await cleanup();
        }
      });
      
      // Remove from local list
      setState(() {
        _users.removeWhere((u) => u['id'] == userId);
      });
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$userName deleted successfully.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error deleting user: $e')));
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
        title: Text('Manage Residents', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: ThemeColors.ink900)),
        iconTheme: IconThemeData(color: ThemeColors.brand700),
      ),
      body: _isLoading 
        ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
        : _users.isEmpty
          ? Center(child: Text('No residents found.', style: TextStyle(color: ThemeColors.ink500)))
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _users.length,
              itemBuilder: (context, index) {
                final user = _users[index];
                final name = user['name'] ?? 'Unknown User';
                final phone = user['phone'] ?? 'No phone';
                final guardianPhone = user['guardian_phone'] ?? 'No guardian phone';
                final role = user['role'] ?? 'Resident';
                final avatarUrl = user['avatar_url'] as String?;
                
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: ThemeColors.cardColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: ThemeColors.isDark ? const Color(0xFF26322D) : ThemeColors.surfaceContainer),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 4, offset: const Offset(0, 2))
                    ],
                  ),
                  child: ListTile(
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    leading: CircleAvatar(
                      backgroundColor: ThemeColors.mint100,
                      backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
                      child: avatarUrl == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : 'U', style: TextStyle(color: ThemeColors.brand700, fontWeight: FontWeight.bold)) : null,
                    ),
                    title: Text(name, style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.phone, size: 12, color: ThemeColors.ink500),
                            const SizedBox(width: 4),
                            Text(phone, style: TextStyle(fontSize: 12, color: ThemeColors.ink700)),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(Icons.family_restroom, size: 12, color: ThemeColors.ink500),
                            const SizedBox(width: 4),
                            Text('Guardian: $guardianPhone', style: TextStyle(fontSize: 12, color: ThemeColors.ink700)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: ThemeColors.surface50, borderRadius: BorderRadius.circular(6)),
                          child: Text(role.toUpperCase(), style: TextStyle(fontSize: 10, color: ThemeColors.ink500, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    trailing: IconButton(
                      icon: Icon(Icons.delete_outline, color: ThemeColors.statusDanger),
                      tooltip: 'Delete Resident',
                      onPressed: () => _deleteUser(user['id'], name),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
