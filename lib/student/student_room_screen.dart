import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart'; // AppColors
import '../shared/frosted_glass_card.dart';
import '../shared/bouncing_button.dart';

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
      backgroundColor: ThemeColors.surface,
      body: _isLoading 
        ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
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
          Icon(Icons.hotel_outlined, size: 64, color: ThemeColors.ink500.withValues(alpha: 0.5)),
          const SizedBox(height: 16),
          Text('You have not been assigned a room yet.', style: TextStyle(color: ThemeColors.ink700, fontSize: 16)),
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
          FrostedGlassCard(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            borderRadius: 20,
            gradient: LinearGradient(
              colors: ThemeColors.isDark 
                  ? [const Color(0xFF19221E), const Color(0xFF19221E)] 
                  : [const Color(0xFF3A655B).withValues(alpha: 0.88), const Color(0xFF4C786D).withValues(alpha: 0.88)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(
              color: ThemeColors.isDark ? const Color(0xFF283630) : Colors.white.withValues(alpha: 0.25),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: ThemeColors.isDark ? Colors.black.withValues(alpha: 0.5) : const Color(0xFF3A655B).withValues(alpha: 0.3),
                blurRadius: 16,
                offset: const Offset(0, 6),
              )
            ],
            child: Column(
              children: [
                const Icon(Icons.meeting_room, color: Colors.white, size: 48),
                const SizedBox(height: 12),
                Text('Room $_roomNo', style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('${_roommates.length + 1} Occupants', style: TextStyle(color: ThemeColors.isDark ? ThemeColors.brand700 : ThemeColors.mint500, fontSize: 14)),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Text('Your Roommates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 16),
          if (_roommates.isEmpty)
            Padding(
              padding: EdgeInsets.all(16.0),
              child: Text("You don't have any roommates yet.", style: TextStyle(color: ThemeColors.ink500)),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _roommates.length,
              itemBuilder: (context, index) {
                final r = _roommates[index];
                return FrostedGlassCard(
                  useBlur: false,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  borderRadius: 16,
                  child: Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: ThemeColors.mint100,
                        backgroundImage: r['avatar_url'] != null ? NetworkImage(r['avatar_url']) : null,
                        child: r['avatar_url'] == null 
                          ? Text(r['name']?.substring(0, 1) ?? 'U', style: TextStyle(color: ThemeColors.brand700, fontWeight: FontWeight.bold))
                          : null,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(r['name'] ?? 'Unknown', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                            const SizedBox(height: 4),
                            Text('Bed ${r['bed_no'] ?? '?'}', style: TextStyle(color: ThemeColors.ink500, fontSize: 13)),
                          ],
                        ),
                      ),
                      BouncingButton(
                        onTap: () {},
                        child: IconButton(
                          icon: Icon(Icons.phone, color: ThemeColors.brand700),
                          onPressed: null,
                        ),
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
