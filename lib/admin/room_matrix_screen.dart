import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart'; // AppColors
import '../shared/bouncing_button.dart';

class RoomMatrixScreen extends StatefulWidget {
  const RoomMatrixScreen({super.key});

  @override
  State<RoomMatrixScreen> createState() => _RoomMatrixScreenState();
}

class _RoomMatrixScreenState extends State<RoomMatrixScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _residents = [];
  final Map<String, Map<String, dynamic>> _occupantsByBed = {};

  // Base Template
  final List<Map<String, dynamic>> _floorsTemplate = [
    {
      'floor_name': '1st Floor',
      'rooms': [
        {'room_number': 'F1', 'type': '4-Share', 'capacity': 4},
        {'room_number': 'F2', 'type': '4-Share', 'capacity': 4},
        {'room_number': 'F3', 'type': '6-Share', 'capacity': 6},
        {'room_number': 'F4', 'type': '5-Share', 'capacity': 5},
        {'room_number': 'F5', 'type': '8-Share', 'capacity': 8},
      ]
    },
    {
      'floor_name': '2nd Floor',
      'rooms': [
        {'room_number': 'S1', 'type': '5-Share', 'capacity': 5},
        {'room_number': 'S2', 'type': '6-Share', 'capacity': 6},
        {'room_number': 'S3', 'type': '6-Share', 'capacity': 6},
      ]
    }
  ];

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  Future<void> _fetchData() async {
    if (!mounted) return;
    if (_residents.isEmpty) setState(() => _isLoading = true);
    try {
      final res = await _supabase.from('profiles').select('id, name, avatar_url, phone, room_no, bed_no').neq('role', 'admin').neq('role', 'warden');
      // Bug 3 Fix: Guard against setState after dispose
      if (!mounted) return;
        _residents = List<Map<String, dynamic>>.from(res);
        _occupantsByBed.clear();
        for (var r in _residents) {
          if (r['room_no'] != null && r['bed_no'] != null) {
            final room = r['room_no'].toString().trim();
            final bed = r['bed_no'].toString().trim();
            _occupantsByBed['${room}_$bed'] = r;

            // Backward compatibility: If legacy bed is letter (e.g. 'A'), also map to numeric ('1')
            final upper = bed.toUpperCase();
            if (upper.length == 1 && upper.codeUnitAt(0) >= 65 && upper.codeUnitAt(0) <= 90) {
              final numStr = (upper.codeUnitAt(0) - 64).toString();
              _occupantsByBed.putIfAbsent('${room}_$numStr', () => r);
            } else {
              final clean = bed.replaceAll(RegExp(r'[^0-9]'), '');
              if (clean.isNotEmpty) {
                _occupantsByBed.putIfAbsent('${room}_$clean', () => r);
              }
            }
          }
        }
    } catch (e) {
      debugPrint('Error fetching residents: $e');
    }
    if (!mounted) return;
    setState(() => _isLoading = false);
  }

  // Helper to get occupant of a specific room and bed
  Map<String, dynamic>? _getOccupant(String roomNo, String bedNo) {
    if (_occupantsByBed.containsKey('${roomNo}_$bedNo')) {
      return _occupantsByBed['${roomNo}_$bedNo'];
    }
    // Fallback: check legacy letter equivalent (e.g. '1' -> 'A')
    final num = int.tryParse(bedNo);
    if (num != null && num >= 1 && num <= 26) {
      final letter = String.fromCharCode(64 + num);
      if (_occupantsByBed.containsKey('${roomNo}_$letter')) {
        return _occupantsByBed['${roomNo}_$letter'];
      }
    }
    return null;
  }

  Future<void> _assignResident(String roomNo, String bedNo) async {
    final unassignedResidents = _residents.where((r) => r['room_no'] == null || r['bed_no'] == null).toList();

    if (unassignedResidents.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No unassigned residents available.')));
      return;
    }

    final selectedResident = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) {
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 20),
          decoration: BoxDecoration(color: ThemeColors.surface0, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text('Assign Resident to Bed', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
              ),
              Divider(color: ThemeColors.surfaceContainer),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: unassignedResidents.length,
                  itemBuilder: (context, index) {
                    final res = unassignedResidents[index];
                    final resName = res['name']?.toString() ?? 'Unknown';
                    final resAvatar = res['avatar_url']?.toString();
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: ThemeColors.mint100,
                        backgroundImage: resAvatar != null ? NetworkImage(resAvatar) : null,
                        child: resAvatar == null ? Text(resName.isNotEmpty ? resName[0].toUpperCase() : '?', style: TextStyle(color: ThemeColors.brand700, fontWeight: FontWeight.bold)) : null,
                      ),
                      title: Text(resName, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text(res['phone']?.toString() ?? 'No phone', style: const TextStyle(fontSize: 12)),
                      onTap: () => Navigator.pop(context, res),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    if (selectedResident != null) {
      // Update in DB
      try {
        String? letterEquivalent;
        final num = int.tryParse(bedNo);
        if (num != null && num >= 1 && num <= 26) {
          letterEquivalent = String.fromCharCode(64 + num);
        }

        final existingQuery = _supabase
            .from('profiles')
            .select('id, name')
            .eq('room_no', roomNo);

        final existingRows = await (letterEquivalent != null
            ? existingQuery.or('bed_no.eq.$bedNo,bed_no.eq.$letterEquivalent').limit(1)
            : existingQuery.eq('bed_no', bedNo).limit(1));
        final existing = existingRows.isNotEmpty ? existingRows.first : null;

        if (existing != null) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: Bed already occupied by ${existing['name']}')));
          return;
        }

        final data = await _supabase.from('profiles').update({
          'room_no': roomNo,
          'bed_no': bedNo,
        }).eq('id', selectedResident['id']).select('id');
        
        if (data.isEmpty) {
          throw Exception('Update failed. Permission denied or user not found.');
        }
        
        await _fetchData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${selectedResident['name']} assigned to Room $roomNo Bed $bedNo')));
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to assign: $e')));
      }
    }
  }

  Future<void> _unassignResident(Map<String, dynamic> occupant, String roomNo, String bedNo) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Unassign Resident?'),
        content: Text('Remove ${occupant['name']} from Room $roomNo Bed $bedNo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.statusDanger, foregroundColor: Colors.white),
            child: Text('Unassign'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final data = await _supabase.from('profiles').update({
          'room_no': null,
          'bed_no': null,
        }).eq('id', occupant['id']).select('id');
        
        if (data.isEmpty) {
          throw Exception('Update failed. Permission denied or user not found.');
        }
        
        await _fetchData();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to unassign: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(backgroundColor: ThemeColors.surface, body: Center(child: CircularProgressIndicator(color: ThemeColors.brand700)));
    }

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildOverviewCards(),
            const SizedBox(height: 24),
            ..._floorsTemplate.map((floor) => _buildFloorSection(floor)),
            const SizedBox(height: 100), // Space for floating bottom nav
          ],
        ),
      ),
    );
  }

  Widget _buildOverviewCards() {
    int totalBeds = 0;
    int occupiedBeds = _residents.where((r) => r['room_no'] != null).length;

    for (var floor in _floorsTemplate) {
      for (var room in floor['rooms']) {
        totalBeds += (room['capacity'] as int);
      }
    }

    final vacantBeds = (totalBeds - occupiedBeds).clamp(0, totalBeds);

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: ThemeColors.mint100, 
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ThemeColors.brand700.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.bed, color: ThemeColors.brand700),
                SizedBox(height: 8),
                Text('$occupiedBeds / $totalBeds', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: ThemeColors.brand700)),
                Text('Occupied Beds', style: TextStyle(fontSize: 12, color: ThemeColors.brand700, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: vacantBeds > 0 ? ThemeColors.warningBg : ThemeColors.surface50, 
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: vacantBeds > 0 ? ThemeColors.statusWarning.withValues(alpha: 0.2) : ThemeColors.ink500.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.event_seat, color: vacantBeds > 0 ? ThemeColors.statusWarning : ThemeColors.ink500),
                const SizedBox(height: 8),
                Text('$vacantBeds', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: vacantBeds > 0 ? ThemeColors.statusWarning : ThemeColors.ink500)),
                Text('Vacant Beds', style: TextStyle(fontSize: 12, color: vacantBeds > 0 ? ThemeColors.statusWarning : ThemeColors.ink500, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFloorSection(Map<String, dynamic> floor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(floor['floor_name'], style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
        const SizedBox(height: 16),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: (floor['rooms'] as List).length,
          itemBuilder: (context, index) {
            final room = floor['rooms'][index];
            return _buildRoomCard(room);
          },
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildRoomCard(Map<String, dynamic> room) {
    final roomNo = room['room_number'] as String;
    final capacity = room['capacity'] as int;
    
    // Count vacant
    int vacantCount = 0;
    for (int i = 0; i < capacity; i++) {
      final bedNo = '${i + 1}';
      if (_getOccupant(roomNo, bedNo) == null) vacantCount++;
    }
    
    final isFull = vacantCount == 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.surfaceContainer),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: ThemeColors.surfaceContainer))),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: isFull ? ThemeColors.surface50 : ThemeColors.warningBg, borderRadius: BorderRadius.circular(8)),
                      child: Icon(Icons.meeting_room, color: isFull ? ThemeColors.ink500 : ThemeColors.statusWarning, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Room $roomNo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                        Text(room['type'], style: TextStyle(fontSize: 12, color: ThemeColors.ink500)),
                      ],
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: isFull ? ThemeColors.surface50 : ThemeColors.warningBg, borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    isFull ? 'FULL' : '$vacantCount VACANT',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: isFull ? ThemeColors.ink500 : ThemeColors.statusWarning),
                  ),
                )
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: List.generate(capacity, (index) {
                final String bedNo = '${index + 1}'; // Bed 1, Bed 2, Bed 3, Bed 4...
                final occupant = _getOccupant(roomNo, bedNo);
                return _buildBedPill(roomNo, bedNo, occupant);
              }),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildBedPill(String roomNo, String bedNo, Map<String, dynamic>? occupant) {
    final isVacant = occupant == null;

    return BouncingButton(
      onTap: () {
        if (isVacant) {
          _assignResident(roomNo, bedNo);
        } else {
          _unassignResident(occupant, roomNo, bedNo);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isVacant ? ThemeColors.surface0 : ThemeColors.mint100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: isVacant ? ThemeColors.surfaceContainer : ThemeColors.mint100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(isVacant ? Icons.single_bed : Icons.person, size: 16, color: isVacant ? ThemeColors.ink500 : ThemeColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bed $bedNo', style: TextStyle(fontSize: 10, color: isVacant ? ThemeColors.ink500 : ThemeColors.brand700, fontWeight: FontWeight.bold)),
                Text(
                  isVacant ? 'Add Assignee' : (occupant['name']?.toString() ?? 'Unknown'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isVacant ? FontWeight.normal : FontWeight.bold,
                    color: isVacant ? ThemeColors.ink500 : ThemeColors.brand700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
