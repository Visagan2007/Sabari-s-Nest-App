import 'dart:async';

import 'package:flutter/material.dart';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/motion.dart';
import '../main.dart'; // AppColors, ThemeColors
import '../shared/bouncing_button.dart';
import '../shared/admin_actions_bus.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';
import '../shared/app_failure.dart';
import '../shared/app_error_handler.dart';

class RoomMatrixScreen extends StatefulWidget {
  const RoomMatrixScreen({super.key});

  @override
  State<RoomMatrixScreen> createState() => _RoomMatrixScreenState();
}

class _RoomMatrixScreenState extends State<RoomMatrixScreen> {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();
  bool _isUpdatingRoom = false;
  bool _isChoosingRoom = false;
  bool _requiresRoomRefresh = false;
  int _roomAmbiguityRevision = 0;
  final _roomActionState = LoadStateController();
  bool get _roomActionsDisabled =>
      _isChoosingRoom ||
      _isUpdatingRoom ||
      _requiresRoomRefresh ||
      !_loadState.hasLoaded;
  late final _refresh = RefreshCoordinator(_loadData);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;

  List<Map<String, dynamic>> _residents = [];
  final Map<String, Map<String, dynamic>> _occupantsByBed = {};

  // Search and Filter State
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int? _selectedFloorFilter; // null = all, 1 = 1st Floor, 2 = 2nd Floor
  String _occupancyFilter = 'all'; // 'all', 'available', 'full'

  // Standard Template for Sabari's Nest
  static const List<Map<String, dynamic>> _floorsTemplate = [
    {
      'floor_number': 1,
      'floor_name': '1st Floor',
      'rooms': [
        {'room_number': 'F1', 'type': '4-Share', 'capacity': 4},
        {'room_number': 'F2', 'type': '4-Share', 'capacity': 4},
        {'room_number': 'F3', 'type': '6-Share', 'capacity': 6},
        {'room_number': 'F4', 'type': '5-Share', 'capacity': 5},
        {'room_number': 'F5', 'type': '8-Share', 'capacity': 8},
      ],
    },
    {
      'floor_number': 2,
      'floor_name': '2nd Floor',
      'rooms': [
        {'room_number': 'S1', 'type': '5-Share', 'capacity': 5},
        {'room_number': 'S2', 'type': '6-Share', 'capacity': 6},
        {'room_number': 'S3', 'type': '6-Share', 'capacity': 6},
      ],
    },
  ];

  @override
  void initState() {
    super.initState();
    _fetchData();
    _setupRealtime();
    _searchController.addListener(() {
      final q = _searchController.text.trim();
      if (q != _searchQuery) {
        setState(() => _searchQuery = q);
      }
    });
  }

