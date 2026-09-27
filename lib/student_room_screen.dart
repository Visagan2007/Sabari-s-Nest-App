import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart'; // AppColors

class StudentRoomScreen extends StatefulWidget {
  const StudentRoomScreen({super.key});

  @override
  State<StudentRoomScreen> createState() => _StudentRoomScreenState();
}

class _StudentRoomScreenState extends State<StudentRoomScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  String? _roomNo;
  List<Map<String, dynamic>> _roommates = [];

  @override
  void initState() {
    super.initState();
    _fetchRoomData();
  }

  Future<void> _fetchRoomData() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    try {
      final profile = await _supabase.from('profiles').select('room_no').eq('id', user.id).maybeSingle();
      if (profile != null && profile['room_no'] != null) {
        _roomNo = profile['room_no'];
        
        final res = await _supabase.from('profiles')
            .select('name, phone, bed_no, avatar_url')
            .eq('room_no', _roomNo!)
            .neq('id', user.id)
            .order('bed_no');
            
        if (mounted) {
          setState(() {
            _roommates = List<Map<String, dynamic>>.from(res);
          });
        }
      }
    } catch (e) {
      debugPrint('Error fetching room: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        title: const Text('My Room', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        elevation: 1,
      ),
      body: _isLoading 
        ? const Center(child: CircularProgressIndicator(color: AppColors.brand700))
        : _roomNo == null 
          ? _buildNotAssigned()
          : _buildRoomDetails(),
    );
  }

  Widget _buildNotAssigned() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.hotel_outlined, size: 64, color: AppColors.ink500.withValues(alpha: 0.5)),
          const SizedBox(height: 16),
          const Text('You have not been assigned a room yet.', style: TextStyle(color: AppColors.ink700, fontSize: 16)),
        ],
      ),
    );
  }

  Widget _buildRoomDetails() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppColors.brand700, AppColors.brand600],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                const Icon(Icons.meeting_room, color: Colors.white, size: 48),
                const SizedBox(height: 12),
                Text('Room $_roomNo', style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('${_roommates.length + 1} Occupants', style: const TextStyle(color: AppColors.mint100, fontSize: 14)),
              ],
            ),
          ),
          const SizedBox(height: 32),
          const Text('Your Roommates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink900)),
          const SizedBox(height: 16),
          if (_roommates.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: Text("You don't have any roommates yet.", style: TextStyle(color: AppColors.ink500)),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _roommates.length,
              itemBuilder: (context, index) {
                final r = _roommates[index];
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.surfaceContainer),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: AppColors.mint100,
                        backgroundImage: r['avatar_url'] != null ? NetworkImage(r['avatar_url']) : null,
                        child: r['avatar_url'] == null 
                          ? Text(r['name']?.substring(0, 1) ?? 'U', style: const TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold))
                          : null,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r['name'] ?? 'Unknown', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                            const SizedBox(height: 4),
                            Text('Bed ${r['bed_no'] ?? '?'}', style: const TextStyle(color: AppColors.ink500, fontSize: 13)),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.phone, color: AppColors.brand700),
                        onPressed: () {
                          // Could launch url tel:
                        },
                      )
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
