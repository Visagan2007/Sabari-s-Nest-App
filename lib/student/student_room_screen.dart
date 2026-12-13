import 'dart:math' as math;
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../shared/utils/bed_number.dart';
import '../shared/widgets/bouncing_button.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/network/external_uri.dart';
import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../core/state/load_state.dart';
import '../core/services/student_read_cache.dart';

class StudentRoomScreen extends StatefulWidget {
  const StudentRoomScreen({super.key});

  @override
  State<StudentRoomScreen> createState() => _StudentRoomScreenState();
}

class _StudentRoomScreenState extends State<StudentRoomScreen> {
  static const _cacheKey = 'room';
  final _supabase = Supabase.instance.client;
  String? get _cacheScope =>
      StudentReadCache.scopeFor(_supabase.auth.currentSession);

  final _load = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadRoomData);
  String? _roomNo;
  String? _myBedNo;
  int? _dbFloorNumber;
  bool _assignmentOnly = false;
  List<Map<String, dynamic>> _allOccupants = [];
  List<Map<String, dynamic>> _dbBeds = [];

  RealtimeChannel? _profileChannel;
  RealtimeChannel? _roomOccupantsChannel;
  StreamSubscription<AdminAction>? _adminSub;

  // Known template capacities for Sabari's Nest rooms
  static const Map<String, int> _knownCapacities = {
    'F1': 4,
    'F2': 4,
    'F3': 6,
    'F4': 5,
    'F5': 8,
    'S1': 5,
    'S2': 6,
    'S3': 6,
  };

  @override
  void initState() {
    super.initState();
    _fetchRoomData();
    unawaited(_restoreRoomAssignment());
    _setupProfileRealtime();
    _adminSub = AdminActionsBus.instance
        .on('room_updated')
        .listen((_) => _refresh.schedule());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void dispose() {
    _refresh.dispose();
    _load.dispose();
    _adminSub?.cancel();
    if (_profileChannel != null) {
      _supabase.removeChannel(_profileChannel!);
      _profileChannel = null;
    }
    _cleanupRoomChannels();
    super.dispose();
  }

  void _cleanupRoomChannels() {
    if (_roomOccupantsChannel != null) {
      _supabase.removeChannel(_roomOccupantsChannel!);
      _roomOccupantsChannel = null;
    }
  }

  void _setupProfileRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    _profileChannel = _supabase
        .channel('student_room_profile_${user.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: user.id,
          ),
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .subscribe();
  }

  void _setupRoomSpecificRealtime(String roomNo) {
    _cleanupRoomChannels();

    _roomOccupantsChannel = _supabase
        .channel('student_room_occupants_$roomNo')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'room_no',
            value: roomNo,
          ),
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .subscribe();
  }

  Future<void> _fetchRoomData() => _refresh.refresh();

  Future<void> _restoreRoomAssignment() async {
    final scope = _cacheScope;
    if (scope == null) return;
    final saved = await StudentReadCache.instance.read(scope, _cacheKey, (
      json,
    ) {
      final data = json as Map;
      return (
        room: data['room_no'] as String?,
        bed: data['bed_no'] as String?,
        floor: data['floor_number'] as int?,
      );
    });
    if (!mounted || saved == null || _cacheScope != scope || _load.hasLoaded) {
      return;
    }
    _load.seedCached(empty: saved.room == null);
    if (!_load.hasCachedSnapshot) return;
    setState(() {
      _roomNo = saved.room;
      _myBedNo = saved.bed;
      _dbFloorNumber = saved.floor;
      _assignmentOnly = true;
    });
  }

  Future<void> _loadRoomData() async {
    if (!mounted) return;
    _load.begin();
    final user = _supabase.auth.currentUser;
    final scope = _cacheScope;
    if (user == null) {
      _load.fail(const AppSessionExpiredException());
      return;
    }

    try {
      final elapsed = Stopwatch()..start();
      final myProfileRes = await _supabase
          .from('profiles')
          .select('room_no, bed_no')
          .eq('id', user.id)
          .maybeSingle()
          .retry(enabled: false)
          .timeout(StudentReadCache.requestTimeout);

      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != user.id || _cacheScope != scope) {
        throw const AppSessionExpiredException();
      }
      if (myProfileRes == null) {
        throw const AppPermissionDeniedException();
      }

      final newRoomNo = myProfileRes['room_no']?.toString().trim();
      final newBedNo = myProfileRes['bed_no']?.toString().trim();

      if (newRoomNo == null || newRoomNo.isEmpty) {
        setState(() {
          _roomNo = null;
          _myBedNo = null;
          _allOccupants = [];
          _dbBeds = [];
          _dbFloorNumber = null;
          _assignmentOnly = false;
        });
        _load.succeed(empty: true);
        if (scope != null && _cacheScope == scope) {
          unawaited(
            StudentReadCache.instance.write(scope, _cacheKey, const {}),
          );
        }
        _cleanupRoomChannels();
        return;
      }

      final bool roomChanged = _roomNo != newRoomNo;
      if (roomChanged ||
          !_load.hasLoaded ||
          _load.hasCachedSnapshot ||
          _myBedNo != newBedNo) {
        // The assignment is available independently of the occupant list.
        // Drop the old room's data as soon as a new assignment is verified.
        _cleanupRoomChannels();
        setState(() {
          _roomNo = newRoomNo;
          _myBedNo = newBedNo;
          _allOccupants = [];
          _dbBeds = [];
          if (roomChanged) _dbFloorNumber = null;
          _assignmentOnly = true;
        });
        _load.seed();
        _load.begin();
        if (scope != null) {
          unawaited(
            StudentReadCache.instance.write(scope, _cacheKey, {
              'room_no': newRoomNo,
              'bed_no': newBedNo,
              'floor_number': _dbFloorNumber,
            }),
          );
        }
      }

      // Fetch occupants and room/beds definitions within the same read budget.
      final occupantsFuture = _fetchRoommates(newRoomNo);
      final roomAndBedsFuture = _fetchRoomAndBedsSafe(newRoomNo);

      final results = await Future.wait<dynamic>(
        [occupantsFuture, roomAndBedsFuture],
        eagerError: true,
      ).timeout(StudentReadCache.requestTimeout - elapsed.elapsed);

      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != user.id || _cacheScope != scope) {
        throw const AppSessionExpiredException();
      }

      final occupantsRes = List<Map<String, dynamic>>.from(results[0] as List);
      final roomAndBeds = results[1] as Map<String, dynamic>;

      setState(() {
        _roomNo = newRoomNo;
        _myBedNo = newBedNo;
        _allOccupants = occupantsRes
            .map((row) {
              final name = row['name']?.toString().trim() ?? '';
              return {
                ...row,
                'name': name.isEmpty ? 'Roommate' : name,
                'avatar_url': parseHttpsUri(row['avatar_url'])?.toString(),
              };
            })
            .toList(growable: false);
        _dbFloorNumber = roomAndBeds['floor_number'] as int?;
        _dbBeds = roomAndBeds['beds'] as List<Map<String, dynamic>>;
        _assignmentOnly = false;
      });
      _load.succeed();
      if (scope != null && _cacheScope == scope) {
        unawaited(
          StudentReadCache.instance.write(scope, _cacheKey, {
            'room_no': _roomNo,
            'bed_no': _myBedNo,
            'floor_number': _dbFloorNumber,
          }),
        );
      }

      if (_roomOccupantsChannel == null) {
        _setupRoomSpecificRealtime(newRoomNo);
      }
    } catch (e) {
      final kind = AppFailure.from(e).kind;
      if (scope != null &&
          (kind == FailureKind.permission ||
              kind == FailureKind.sessionExpired)) {
        unawaited(StudentReadCache.instance.remove(scope, _cacheKey));
      }
      if (mounted) {
        _load.fail(e);
      }
    }
  }

  Future<List<Map<String, dynamic>>> _fetchRoommates(String roomNo) async {
    try {
      final rows = await _supabase.rpc('get_my_roommates');
      return List<Map<String, dynamic>>.from(rows as List);
    } on PostgrestException catch (error) {
      // Compatibility while the accompanying migration awaits deployment.
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
      return await _supabase
          .from('profiles')
          .select('id, name, phone, institution, room_no, bed_no, avatar_url')
          .eq('room_no', roomNo)
          .order('bed_no')
          .retry(enabled: false);
    }
  }

  Future<Map<String, dynamic>> _fetchRoomAndBedsSafe(String roomNo) async {
    try {
      final roomRow = await _supabase
          .from('rooms')
          .select('id, floor_number, room_number')
          .eq('room_number', roomNo)
          .maybeSingle()
          .retry(enabled: false);

      int? floorNumber;
      List<Map<String, dynamic>> beds = [];

      if (roomRow != null) {
        floorNumber = roomRow['floor_number'] as int?;
        final roomId = roomRow['id'];
        if (roomId != null) {
          final bedsRes = await _supabase
              .from('beds')
              .select('id, bed_identifier, is_occupied, resident_id')
              .eq('room_id', roomId)
              .order('bed_identifier')
              .retry(enabled: false);
          beds = List<Map<String, dynamic>>.from(bedsRes);
          // Sort beds in ascending numerical order (Bed 1, Bed 2, Bed 3, Bed 4...)
          beds.sort((a, b) {
            final aStr = _formatBedNo(a['bed_identifier']);
            final bStr = _formatBedNo(b['bed_identifier']);
            final aNum = int.tryParse(aStr) ?? 999;
            final bNum = int.tryParse(bStr) ?? 999;
            if (aNum != bNum) return aNum.compareTo(bNum);
            return aStr.compareTo(bStr);
          });
        }
      }
      return {'floor_number': floorNumber, 'beds': beds};
    } catch (e) {
      reportAppError(e, source: 'student.room_definitions');
      if (e is! PostgrestException ||
          !const {'42P01', '42703', 'PGRST204', 'PGRST205'}.contains(e.code)) {
        rethrow;
      }
      return {'floor_number': null, 'beds': <Map<String, dynamic>>[]};
    }
  }

  String _formatBedNo(Object? bedNo) {
    final identifier = bedNo?.toString().trim() ?? '';
    return identifier.isEmpty ? '?' : normalizedBedNumber(identifier);
  }

  int get _roomCapacity {
    if (_dbBeds.isNotEmpty) {
      return math.max(_dbBeds.length, _allOccupants.length);
    }
    if (_roomNo == null) return 4;
    final upper = _roomNo!.toUpperCase().trim();
    if (_knownCapacities.containsKey(upper)) {
      return math.max(_knownCapacities[upper]!, _allOccupants.length);
    }
    // Infer from bed numbers or default to at least 4
    int maxBed = 4;
    for (final o in _allOccupants) {
      final bedStr = _formatBedNo(o['bed_no']);
      final parsed = int.tryParse(bedStr);
      if (parsed != null && parsed > maxBed) {
        maxBed = parsed;
      }
    }
    return math.max(maxBed, _allOccupants.length);
  }

  String get _floorName {
    if (_dbFloorNumber != null) {
      if (_dbFloorNumber == 0) return 'Ground Floor';
      if (_dbFloorNumber == 1) return '1st Floor';
      if (_dbFloorNumber == 2) return '2nd Floor';
      if (_dbFloorNumber == 3) return '3rd Floor';
      return '${_dbFloorNumber}th Floor';
    }
    if (_roomNo == null) return 'Hostel Wing';
    final upper = _roomNo!.toUpperCase().trim();
    if (upper.startsWith('F') || upper.startsWith('1')) {
      return '1st Floor';
    } else if (upper.startsWith('S') || upper.startsWith('2')) {
      return '2nd Floor';
    } else if (upper.startsWith('G') || upper.startsWith('0')) {
      return 'Ground Floor';
    } else if (upper.startsWith('T') || upper.startsWith('3')) {
      return '3rd Floor';
    }
    return 'Residential Wing';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: LoadStateView(
            state: _load,
            onRetry: _fetchRoomData,
            loadingLabel: 'Loading your room…',
            empty: _buildNotAssigned(),
            child: _roomNo == null
                ? _buildNotAssigned()
                : RefreshIndicator(
                    onRefresh: _fetchRoomData,
                    color: ThemeColors.brand700,
                    backgroundColor: ThemeColors.surface0,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Hero Room Showcase
                          MotionEntrance(index: 0, child: _buildHeroRoomCard()),
                          if (!_assignmentOnly) ...[
                            const SizedBox(height: 20),
                            MotionEntrance(
                              index: 1,
                              child: _buildBedLayoutSection(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // 1. HERO ROOM SHOWCASE
  // ==========================================

  Widget _buildHeroRoomCard() {
    final isDark = ThemeColors.isDark;
    final totalCapacity = _roomCapacity;
    final occupiedCount = _allOccupants.length;
    final vacantCount = math.max(0, totalCapacity - occupiedCount);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF1E2D25), Color(0xFF121B16)]
              : const [Color(0xFF28483F), Color(0xFF1C342D)],
        ),
        border: Border.all(
          color: isDark
              ? const Color(0xFF81C784).withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.2),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.15),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Background ambient decoration circles
          Positioned(
            right: -25,
            top: -25,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (isDark ? const Color(0xFF81C784) : Colors.white)
                    .withValues(alpha: 0.05),
              ),
            ),
          ),
          Positioned(
            right: 40,
            bottom: -35,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (isDark ? const Color(0xFF81C784) : Colors.white)
                    .withValues(alpha: 0.04),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: Room Subtitle + Bed Badge
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.meeting_room_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ROOM ASSIGNMENT',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.1,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                              ),
                              Text(
                                _floorName,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    // Bed Number Pill
                    if (_myBedNo != null && _myBedNo!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (isDark ? const Color(0xFF81C784) : Colors.white)
                                  .withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color:
                                (isDark
                                        ? const Color(0xFF81C784)
                                        : Colors.white)
                                    .withValues(alpha: 0.4),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bed_rounded,
                              size: 13,
                              color: isDark
                                  ? const Color(0xFF81C784)
                                  : Colors.white,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Your Bed: #${_formatBedNo(_myBedNo)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: isDark
                                      ? const Color(0xFF81C784)
                                      : Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Main Room Number
                Text(
                  'Room $_roomNo',
                  style: const TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: Colors.white,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _assignmentOnly
                      ? 'Roommates and occupancy appear when room details load.'
                      : '$totalCapacity-Sharing Room • Sabari\'s Nest Hostel',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
                if (!_assignmentOnly) const SizedBox(height: 18),

                // Segmented Progress Bar for Bed Occupancy
                if (!_assignmentOnly)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Occupancy: $occupiedCount of $totalCapacity Beds',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            vacantCount == 0
                                ? 'Fully Occupied'
                                : '$vacantCount Available',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: vacantCount == 0
                                  ? (isDark
                                        ? const Color(0xFF81C784)
                                        : const Color(0xFFA5D6A7))
                                  : const Color(0xFFFFD54F),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Multi-segment progress bar
                      Row(
                        children: List.generate(totalCapacity, (index) {
                          final isFilled = index < occupiedCount;
                          return Expanded(
                            child: Container(
                              height: 6,
                              margin: EdgeInsets.only(
                                right: index == totalCapacity - 1 ? 0 : 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: isFilled
                                    ? (isDark
                                          ? const Color(0xFF81C784)
                                          : const Color(0xFF80E27E))
                                    : Colors.white.withValues(alpha: 0.18),
                                boxShadow: isFilled
                                    ? [
                                        BoxShadow(
                                          color:
                                              (isDark
                                                      ? const Color(0xFF81C784)
                                                      : const Color(0xFF80E27E))
                                                  .withValues(alpha: 0.4),
                                          blurRadius: 4,
                                          offset: const Offset(0, 1),
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // 2. INTERACTIVE BED LAYOUT MATRIX
  // ==========================================

  Widget _buildBedLayoutSection() {
    final currentUserId = _supabase.auth.currentUser?.id;
    final totalCapacity = _roomCapacity;

    // Map occupants by bed number and by resident id
    final occupantByBed = <String, Map<String, dynamic>>{};
    final occupantById = <String, Map<String, dynamic>>{};
    final unassignedBedOccupants = <Map<String, dynamic>>[];

    for (final o in _allOccupants) {
      final oId = o['id']?.toString();
      if (oId != null) {
        occupantById[oId] = o;
      }
      final b = o['bed_no']?.toString().trim();
      if (b != null && b.isNotEmpty) {
        occupantByBed[b] = o;
        final digits = bedNumberDigits(b);
        if (digits != null) {
          occupantByBed[digits] = o;
        }
        final legacyNumber = legacyBedNumber(b);
        if (legacyNumber != null) {
          occupantByBed.putIfAbsent(legacyNumber, () => o);
        }
      } else {
        unassignedBedOccupants.add(o);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'BED ALLOCATION',
          subtitle: 'Interactive layout & live occupancy',
          icon: Icons.grid_view_rounded,
        ),
        const SizedBox(height: 12),

        // Grid of Beds (Bed 1 first, followed by Bed 2, Bed 3, Bed 4...)
        LayoutBuilder(
          builder: (context, constraints) {
            final minCardWidth = math.max(
              150.0,
              MediaQuery.textScalerOf(context).scale(150),
            );
            final compactColumns = constraints.maxWidth < minCardWidth * 2 + 10
                ? 1
                : 2;
            final preferredCardWidth = math.max(
              240.0,
              MediaQuery.textScalerOf(context).scale(240),
            );
            final wideColumns =
                ((constraints.maxWidth + 10) / (preferredCardWidth + 10))
                    .floor();
            final columnCount = math.min(
              totalCapacity,
              math.max(compactColumns, math.min(4, wideColumns)),
            );
            // Beds were sorted when fetched. Resolve slots once, before the
            // builder, which may revisit an index or request them out of order.
            final slots = List.generate(totalCapacity, (index) {
              var bedIdentifier = (index + 1).toString();
              Map<String, dynamic>? occupant;
              if (index < _dbBeds.length) {
                final dbBed = _dbBeds[index];
                bedIdentifier = _formatBedNo(
                  dbBed['bed_identifier'] ?? bedIdentifier,
                );
                occupant = occupantById[dbBed['resident_id']?.toString()];
              }
              occupant ??= occupantByBed[bedIdentifier];
              return (bedIdentifier: bedIdentifier, occupant: occupant);
            });
            final allocated = {
              for (final slot in slots)
                if (slot.occupant != null) slot.occupant,
            };
            final unassigned = unassignedBedOccupants
                .where((occupant) => !allocated.contains(occupant))
                .iterator;
            for (var index = 0; index < slots.length; index++) {
              if (slots[index].occupant == null && unassigned.moveNext()) {
                slots[index] = (
                  bedIdentifier: slots[index].bedIdentifier,
                  occupant: unassigned.current,
                );
              }
            }

            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: totalCapacity,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columnCount,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.45,
              ),
              itemBuilder: (context, index) {
                final bedIdentifier = slots[index].bedIdentifier;
                final occupant = slots[index].occupant;

                final isMe =
                    occupant != null && occupant['id'] == currentUserId;
                final isOccupied = occupant != null;

                return MotionEntrance(
                  key: ValueKey('bed-$bedIdentifier'),
                  index: index,
                  child: _buildBedSlotCard(
                    bedNumber: bedIdentifier,
                    isOccupied: isOccupied,
                    isMe: isMe,
                    occupant: occupant,
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _buildBedSlotCard({
    required String bedNumber,
    required bool isOccupied,
    required bool isMe,
    Map<String, dynamic>? occupant,
  }) {
    final isDark = ThemeColors.isDark;

    if (isMe) {
      // Current student's bed (highlighted with brand green)
      return BouncingButton(
        onTap: () {
          _showMyBedModal(occupant);
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1B2A22) : const Color(0xFFE8F5E9),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
              width: 1.8,
            ),
            boxShadow: [
              BoxShadow(
                color: (isDark ? const Color(0xFF81C784) : ThemeColors.brand700)
                    .withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.bed_rounded,
                        size: 16,
                        color: isDark
                            ? const Color(0xFF81C784)
                            : ThemeColors.brand700,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Bed $bedNumber',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: isDark
                              ? const Color(0xFF81C784)
                              : ThemeColors.brand700,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF81C784)
                          : ThemeColors.brand700,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'YOU',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                        color: isDark ? const Color(0xFF0F1A13) : Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: ThemeColors.brand700,
                    backgroundImage: occupant?['avatar_url'] != null
                        ? ResizeImage(
                            NetworkImage(occupant!['avatar_url']),
                            width: 256,
                          )
                        : null,
                    onBackgroundImageError: occupant?['avatar_url'] == null
                        ? null
                        : (_, _) {},
                    child: occupant?['avatar_url'] == null
                        ? Text(
                            (occupant?['name']?.toString() ?? 'U')
                                .substring(0, 1)
                                .toUpperCase(),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onPrimary,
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
                          occupant?['name'] ?? 'You',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        Text(
                          'Your Bed',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700,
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

    if (isOccupied) {
      // Roommate's bed
      return BouncingButton(
        onTap: () {
          if (occupant != null) {
            _showRoommateModal(occupant);
          }
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ThemeColors.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ThemeColors.borderCard, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.bed_outlined,
                        size: 15,
                        color: ThemeColors.ink500,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Bed $bedNumber',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ThemeColors.ink700,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: Color(0xFF0284C7),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: ThemeColors.mint100,
                    backgroundImage: occupant?['avatar_url'] != null
                        ? ResizeImage(
                            NetworkImage(occupant!['avatar_url']),
                            width: 256,
                          )
                        : null,
                    onBackgroundImageError: occupant?['avatar_url'] == null
                        ? null
                        : (_, _) {},
                    child: occupant?['avatar_url'] == null
                        ? Text(
                            (occupant?['name']?.toString() ?? 'R')
                                .substring(0, 1)
                                .toUpperCase(),
                            style: TextStyle(
                              color: ThemeColors.brand700,
                              fontSize: 10,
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
                          occupant?['name'] ?? 'Roommate',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        Text(
                          'Occupied',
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

    // Vacant Bed
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.02)
            : Colors.black.withValues(alpha: 0.015),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.08),
          width: 1,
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
              Text(
                'Bed $bedNumber',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: ThemeColors.ink500,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: ThemeColors.ink500.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'VACANT',
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    color: ThemeColors.ink500,
                  ),
                ),
              ),
            ],
          ),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add_circle_outline_rounded,
                  size: 14,
                  color: ThemeColors.ink500.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 4),
                Text(
                  'Available',
                  style: TextStyle(
                    fontSize: 11,
                    color: ThemeColors.ink500.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showRoommateModal(Map<String, dynamic> r) {
    final phone = r['phone']?.toString();
    final name = r['name']?.toString() ?? 'Roommate';
    final bed = _formatBedNo(r['bed_no']);
    final institution = r['institution']?.toString();
    final isDark = ThemeColors.isDark;

    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        decoration: BoxDecoration(
          color: ThemeColors.surface0,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: ThemeColors.ink500.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),

            CircleAvatar(
              radius: 30,
              backgroundColor: ThemeColors.mint100,
              backgroundImage: r['avatar_url'] != null
                  ? ResizeImage(NetworkImage(r['avatar_url']), width: 256)
                  : null,
              onBackgroundImageError: r['avatar_url'] == null
                  ? null
                  : (_, _) {},
              child: r['avatar_url'] == null
                  ? Text(
                      name.substring(0, 1).toUpperCase(),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.brand700,
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              name,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: ThemeColors.ink900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Room $_roomNo • Bed #$bed',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ThemeColors.brand700,
              ),
            ),
            if (institution != null && institution.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.school_rounded,
                    size: 14,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    institution,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: ThemeColors.ink700,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),

            if (phone != null && phone.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF19221E)
                      : ThemeColors.surface100,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.phone_rounded,
                          size: 18,
                          color: ThemeColors.brand700,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          phone,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: ThemeColors.ink900,
                          ),
                        ),
                      ],
                    ),
                    BouncingButton(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: phone));
                        HapticFeedback.selectionClick();
                        Navigator.pop(ctx);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Copy',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF19221E)
                      : ThemeColors.surface100,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'No direct phone number shared by this resident.',
                  style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showMyBedModal(Map<String, dynamic>? occupant) {
    final name = occupant?['name']?.toString() ?? 'You';
    final bed = _formatBedNo(_myBedNo ?? occupant?['bed_no'] ?? '1');
    final institution = occupant?['institution']?.toString();
    final isDark = ThemeColors.isDark;

    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        decoration: BoxDecoration(
          color: ThemeColors.surface0,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: ThemeColors.ink500.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            CircleAvatar(
              radius: 32,
              backgroundColor: isDark
                  ? const Color(0xFF1B2A22)
                  : ThemeColors.mint100,
              backgroundImage: occupant?['avatar_url'] != null
                  ? ResizeImage(
                      NetworkImage(occupant!['avatar_url']),
                      width: 256,
                    )
                  : null,
              onBackgroundImageError: occupant?['avatar_url'] == null
                  ? null
                  : (_, _) {},
              child: occupant?['avatar_url'] == null
                  ? Text(
                      name.substring(0, 1).toUpperCase(),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: isDark
                            ? const Color(0xFF81C784)
                            : ThemeColors.brand700,
                      ),
                    )
                  : null,
            ),
            const SizedBox(height: 12),
            Text(
              name,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: ThemeColors.ink900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Your Allocation: Room $_roomNo • Bed #$bed',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
              ),
            ),
            if (institution != null && institution.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.school_rounded,
                    size: 14,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    institution,
                    style: TextStyle(fontSize: 12, color: ThemeColors.ink700),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF19221E)
                    : ThemeColors.surface100,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF81C784).withValues(alpha: 0.3)
                      : ThemeColors.brand700.withValues(alpha: 0.2),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.vpn_key_rounded,
                    size: 20,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Wardrobe Locker Key #$bed',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        Text(
                          'Floor: $_floorName • Room $_roomNo',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'ACTIVE',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // UNASSIGNED STATE
  // ==========================================

  Widget _buildNotAssigned() {
    final isDark = ThemeColors.isDark;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                color: (isDark ? const Color(0xFF81C784) : ThemeColors.brand700)
                    .withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.hotel_outlined,
                size: 44,
                color: isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Room Allocation in Progress',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: ThemeColors.ink900,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Your room and bed assignment has not been finalized yet. The warden office is currently processing new admissions.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: ThemeColors.ink500,
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 24),
            BouncingButton(
              onTap: () {
                _fetchRoomData();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: ThemeColors.brand700,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Check Status',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // SHARED HEADER HELPER
  // ==========================================

  Widget _buildSectionHeader({
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: ThemeColors.brand700),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                  color: ThemeColors.brand700,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: ThemeColors.ink500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