  void _setupRealtime() {
    _adminSub = AdminActionsBus.instance.on('room_updated').listen((_) {
      _refresh.schedule();
    });

    _realtimeChannel = _supabase
        .channel('admin_room_matrix_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _refresh.schedule();
          }
        });
  }

  @override
  void dispose() {
    _loadState.dispose();
    _roomActionState.dispose();
    _searchController.dispose();
    _refresh.dispose();
    _adminSub?.cancel();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  Future<void> _loadData() async {
    if (!mounted) return;
    _loadState.begin();
    final ambiguityAtStart = _roomAmbiguityRevision;
    try {
      final res = await _supabase
          .from('profiles')
          .select(
            'id, name, avatar_url, phone, guardian_name, guardian_phone, role, institution, deposit_paid, room_no, bed_no',
          )
          .inFilter('role', ['student', 'professional'])
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      final residents = List<Map<String, dynamic>>.from(res);
      final occupants = <String, Map<String, dynamic>>{};

      for (var r in residents) {
        if (r['room_no'] != null && r['bed_no'] != null) {
          final room = r['room_no'].toString().trim().toUpperCase();
          final bed = r['bed_no'].toString().trim();
          occupants['${room}_$bed'] = r;

          // Backward compatibility: If legacy bed is letter (e.g. 'A'), also map to numeric ('1')
          final upper = bed.toUpperCase();
          if (upper.length == 1 &&
              upper.codeUnitAt(0) >= 65 &&
              upper.codeUnitAt(0) <= 90) {
            final numStr = (upper.codeUnitAt(0) - 64).toString();
            occupants.putIfAbsent('${room}_$numStr', () => r);
          } else {
            final clean = bed.replaceAll(RegExp(r'[^0-9]'), '');
            if (clean.isNotEmpty) {
              occupants.putIfAbsent('${room}_$clean', () => r);
            }
          }
        }
      }
      setState(() {
        _residents = residents;
        if (ambiguityAtStart == _roomAmbiguityRevision) {
          _requiresRoomRefresh = false;
        }
        _occupantsByBed
          ..clear()
          ..addAll(occupants);
      });
      // Vacant beds remain useful even when there are no registered residents.
      _loadState.succeed();
    } catch (e) {
      reportAppError(e, source: 'Room residents');
      if (mounted) _loadState.fail(e);
    }
  }

  // Helper to get occupant of a specific room and bed
  Map<String, dynamic>? _getOccupant(String roomNo, String bedNo) {
    final rKey = roomNo.trim().toUpperCase();
    final bKey = bedNo.trim();
    if (_occupantsByBed.containsKey('${rKey}_$bKey')) {
      return _occupantsByBed['${rKey}_$bKey'];
    }
    // Fallback: check legacy letter equivalent (e.g. '1' -> 'A')
    final num = int.tryParse(bKey);
    if (num != null && num >= 1 && num <= 26) {
      final letter = String.fromCharCode(64 + num);
      if (_occupantsByBed.containsKey('${rKey}_$letter')) {
        return _occupantsByBed['${rKey}_$letter'];
      }
    }
    return null;
  }

  List<Map<String, dynamic>> get _unassignedResidents {
    return _residents
        .where((r) => r['room_no'] == null || r['bed_no'] == null)
        .toList();
  }

  // Collect all currently vacant beds across the entire hostel
  List<Map<String, dynamic>> _getAllVacantBeds() {
    final List<Map<String, dynamic>> vacant = [];
    for (var floor in _floorsTemplate) {
      final floorName = floor['floor_name'] as String;
      final rooms = floor['rooms'] as List;
      for (var room in rooms) {
        final roomNo = room['room_number'] as String;
        final capacity = room['capacity'] as int;
        final roomType = room['type'] as String;
        for (int i = 1; i <= capacity; i++) {
          final bedNo = '$i';
          if (_getOccupant(roomNo, bedNo) == null) {
            vacant.add({
              'room_number': roomNo,
              'bed_number': bedNo,
              'floor_name': floorName,
              'room_type': roomType,
            });
          }
        }
      }
    }
    return vacant;
  }

  // --- ACTIONS ---

  void _handleRoomFailure(Object error, String fallback) {
    if (!mounted) return;
    _roomActionState.fail(error);
    if (AppFailure.from(error).isConnectionFailure) {
      setState(() {
        _requiresRoomRefresh = true;
        _roomAmbiguityRevision++;
      });
    }
    showActionFailure(context, error, fallback: fallback);
  }

  Future<void> _runRoomAction(Future<void> Function() action) async {
    if (!mounted || _roomActionsDisabled) {
      return;
    }
    setState(() => _isChoosingRoom = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _isChoosingRoom = false);
    }
  }

  Future<void> _assignResident(String roomNo, String bedNo) =>
      _runRoomAction(() => _assignResidentImpl(roomNo, bedNo));

  Future<void> _unassignResident(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) => _runRoomAction(() => _unassignResidentImpl(occupant, roomNo, bedNo));

  Future<void> _transferResident(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) => _runRoomAction(() => _transferResidentImpl(occupant, roomNo, bedNo));

  Future<void> _assignResidentImpl(String roomNo, String bedNo) async {
    if (!mounted || _isUpdatingRoom) return;
    final unassigned = _unassignedResidents;

    if (unassigned.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No unassigned residents available. All registered residents have rooms.',
          ),
        ),
      );
      return;
    }

    String searchFilter = '';

    final selectedResident = await showMotionBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final filtered = unassigned.where((r) {
              if (searchFilter.isEmpty) return true;
              final name = (r['name'] ?? '').toString().toLowerCase();
              final phone = (r['phone'] ?? '').toString().toLowerCase();
              final inst = (r['institution'] ?? '').toString().toLowerCase();
              final q = searchFilter.toLowerCase();
              return name.contains(q) || phone.contains(q) || inst.contains(q);
            }).toList();

            return Container(
              height: MediaQuery.of(sheetContext).size.height * 0.75,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              decoration: BoxDecoration(
                color: ThemeColors.surface0,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                border: Border.all(color: ThemeColors.surfaceContainer),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                        color: ThemeColors.ink500.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Assign Resident',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: ThemeColors.ink900,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Target: Room $roomNo • Bed $bedNo',
                            style: TextStyle(
                              fontSize: 13,
                              color: ThemeColors.brand700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: ThemeColors.mint100,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${unassigned.length} waiting',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    onChanged: (val) => setModalState(() => searchFilter = val),
                    style: TextStyle(color: ThemeColors.ink900, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search by student name or phone...',
                      hintStyle: TextStyle(
                        color: ThemeColors.ink500,
                        fontSize: 13,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: ThemeColors.ink500,
                        size: 20,
                      ),
                      filled: true,
                      fillColor: ThemeColors.surface,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: ThemeColors.surfaceContainer,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: ThemeColors.surfaceContainer,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: ThemeColors.brand700,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.person_search_rounded,
                                  size: 48,
                                  color: ThemeColors.ink500.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No matching unassigned residents',
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              color: ThemeColors.surfaceContainer.withValues(
                                alpha: 0.5,
                              ),
                            ),
                            itemBuilder: (context, index) {
                              final res = filtered[index];
                              final resName =
                                  res['name']?.toString() ?? 'Resident';
                              final resAvatar = res['avatar_url']?.toString();
                              final phone =
                                  res['phone']?.toString() ?? 'No phone';
                              final inst = res['institution']?.toString();

                              return MotionEntrance(
                                index: index,
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 4,
                                  ),
                                  leading: CircleAvatar(
                                    radius: 20,
                                    backgroundColor: ThemeColors.mint100,
                                    backgroundImage: resAvatar != null
                                        ? NetworkImage(resAvatar)
                                        : null,
                                    child: resAvatar == null
                                        ? Text(
                                            resName.isNotEmpty
                                                ? resName[0].toUpperCase()
                                                : '?',
                                            style: TextStyle(
                                              color: ThemeColors.brand700,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                            ),
                                          )
                                        : null,
                                  ),
                                  title: Text(
                                    resName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: ThemeColors.ink900,
                                    ),
                                  ),
                                  subtitle: Row(
                                    children: [
                                      Text(
                                        phone,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: ThemeColors.ink500,
                                        ),
                                      ),
                                      if (inst != null && inst.isNotEmpty) ...[
                                        Text(
                                          ' • ',
                                          style: TextStyle(
                                            color: ThemeColors.ink500,
                                          ),
                                        ),
                                        Flexible(
                                          child: Text(
                                            inst,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: ThemeColors.brand700,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  trailing: MotionPress(
                                    child: ElevatedButton(
                                      onPressed: () =>
                                          Navigator.pop(sheetContext, res),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: ThemeColors.brand700,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 8,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                      ),
                                      child: const Text(
                                        'Assign',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (selectedResident != null && mounted) {
      if (_isUpdatingRoom) return;
      setState(() => _isUpdatingRoom = true);
      _roomActionState.begin();
      try {
        final resId = selectedResident['id'];

        final existing = _getOccupant(roomNo, bedNo);
        if (existing != null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Error: Bed already occupied by ${existing['name']}',
                ),
              ),
            );
          }
          return;
        }

        final data = await _supabase
            .from('profiles')
            .update({'room_no': roomNo, 'bed_no': bedNo})
            .eq('id', resId)
            .select('id')
            .timeout(const Duration(seconds: 15));

        if (data.isEmpty) {
          throw Exception(
            'Update failed. Permission denied or profile not found.',
          );
        }

        try {
          final roomRow = await _supabase
              .from('rooms')
              .select('id')
              .eq('room_number', roomNo)
              .maybeSingle()
              .timeout(const Duration(seconds: 15));
          if (roomRow != null) {
            final roomId = roomRow['id'];
            await _supabase
                .from('beds')
                .update({'is_occupied': true, 'resident_id': resId})
                .eq('room_id', roomId)
                .eq('bed_identifier', bedNo)
                .timeout(const Duration(seconds: 15));
          }
        } catch (_) {}

        _roomActionState.succeed();
        await _fetchData();
        try {
          await AdminActionsBus.instance.broadcast('room_updated');
        } catch (e) {
          reportAppError(e, source: 'Room update notification');
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: ThemeColors.brand700,
              content: Text(
                '${selectedResident['name']} successfully assigned to Room $roomNo • Bed $bedNo',
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          _handleRoomFailure(e, 'Could not assign this bed.');
        }
      } finally {
        if (mounted) setState(() => _isUpdatingRoom = false);
      }
    }
  }

  Future<void> _unassignResidentImpl(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    final confirm = await showMotionDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: ThemeColors.surface0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ThemeColors.statusDanger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.person_remove_rounded,
                color: ThemeColors.statusDanger,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Vacate Bed?',
              style: TextStyle(
                color: ThemeColors.ink900,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          'Remove ${occupant['name'] ?? 'resident'} from Room $roomNo • Bed $bedNo?\n\nThis will mark the bed as vacant and make it available for another resident.',
          style: TextStyle(color: ThemeColors.ink700, fontSize: 14),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                'Cancel',
                style: TextStyle(
                  color: ThemeColors.ink500,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeColors.statusDanger,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Vacate Bed',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      if (_isUpdatingRoom) return;
      setState(() => _isUpdatingRoom = true);
      _roomActionState.begin();
      try {
        final occupantId = occupant['id'];

        final data = await _supabase
            .from('profiles')
            .update({'room_no': null, 'bed_no': null})
            .eq('id', occupantId)
            .select('id')
            .timeout(const Duration(seconds: 15));

        if (data.isEmpty) {
          throw Exception(
            'Update failed. Permission denied or profile not found.',
          );
        }

        try {
          final roomRow = await _supabase
              .from('rooms')
              .select('id')
              .eq('room_number', roomNo)
              .maybeSingle()
              .timeout(const Duration(seconds: 15));
          if (roomRow != null) {
            final roomId = roomRow['id'];
            await _supabase
                .from('beds')
                .update({'is_occupied': false, 'resident_id': null})
                .eq('room_id', roomId)
                .eq('bed_identifier', bedNo)
                .timeout(const Duration(seconds: 15));
          }
        } catch (_) {}

        _roomActionState.succeed();
        await _fetchData();
        try {
          await AdminActionsBus.instance.broadcast('room_updated');
        } catch (e) {
          reportAppError(e, source: 'Room update notification');
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${occupant['name']} removed from Room $roomNo • Bed $bedNo',
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          _handleRoomFailure(e, 'Could not vacate this bed.');
        }
      } finally {
        if (mounted) setState(() => _isUpdatingRoom = false);
      }
    }
  }

  Future<void> _transferResidentImpl(
    Map<String, dynamic> occupant,
    String currentRoom,
    String currentBed,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    final vacantBeds = _getAllVacantBeds();

    if (vacantBeds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Hostel is at 100% capacity! No vacant beds available to transfer.',
          ),
        ),
      );
      return;
    }

    final targetBed = await showMotionBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          height: MediaQuery.of(sheetContext).size.height * 0.7,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: ThemeColors.surfaceContainer),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: ThemeColors.ink500.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Transfer Resident',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Moving: ${occupant['name']} (Currently in $currentRoom • Bed $currentBed)',
                        style: TextStyle(
                          fontSize: 12,
                          color: ThemeColors.brand700,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.mint100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${vacantBeds.length} vacant',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.brand700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'SELECT DESTINATION BED',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                  color: ThemeColors.ink500,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: vacantBeds.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: ThemeColors.surfaceContainer.withValues(alpha: 0.5),
                  ),
                  itemBuilder: (context, index) {
                    final item = vacantBeds[index];
                    final targetRoomNo = item['room_number'] as String;
                    final targetBedNo = item['bed_number'] as String;
                    final floorName = item['floor_name'] as String;
                    final roomType = item['room_type'] as String;

                    return MotionEntrance(
                      index: index,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ThemeColors.mint100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.meeting_room_rounded,
                            color: ThemeColors.brand700,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          'Room $targetRoomNo • Bed $targetBedNo',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        subtitle: Text(
                          '$floorName • $roomType',
                          style: TextStyle(
                            fontSize: 12,
                            color: ThemeColors.ink500,
                          ),
                        ),
                        trailing: MotionPress(
                          child: ElevatedButton(
                            onPressed: () => Navigator.pop(sheetContext, item),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: ThemeColors.brand700,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text(
                              'Select',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    if (targetBed != null && mounted) {
      final toRoom = targetBed['room_number'] as String;
      final toBed = targetBed['bed_number'] as String;

      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: ThemeColors.surface0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Confirm Transfer',
            style: TextStyle(
              color: ThemeColors.ink900,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            'Transfer ${occupant['name']} from Room $currentRoom Bed $currentBed to Room $toRoom Bed $toBed?',
            style: TextStyle(color: ThemeColors.ink700, fontSize: 14),
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: ThemeColors.ink500),
                ),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Confirm Transfer'),
              ),
            ),
          ],
        ),
      );

      if (confirm == true && mounted) {
        if (_isUpdatingRoom) return;
        setState(() => _isUpdatingRoom = true);
        _roomActionState.begin();
        try {
          final resId = occupant['id'];

          final data = await _supabase
              .from('profiles')
              .update({'room_no': toRoom, 'bed_no': toBed})
              .eq('id', resId)
              .select('id')
              .timeout(const Duration(seconds: 15));

          if (data.isEmpty) {
            throw Exception(
              'Update failed. Profile not found or permission denied.',
            );
          }

          try {
            final oldRoomRow = await _supabase
                .from('rooms')
                .select('id')
                .eq('room_number', currentRoom)
                .maybeSingle()
                .timeout(const Duration(seconds: 15));
            if (oldRoomRow != null) {
              await _supabase
                  .from('beds')
                  .update({'is_occupied': false, 'resident_id': null})
                  .eq('room_id', oldRoomRow['id'])
                  .eq('bed_identifier', currentBed)
                  .timeout(const Duration(seconds: 15));
            }
            final newRoomRow = await _supabase
                .from('rooms')
                .select('id')
                .eq('room_number', toRoom)
                .maybeSingle()
                .timeout(const Duration(seconds: 15));
            if (newRoomRow != null) {
              await _supabase
                  .from('beds')
                  .update({'is_occupied': true, 'resident_id': resId})
                  .eq('room_id', newRoomRow['id'])
                  .eq('bed_identifier', toBed)
                  .timeout(const Duration(seconds: 15));
            }
          } catch (_) {}

          _roomActionState.succeed();
          await _fetchData();
          try {
            await AdminActionsBus.instance.broadcast('room_updated');
          } catch (e) {
            reportAppError(e, source: 'Room update notification');
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: ThemeColors.brand700,
                content: Text(
                  '${occupant['name']} transferred to Room $toRoom • Bed $toBed',
                ),
              ),
            );
          }
        } catch (e) {
          if (mounted) {
            _handleRoomFailure(e, 'Could not transfer this resident.');
          }
        } finally {
          if (mounted) setState(() => _isUpdatingRoom = false);
        }
      }
    }
  }

  // --- MODALS ---

  void _showResidentManagementSheet(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) {
    final name = occupant['name']?.toString() ?? 'Resident';
    final avatar = occupant['avatar_url']?.toString();
    final phone = occupant['phone']?.toString() ?? 'Not provided';
    final guardianName = occupant['guardian_name']?.toString();
    final guardianPhone = occupant['guardian_phone']?.toString();
    final inst = occupant['institution']?.toString();
    final depositPaid = occupant['deposit_paid'] == true;

    showMotionBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: ThemeColors.surfaceContainer),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: ThemeColors.ink500.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: ThemeColors.mint100,
                    backgroundImage: avatar != null
                        ? NetworkImage(avatar)
                        : null,
                    child: avatar == null
                        ? Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: TextStyle(
                              color: ThemeColors.brand700,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: ThemeColors.mint100,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Room $roomNo • Bed $bedNo',
                                style: TextStyle(
                                  color: ThemeColors.brand700,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (inst != null && inst.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  inst,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ThemeColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ThemeColors.surfaceContainer),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.phone_rounded,
                          size: 18,
                          color: ThemeColors.ink500,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            phone,
                            style: TextStyle(
                              color: ThemeColors.ink900,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (phone != 'Not provided') ...[
                          MotionPress(
                            child: IconButton(
                              icon: Icon(
                                Icons.call,
                                size: 18,
                                color: ThemeColors.brand700,
                              ),
                              onPressed: () => _makePhoneCall(phone),
                              tooltip: 'Call Resident',
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                          MotionPress(
                            child: IconButton(
                              icon: const Icon(
                                Icons.chat,
                                size: 18,
                                color: Colors.green,
                              ),
                              onPressed: () => _launchWhatsApp(phone, name),
                              tooltip: 'WhatsApp',
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (guardianPhone != null && guardianPhone.isNotEmpty) ...[
                      Divider(color: ThemeColors.surfaceContainer, height: 16),
                      Row(
                        children: [
                          Icon(
                            Icons.family_restroom_rounded,
                            size: 18,
                            color: ThemeColors.ink500,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Guardian: ${guardianName ?? 'Parent'}',
                                  style: TextStyle(
                                    color: ThemeColors.ink900,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  guardianPhone,
                                  style: TextStyle(
                                    color: ThemeColors.ink500,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          MotionPress(
                            child: IconButton(
                              icon: Icon(
                                Icons.call,
                                size: 18,
                                color: ThemeColors.brand700,
                              ),
                              onPressed: () => _makePhoneCall(guardianPhone),
                              tooltip: 'Call Guardian',
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                    ],
                    Divider(color: ThemeColors.surfaceContainer, height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Security Deposit Status',
                          style: TextStyle(
                            color: ThemeColors.ink700,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: depositPaid
                                ? ThemeColors.mint100
                                : ThemeColors.warningBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            depositPaid ? 'PAID' : 'PENDING',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: depositPaid
                                  ? ThemeColors.brand700
                                  : ThemeColors.statusWarning,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _transferResident(occupant, roomNo, bedNo);
                      },
                      icon: Icon(
                        Icons.swap_horiz_rounded,
                        size: 18,
                        color: ThemeColors.brand700,
                      ),
                      label: Text(
                        'Transfer Bed',
                        style: TextStyle(
                          color: ThemeColors.brand700,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: ThemeColors.brand700),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _unassignResident(occupant, roomNo, bedNo);
                      },
                      icon: const Icon(Icons.person_remove_rounded, size: 18),
                      label: const Text(
                        'Vacate Bed',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ThemeColors.statusDanger,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _showRoomDetailsSheet(
    Map<String, dynamic> room,
    Map<String, dynamic> floor,
  ) {
    final roomNo = room['room_number'] as String;
    final capacity = room['capacity'] as int;
    final roomType = room['type'] as String;
    final floorName = floor['floor_name'] as String;

    final List<Map<String, dynamic>> roomOccupants = [];
    int vacantCount = 0;

    for (int i = 1; i <= capacity; i++) {
      final bedNo = '$i';
      final occ = _getOccupant(roomNo, bedNo);
      if (occ != null) {
        roomOccupants.add({...occ, 'bed_number': bedNo});
      } else {
        vacantCount++;
      }
    }

    showMotionBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.7,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: ThemeColors.surfaceContainer),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: ThemeColors.ink500.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Room $roomNo Overview',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$floorName • $roomType ($capacity Beds)',
                        style: TextStyle(
                          fontSize: 13,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: vacantCount == 0
                          ? ThemeColors.surfaceContainer
                          : ThemeColors.mint100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      vacantCount == 0
                          ? 'FULLY OCCUPIED'
                          : '$vacantCount VACANT',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: vacantCount == 0
                            ? ThemeColors.ink500
                            : ThemeColors.brand700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'ROOMMATES & BED ALLOCATION',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                  color: ThemeColors.ink500,
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: capacity,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    color: ThemeColors.surfaceContainer.withValues(alpha: 0.5),
                  ),
                  itemBuilder: (context, index) {
                    final bedNo = '${index + 1}';
                    final occ = _getOccupant(roomNo, bedNo);

                    if (occ != null) {
                      final name = occ['name']?.toString() ?? 'Resident';
                      final phone = occ['phone']?.toString() ?? 'No phone';
                      final avatar = occ['avatar_url']?.toString();

                      return MotionEntrance(
                        index: index,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: ThemeColors.mint100,
                            backgroundImage: avatar != null
                                ? NetworkImage(avatar)
                                : null,
                            child: avatar == null
                                ? Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : '?',
                                    style: TextStyle(
                                      color: ThemeColors.brand700,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  )
                                : null,
                          ),
                          title: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ThemeColors.mint100,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'Bed $bedNo',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.brand700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: ThemeColors.ink900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            phone,
                            style: TextStyle(
                              fontSize: 11,
                              color: ThemeColors.ink500,
                            ),
                          ),
                          trailing: MotionPress(
                            child: IconButton(
                              icon: Icon(
                                Icons.more_vert_rounded,
                                color: ThemeColors.ink500,
                                size: 20,
                              ),
                              onPressed: () {
                                Navigator.pop(context);
                                _showResidentManagementSheet(
                                  occ,
                                  roomNo,
                                  bedNo,
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    } else {
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: ThemeColors.surface,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.single_bed_outlined,
                            color: ThemeColors.ink500,
                            size: 18,
                          ),
                        ),
                        title: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: ThemeColors.surfaceContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Bed $bedNo',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: ThemeColors.ink500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Vacant Spot',
                              style: TextStyle(
                                color: ThemeColors.ink500,
                                fontSize: 13,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ],
                        ),
                        trailing: TextButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            _assignResident(roomNo, bedNo);
                          },
                          icon: Icon(
                            Icons.add,
                            size: 14,
                            color: ThemeColors.brand700,
                          ),
                          label: Text(
                            'Assign',
                            style: TextStyle(
                              color: ThemeColors.brand700,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showUnassignedResidentsSheet() {
    final unassigned = _unassignedResidents;

    showMotionBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: ThemeColors.surfaceContainer),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: ThemeColors.ink500.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Unassigned Residents',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${unassigned.length} residents awaiting room allocation',
                        style: TextStyle(
                          fontSize: 13,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.warningBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'ACTION NEEDED',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.statusWarning,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: unassigned.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 48,
                              color: ThemeColors.brand700,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'All residents have rooms assigned!',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: unassigned.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: ThemeColors.surfaceContainer.withValues(
                            alpha: 0.5,
                          ),
                        ),
                        itemBuilder: (context, index) {
                          final res = unassigned[index];
                          final name = res['name']?.toString() ?? 'Resident';
                          final phone = res['phone']?.toString() ?? 'No phone';
                          final avatar = res['avatar_url']?.toString();
                          final inst = res['institution']?.toString();

                          return MotionEntrance(
                            index: index,
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 4,
                              ),
                              leading: CircleAvatar(
                                radius: 20,
                                backgroundColor: ThemeColors.mint100,
                                backgroundImage: avatar != null
                                    ? NetworkImage(avatar)
                                    : null,
                                child: avatar == null
                                    ? Text(
                                        name.isNotEmpty
                                            ? name[0].toUpperCase()
                                            : '?',
                                        style: TextStyle(
                                          color: ThemeColors.brand700,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      )
                                    : null,
                              ),
                              title: Text(
                                name,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: ThemeColors.ink900,
                                ),
                              ),
                              subtitle: Text(
                                '$phone${inst != null && inst.isNotEmpty ? ' • $inst' : ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: ThemeColors.ink500,
                                ),
                              ),
                              trailing: MotionPress(
                                child: ElevatedButton(
                                  onPressed: () {
                                    Navigator.pop(context);
                                    final vacant = _getAllVacantBeds();
                                    if (vacant.isNotEmpty) {
                                      _assignResident(
                                        vacant.first['room_number'],
                                        vacant.first['bed_number'],
                                      );
                                    } else {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'No vacant beds available in the hostel.',
                                              ),
                                            ),
                                          );
                                    }
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: ThemeColors.brand700,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: const Text(
                                    'Assign Room',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  // --- EXTERNAL UTILITIES ---

  Future<void> _makePhoneCall(String phone) async {
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri.parse('tel:$cleanPhone');
    await _launchExternal(uri);
  }

  Future<void> _launchWhatsApp(String phone, String name) async {
    var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 10) digits = '91$digits';
    final uri = Uri.parse(
      'https://wa.me/$digits?text=${Uri.encodeComponent("Hello $name, regarding your room at Sabari's Nest:")}',
    );
    await _launchExternal(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _launchExternal(
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
  }) async {
    try {
      if (await launchUrl(uri, mode: mode)) return;
    } catch (_) {
      // Missing platform handlers and rejected platform calls share one retry path.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open this app. Please try again.'),
        ),
      );
    }
  }

  // --- BUILD WIDGETS ---

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: LoadStateView(
        state: _loadState,
        onRetry: _fetchData,
        loadingLabel: 'Loading rooms…',
        child: RefreshIndicator(
          color: ThemeColors.brand700,
          onRefresh: _fetchData,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MotionSwitcher(
                  animateSize: true,
                  retainOutgoing: false,
                  child: _requiresRoomRefresh
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: [
                              const Text(
                                'Refresh rooms to confirm the last result before making another change.',
                                textAlign: TextAlign.center,
                              ),
                              MotionPress(
                                child: TextButton(
                                  onPressed: _fetchData,
                                  child: const Text('Refresh rooms'),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                MotionSwitcher(
                  animateSize: true,
                  retainOutgoing: false,
                  child: _isUpdatingRoom
                      ? ListenableBuilder(
                          listenable: _roomActionState,
                          builder: (context, child) => Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              _roomActionState.isSlow
                                  ? 'Room changes are taking longer than expected. Please wait before trying again.'
                                  : 'Saving room changes…',
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                MotionEntrance(index: 0, child: _buildHeader()),
                const SizedBox(height: 18),
                MotionEntrance(index: 1, child: _buildOverviewCards()),
                MotionSwitcher(
                  animateSize: true,
                  retainOutgoing: false,
                  child: _residents.isEmpty
                      ? const AppEmptyState(
                          title: 'No residents yet.',
                          message: 'Vacant beds are available below.',
                        )
                      : const SizedBox.shrink(),
                ),
                if (_unassignedResidents.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  MotionEntrance(index: 2, child: _buildUnassignedBanner()),
                ],
                const SizedBox(height: 18),
                MotionEntrance(index: 3, child: _buildFilterAndSearchBar()),
                const SizedBox(height: 20),
                _buildFilteredFloors(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Room Matrix',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Live occupancy & bed allocations',
                style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
              ),
            ],
          ),
        ),
        BouncingButton(
          onTap: _fetchData,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ThemeColors.surface0,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ThemeColors.surfaceContainer),
            ),
            child: Icon(
              Icons.sync_rounded,
              color: ThemeColors.brand700,
              size: 20,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOverviewCards() {
    int totalCapacity = 0;
    int occupiedBeds = 0;

    for (var floor in _floorsTemplate) {
      for (var room in floor['rooms']) {
        final cap = (room['capacity'] as int);
        totalCapacity += cap;
        final roomNo = room['room_number'] as String;
        for (int i = 1; i <= cap; i++) {
          if (_getOccupant(roomNo, '$i') != null) {
            occupiedBeds++;
          }
        }
      }
    }

    final vacantBeds = (totalCapacity - occupiedBeds).clamp(0, totalCapacity);
    final occupancyPercent = totalCapacity > 0
        ? ((occupiedBeds / totalCapacity) * 100).toInt()
        : 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.surfaceContainer),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(
                        begin: totalCapacity > 0
                            ? occupiedBeds / totalCapacity
                            : 0.0,
                        end: totalCapacity > 0
                            ? occupiedBeds / totalCapacity
                            : 0.0,
                      ),
                      duration: AppMotion.durationOf(
                        context,
                        AppMotion.standard,
                      ),
                      curve: AppMotion.enter,
                      builder: (context, value, child) => MotionProgress(
                        child: CircularProgressIndicator(
                          value: value,
                          strokeWidth: 6,
                          backgroundColor: ThemeColors.surfaceContainer,
                          color: ThemeColors.brand700,
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        '$occupancyPercent%',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.brand700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hostel Occupancy',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$occupiedBeds of $totalCapacity total beds currently occupied',
                      style: TextStyle(fontSize: 12, color: ThemeColors.ink500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: ThemeColors.surfaceContainer),
          const SizedBox(height: 14),
          Row(
            children: [
              _buildMiniMetric(
                'Occupied',
                '$occupiedBeds Beds',
                ThemeColors.brand700,
                Icons.bed_rounded,
              ),
              Container(
                height: 28,
                width: 1,
                color: ThemeColors.surfaceContainer,
              ),
              _buildMiniMetric(
                'Available',
                '$vacantBeds Beds',
                ThemeColors.statusWarning,
                Icons.event_seat_rounded,
              ),
              Container(
                height: 28,
                width: 1,
                color: ThemeColors.surfaceContainer,
              ),
              _buildMiniMetric(
                'Total Rooms',
                '8 Rooms',
                ThemeColors.ink700,
                Icons.apartment_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniMetric(
    String label,
    String value,
    Color color,
    IconData icon,
  ) {
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MotionSwitcher(
                  retainOutgoing: false,
                  child: Text(
                    key: ValueKey(value),
                    value,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: ThemeColors.ink900,
                    ),
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 10, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnassignedBanner() {
    final count = _unassignedResidents.length;

    return BouncingButton(
      onTap: _showUnassignedResidentsSheet,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: ThemeColors.warningBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: ThemeColors.statusWarning.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: ThemeColors.statusWarning.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.person_add_alt_1_rounded,
                color: ThemeColors.statusWarning,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count Registered Resident${count > 1 ? 's' : ''} Awaiting Room',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: ThemeColors.statusWarning,
                    ),
                  ),
                  Text(
                    'Tap to review and allocate beds',
                    style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: ThemeColors.statusWarning),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterAndSearchBar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ThemeColors.surfaceContainer),
          ),
          child: TextField(
            controller: _searchController,
            style: TextStyle(color: ThemeColors.ink900, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Search resident, phone, or room (e.g. F1, Visagan)...',
              hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 13),
              prefixIcon: Icon(
                Icons.search_rounded,
                color: ThemeColors.ink500,
                size: 20,
              ),
              suffixIcon: _searchQuery.isNotEmpty
                  ? MotionPress(
                      child: IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: ThemeColors.ink500,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildFilterDropdowns(),
      ],
    );
  }

  Widget _buildFilterDropdowns() {
    return Row(
      children: [
        Expanded(child: _buildFloorDropdown()),
        const SizedBox(width: 10),
        Expanded(child: _buildOccupancyDropdown()),
      ],
    );
  }

  Widget _buildFloorDropdown() {
    final isFiltered = _selectedFloorFilter != null;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFiltered
              ? ThemeColors.brand700
              : ThemeColors.surfaceContainer,
          width: isFiltered ? 1.5 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: _selectedFloorFilter,
          isExpanded: true,
          dropdownColor: ThemeColors.surface0,
          borderRadius: BorderRadius.circular(12),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: ThemeColors.ink500,
            size: 20,
          ),
          style: TextStyle(
            color: ThemeColors.ink900,
            fontSize: 13,
            fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
          ),
          items: [
            DropdownMenuItem<int?>(
              value: null,
              child: Row(
                children: [
                  Icon(
                    Icons.layers_rounded,
                    size: 16,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('All Floors', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
            ..._floorsTemplate.map((floor) {
              final floorNum = floor['floor_number'] as int;
              final floorName =
                  floor['floor_name']?.toString() ?? 'Floor $floorNum';
              return DropdownMenuItem<int?>(
                value: floorNum,
                child: Row(
                  children: [
                    Icon(
                      Icons.stairs_rounded,
                      size: 16,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(floorName, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              );
            }),
          ],
          onChanged: (val) => setState(() => _selectedFloorFilter = val),
        ),
      ),
    );
  }

  Widget _buildOccupancyDropdown() {
    final isFiltered = _occupancyFilter != 'all';
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFiltered
              ? ThemeColors.brand700
              : ThemeColors.surfaceContainer,
          width: isFiltered ? 1.5 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _occupancyFilter,
          isExpanded: true,
          dropdownColor: ThemeColors.surface0,
          borderRadius: BorderRadius.circular(12),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: ThemeColors.ink500,
            size: 20,
          ),
          style: TextStyle(
            color: ThemeColors.ink900,
            fontSize: 13,
            fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
          ),
          items: [
            DropdownMenuItem(
              value: 'all',
              child: Row(
                children: [
                  Icon(
                    Icons.meeting_room_rounded,
                    size: 16,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('All Rooms', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'available',
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ThemeColors.brand700,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Available Beds',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'full',
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ThemeColors.ink500,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Full Rooms', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          ],
          onChanged: (val) {
            if (val != null) setState(() => _occupancyFilter = val);
          },
        ),
      ),
    );
  }

  Widget _buildFilteredFloors() {
    final floorsToRender = _floorsTemplate.where((floor) {
      if (_selectedFloorFilter != null &&
          floor['floor_number'] != _selectedFloorFilter) {
        return false;
      }
      return true;
    }).toList();

    int totalVisibleRooms = 0;

    final renderedSections = floorsToRender.map((floor) {
      final rooms = (floor['rooms'] as List).where((room) {
        final roomNo = room['room_number'] as String;
        final capacity = room['capacity'] as int;

        int vacant = 0;
        bool hasMatchingOccupant = false;

        for (int i = 1; i <= capacity; i++) {
          final occ = _getOccupant(roomNo, '$i');
          if (occ == null) {
            vacant++;
          } else if (_searchQuery.isNotEmpty) {
            final name = (occ['name'] ?? '').toString().toLowerCase();
            final phone = (occ['phone'] ?? '').toString().toLowerCase();
            final inst = (occ['institution'] ?? '').toString().toLowerCase();
            final q = _searchQuery.toLowerCase();
            if (name.contains(q) || phone.contains(q) || inst.contains(q)) {
              hasMatchingOccupant = true;
            }
          }
        }

        // Apply Occupancy Filter
        if (_occupancyFilter == 'available' && vacant == 0) return false;
        if (_occupancyFilter == 'full' && vacant > 0) return false;

        // Apply Search Filter
        if (_searchQuery.isNotEmpty) {
          final q = _searchQuery.toLowerCase();
          final matchesRoomNo = roomNo.toLowerCase().contains(q);
          final matchesType = (room['type'] as String).toLowerCase().contains(
            q,
          );
          if (!matchesRoomNo && !matchesType && !hasMatchingOccupant) {
            return false;
          }
        }

        return true;
      }).toList();

      totalVisibleRooms += rooms.length;

      if (rooms.isEmpty) return const SizedBox.shrink();

      return _buildFloorSection(floor, rooms);
    }).toList();

    if (totalVisibleRooms == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 54,
                color: ThemeColors.ink500.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 12),
              Text(
                'No rooms or occupants match your filters',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Try clearing your search query or selecting "All Floors"',
                style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
              ),
              const SizedBox(height: 16),
              MotionPress(
                child: OutlinedButton(
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _selectedFloorFilter = null;
                      _occupancyFilter = 'all';
                    });
                  },
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: ThemeColors.brand700),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    'Reset Filters',
                    style: TextStyle(
                      color: ThemeColors.brand700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(children: renderedSections);
  }

  Widget _buildFloorSection(Map<String, dynamic> floor, List<dynamic> rooms) {
    final floorName = floor['floor_name'] as String;

    int floorTotalBeds = 0;
    int floorOccupiedBeds = 0;

    for (var r in (floor['rooms'] as List)) {
      final cap = r['capacity'] as int;
      floorTotalBeds += cap;
      final roomNo = r['room_number'] as String;
      for (int i = 1; i <= cap; i++) {
        if (_getOccupant(roomNo, '$i') != null) {
          floorOccupiedBeds++;
        }
      }
    }

    final floorPercent = floorTotalBeds > 0
        ? ((floorOccupiedBeds / floorTotalBeds) * 100).toInt()
        : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: ThemeColors.mint100,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.stairs_rounded,
                        color: ThemeColors.brand700,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        floorName,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.6,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: ThemeColors.surfaceContainer),
                    ),
                    child: Text(
                      '$floorOccupiedBeds / $floorTotalBeds Beds ($floorPercent%)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ThemeColors.ink700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ...rooms.indexed.map(
          (entry) => MotionEntrance(
            key: ValueKey(entry.$2['room_number']),
            index: entry.$1,
            child: _buildRoomCard(entry.$2 as Map<String, dynamic>, floor),
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildRoomCard(Map<String, dynamic> room, Map<String, dynamic> floor) {
    final roomNo = room['room_number'] as String;
    final capacity = room['capacity'] as int;
    final roomType = room['type'] as String;

    int vacantCount = 0;
    for (int i = 1; i <= capacity; i++) {
      if (_getOccupant(roomNo, '$i') == null) vacantCount++;
    }

    final occupiedCount = capacity - vacantCount;
    final isFull = vacantCount == 0;
    final fillRatio = capacity > 0 ? (occupiedCount / capacity) : 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ThemeColors.surfaceContainer),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: ThemeColors.surfaceContainer.withValues(alpha: 0.8),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isFull
                              ? ThemeColors.surfaceContainer
                              : ThemeColors.mint100,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.meeting_room_rounded,
                          color: isFull
                              ? ThemeColors.ink500
                              : ThemeColors.brand700,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Room $roomNo',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: ThemeColors.ink900,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '$roomType \u2022 $occupiedCount/$capacity Occupied',
                              style: TextStyle(
                                fontSize: 12,
                                color: ThemeColors.ink500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isFull
                            ? ThemeColors.surfaceContainer
                            : ThemeColors.mint100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isFull ? 'FULL' : '$vacantCount VACANT',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: isFull
                              ? ThemeColors.ink500
                              : ThemeColors.brand700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    MotionPress(
                      child: IconButton(
                        icon: Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: ThemeColors.ink500,
                        ),
                        tooltip: 'Room Details',
                        onPressed: () => _showRoomDetailsSheet(room, floor),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.zero,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: fillRatio, end: fillRatio),
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.enter,
              builder: (context, value, child) => MotionProgress(
                child: LinearProgressIndicator(
                  value: value,
                  minHeight: 3.5,
                  backgroundColor: ThemeColors.surfaceContainer.withValues(
                    alpha: 0.3,
                  ),
                  color: isFull ? ThemeColors.ink500 : ThemeColors.brand700,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final standardColumns = constraints.maxWidth > 550 ? 3 : 2;
                final textScale =
                    MediaQuery.textScalerOf(context).scale(12) / 12;
                final columns = (constraints.maxWidth / (140 * textScale))
                    .floor()
                    .clamp(1, standardColumns);
                final itemWidth =
                    (constraints.maxWidth - (columns - 1) * 10) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: List.generate(capacity, (index) {
                    final bedNo = '${index + 1}';
                    final occupant = _getOccupant(roomNo, bedNo);
                    return SizedBox(
                      width: itemWidth,
                      height:
                          96 +
                          (MediaQuery.textScalerOf(context).scale(12) - 12)
                                  .clamp(0, double.infinity) *
                              4,
                      child: _buildBedTile(roomNo, bedNo, occupant),
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBedTile(
    String roomNo,
    String bedNo,
    Map<String, dynamic>? occupant,
  ) {
    final isVacant = occupant == null;

    if (isVacant) {
      return BouncingButton(
        onTap: _roomActionsDisabled
            ? null
            : () => _assignResident(roomNo, bedNo),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: ThemeColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: ThemeColors.surfaceContainer,
              style: BorderStyle.solid,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.surfaceContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Bed $bedNo',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink500,
                      ),
                    ),
                  ),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: ThemeColors.statusWarning,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: ThemeColors.mint100,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.add,
                      size: 14,
                      color: ThemeColors.brand700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vacant',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.brand700,
                          ),
                        ),
                        Text(
                          'Tap to assign',
                          style: TextStyle(
                            fontSize: 10,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final name = occupant['name']?.toString() ?? 'Resident';
    final avatar = occupant['avatar_url']?.toString();
    final phone = occupant['phone']?.toString() ?? '';

    return BouncingButton(
      onTap: _roomActionsDisabled
          ? null
          : () => _showResidentManagementSheet(occupant, roomNo, bedNo),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: ThemeColors.mint100.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: ThemeColors.brand700.withValues(alpha: 0.3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: ThemeColors.mint100,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Bed $bedNo',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: ThemeColors.brand700,
                    ),
                  ),
                ),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: ThemeColors.brand700,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: ThemeColors.mint100,
                  backgroundImage: avatar != null ? NetworkImage(avatar) : null,
                  child: avatar == null
                      ? Text(
                          name.isNotEmpty ? name[0].toUpperCase() : '?',
                          style: TextStyle(
                            color: ThemeColors.brand700,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      if (phone.isNotEmpty)
                        Text(
                          phone,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            color: ThemeColors.ink500,
                          ),
                        ),
                    ],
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
