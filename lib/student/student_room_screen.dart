import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/network/external_uri.dart';
import '../core/services/student_read_cache.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/utils/bed_number.dart';
import '../shared/utils/postgres_ilike.dart';
import '../shared/widgets/app_avatar.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/bouncing_button.dart';
import 'payments/widgets/payments_theme.dart';

typedef _BedSlot = ({String bedIdentifier, Map<String, dynamic>? occupant});

class _ChannelResyncState {
  bool hasSubscribedOnce = false;
  bool resyncOnSubscribe = false;

  void reset() {
    hasSubscribedOnce = false;
    resyncOnSubscribe = false;
  }
}

class StudentRoomScreen extends StatefulWidget {
  const StudentRoomScreen({
    super.key,
    @visibleForTesting this.client,
    @visibleForTesting this.requestTimeout = StudentReadCache.requestTimeout,
  });

  final SupabaseClient? client;
  final Duration requestTimeout;

  @override
  State<StudentRoomScreen> createState() => _StudentRoomScreenState();
}

class _StudentRoomScreenState extends State<StudentRoomScreen> {
  static const _cacheKey = 'room';

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;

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

  List<_BedSlot>? _cachedBedSlots;
  bool? _cachedSlotsAssignmentOnly;
  String? _cachedSlotsRoomNo;
  String? _cachedSlotsMyBedNo;
  List<Map<String, dynamic>>? _cachedSlotsOccupants;
  List<Map<String, dynamic>>? _cachedSlotsDbBeds;

  RealtimeChannel? _profileChannel;
  RealtimeChannel? _roomOccupantsChannel;
  Future<void>? _leavingProfileChannel;
  Future<void>? _leavingRoomChannel;
  String? _subscribedProfileUserId;
  String? _subscribedRoomNo;
  final _profileResync = _ChannelResyncState();
  final _roomResync = _ChannelResyncState();
  int _profileRealtimeToken = 0;
  int _roomRealtimeToken = 0;
  bool _disposed = false;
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
    unawaited(_fetchRoomData());
    unawaited(_restoreRoomAssignment());
    unawaited(_setupProfileRealtime());
    _adminSub = AdminActionsBus.instance.stream
        .where(
          (action) =>
              action.event == 'room_updated' ||
              action.event == AdminActionsBus.reconnectEvent,
        )
        .listen((_) => _refresh.schedule());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void didUpdateWidget(StudentRoomScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      final previousClient = oldWidget.client ?? Supabase.instance.client;
      _cleanupProfileChannel(previousClient);
      _cleanupRoomChannels(previousClient);
      _roomNo = null;
      _myBedNo = null;
      _dbFloorNumber = null;
      _assignmentOnly = false;
      _allOccupants = [];
      _dbBeds = [];
      _load.reset();
      unawaited(_setupProfileRealtime());
      unawaited(_fetchRoomData());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _refresh.dispose();
    _load.dispose();
    unawaited(
      (_adminSub?.cancel() ?? Future<void>.value()).catchError((Object error) {
        reportAppError(error, source: 'student.room.admin_bus_cancel');
      }),
    );
    _adminSub = null;
    _cleanupProfileChannel();
    _cleanupRoomChannels();
    super.dispose();
  }

  void _cleanupProfileChannel([SupabaseClient? client]) {
    _profileRealtimeToken++;
    final channel = _profileChannel;
    _profileChannel = null;
    _subscribedProfileUserId = null;
    _profileResync.reset();
    if (channel == null) return;
    try {
      late final Future<void> leaving;
      leaving = (client ?? _supabase)
          .removeChannel(channel)
          .then<void>((_) {})
          .catchError((Object error) {
            reportAppError(
              error,
              source: 'student.room.profile_channel_cleanup',
            );
          })
          .whenComplete(() {
            if (identical(_leavingProfileChannel, leaving)) {
              _leavingProfileChannel = null;
            }
          });
      _leavingProfileChannel = leaving;
      unawaited(leaving);
    } catch (error) {
      reportAppError(error, source: 'student.room.profile_channel_cleanup');
    }
  }

  void _cleanupRoomChannels([SupabaseClient? client]) {
    _roomRealtimeToken++;
    final channel = _roomOccupantsChannel;
    _roomOccupantsChannel = null;
    _subscribedRoomNo = null;
    _roomResync.reset();
    if (channel == null) return;
    try {
      late final Future<void> leaving;
      leaving = (client ?? _supabase)
          .removeChannel(channel)
          .then<void>((_) {})
          .catchError((Object error) {
            reportAppError(error, source: 'student.room.room_channel_cleanup');
          })
          .whenComplete(() {
            if (identical(_leavingRoomChannel, leaving)) {
              _leavingRoomChannel = null;
            }
          });
      _leavingRoomChannel = leaving;
      unawaited(leaving);
    } catch (error) {
      reportAppError(error, source: 'student.room.room_channel_cleanup');
    }
  }

  Future<void> _setupProfileRealtime() async {
    final user = _supabase.auth.currentUser;
    if (!mounted || _disposed || user == null) return;
    if (_profileChannel != null && _subscribedProfileUserId == user.id) return;
    if (_profileChannel != null) {
      _cleanupProfileChannel();
    }
    final token = ++_profileRealtimeToken;
    while (_leavingProfileChannel != null) {
      await _leavingProfileChannel;
      if (!mounted || _disposed || token != _profileRealtimeToken) return;
    }
    if (_profileChannel != null || _supabase.auth.currentUser?.id != user.id) {
      return;
    }
    _subscribedProfileUserId = user.id;
    _profileResync.reset();
    try {
      late final RealtimeChannel channel;
      channel = _supabase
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
            callback: (_) {
              if (mounted) _refresh.schedule();
            },
          );
      _profileChannel = channel;
      channel.subscribe((status, error) {
        if (!identical(_profileChannel, channel)) return;
        _handleSubscribeEvent(
          status: status,
          error: error,
          state: _profileResync,
          source: 'student.room.profile_realtime',
        );
      });
    } catch (error) {
      if (_subscribedProfileUserId == user.id) {
        _subscribedProfileUserId = null;
      }
      reportAppError(error, source: 'student.room.profile_realtime_setup');
    }
  }

  Future<void> _setupRoomSpecificRealtime(String roomNo) async {
    final user = _supabase.auth.currentUser;
    if (!mounted || _disposed || user == null) return;
    if (_roomOccupantsChannel != null &&
        _subscribedRoomNo?.toLowerCase() == roomNo.toLowerCase()) {
      return;
    }
    if (_roomOccupantsChannel != null) {
      _cleanupRoomChannels();
    }
    final token = ++_roomRealtimeToken;
    while (_leavingRoomChannel != null) {
      await _leavingRoomChannel;
      if (!mounted || _disposed || token != _roomRealtimeToken) return;
    }
    if (_roomOccupantsChannel != null ||
        _roomNo == null ||
        _roomNo!.toLowerCase() != roomNo.toLowerCase()) {
      return;
    }
    _subscribedRoomNo = roomNo;
    _roomResync.reset();
    try {
      late final RealtimeChannel channel;
      channel = _supabase
          .channel('student_room_occupants_${roomNo.toLowerCase()}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'profiles',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'room_no',
              value: roomNo,
            ),
            callback: (_) {
              if (mounted) _refresh.schedule();
            },
          );
      _roomOccupantsChannel = channel;
      channel.subscribe((status, error) {
        if (!identical(_roomOccupantsChannel, channel)) return;
        _handleSubscribeEvent(
          status: status,
          error: error,
          state: _roomResync,
          source: 'student.room.occupants_realtime',
        );
      });
    } catch (error) {
      if (_subscribedRoomNo == roomNo) {
        _subscribedRoomNo = null;
      }
      reportAppError(error, source: 'student.room.occupants_realtime_setup');
    }
  }

  void _handleSubscribeEvent({
    required RealtimeSubscribeStatus status,
    required Object? error,
    required _ChannelResyncState state,
    required String source,
  }) {
    if (error != null) {
      reportAppError(error, source: source);
    }
    if (!mounted || _disposed) return;
    switch (status) {
      case RealtimeSubscribeStatus.subscribed:
        if (state.hasSubscribedOnce ||
            state.resyncOnSubscribe ||
            _load.phase == LoadPhase.failed) {
          _refresh.schedule();
        }
        state.hasSubscribedOnce = true;
        state.resyncOnSubscribe = false;
      case RealtimeSubscribeStatus.channelError:
      case RealtimeSubscribeStatus.timedOut:
      case RealtimeSubscribeStatus.closed:
        state.resyncOnSubscribe = true;
    }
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
    final cachedRoom = _nonEmptyText(saved.room);
    _load.seedCached(empty: cachedRoom == null);
    if (!_load.hasCachedSnapshot) return;
    setState(() {
      _roomNo = cachedRoom;
      _myBedNo = _nonEmptyText(saved.bed);
      _dbFloorNumber = saved.floor;
      _assignmentOnly = true;
    });
  }

  static String? _nonEmptyText(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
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
      final timeout = widget.requestTimeout;
      final elapsed = Stopwatch()..start();
      final myProfileRes = await _supabase
          .from('profiles')
          .select('room_no, bed_no')
          .eq('id', user.id)
          .maybeSingle()
          .retry(enabled: false)
          .timeout(timeout);

      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != user.id || _cacheScope != scope) {
        throw const AppSessionExpiredException();
      }
      if (myProfileRes == null) {
        throw const AppPermissionDeniedException();
      }

      final newRoomNo = _nonEmptyText(myProfileRes['room_no']);
      final newBedNo = _nonEmptyText(myProfileRes['bed_no']);

      if (newRoomNo == null) {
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

      final bool roomChanged =
          _roomNo == null || _roomNo!.toLowerCase() != newRoomNo.toLowerCase();
      if (roomChanged) {
        // Drop the previous room's data as soon as a new room assignment is verified.
        _cleanupRoomChannels();
        setState(() {
          _roomNo = newRoomNo;
          _myBedNo = newBedNo;
          _allOccupants = [];
          _dbBeds = [];
          _dbFloorNumber = null;
          _assignmentOnly = true;
        });
        if (!_load.hasLoaded) {
          _load.seed();
          _load.begin();
        }
        if (scope != null) {
          unawaited(
            StudentReadCache.instance.write(scope, _cacheKey, {
              'room_no': newRoomNo,
              'bed_no': newBedNo,
              'floor_number': _dbFloorNumber,
            }),
          );
        }
      } else if (_roomNo != newRoomNo || _myBedNo != newBedNo) {
        // Preserve already-loaded occupants and beds on same-room bed changes
        // until the follow-up fetch completes.
        setState(() {
          _roomNo = newRoomNo;
          _myBedNo = newBedNo;
        });
      }

      final remaining = timeout - elapsed.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException('Room details deadline exceeded', timeout);
      }

      // Fetch occupants and room/beds definitions within the remaining budget.
      final occupantsFuture = _fetchRoommates(newRoomNo);
      final roomAndBedsFuture = _fetchRoomAndBedsSafe(newRoomNo);

      final results = await Future.wait<dynamic>([
        occupantsFuture,
        roomAndBedsFuture,
      ], eagerError: true).timeout(remaining);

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
              final name = _nonEmptyText(row['name']) ?? 'Roommate';
              return {
                ...row,
                'name': name,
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

      unawaited(_setupRoomSpecificRealtime(newRoomNo));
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
      final rows = await _supabase
          .rpc('get_my_roommates')
          .retry(enabled: false);
      return List<Map<String, dynamic>>.from(rows as List);
    } on PostgrestException catch (error) {
      // Compatibility while the accompanying migration awaits deployment.
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
      return await _supabase
          .from('profiles')
          .select('id, name, phone, institution, room_no, bed_no, avatar_url')
          .ilike('room_no', escapePostgresIlike(roomNo))
          .order('bed_no')
          .limit(50)
          .retry(enabled: false);
    }
  }

  Future<Map<String, dynamic>> _fetchRoomAndBedsSafe(String roomNo) async {
    try {
      final roomRow = await _supabase
          .from('rooms')
          .select('id, floor_number, room_number')
          .ilike('room_number', escapePostgresIlike(roomNo))
          .maybeSingle()
          .retry(enabled: false);

      int? floorNumber;
      List<Map<String, dynamic>> beds = [];

      if (roomRow != null) {
        final rawFloor = roomRow['floor_number'];
        if (rawFloor is int) {
          floorNumber = rawFloor;
        } else if (rawFloor is num) {
          floorNumber = rawFloor.toInt();
        }
        final roomId = roomRow['id'];
        if (roomId != null) {
          final bedsRes = await _supabase
              .from('beds')
              .select('id, bed_identifier, is_occupied, resident_id')
              .eq('room_id', roomId)
              .order('bed_identifier')
              .limit(50)
              .retry(enabled: false);
          beds = List<Map<String, dynamic>>.from(bedsRes);
          // Sort beds in ascending numerical order (Bed 1, Bed 2, Bed 3, Bed 4...)
          beds.sort((a, b) {
            final aStr = _formatBedNo(a['bed_identifier']);
            final bStr = _formatBedNo(b['bed_identifier']);
            final aNum = int.tryParse(aStr) ?? 999999;
            final bNum = int.tryParse(bStr) ?? 999999;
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

  int get _baseCapacity {
    if (_dbBeds.isNotEmpty) {
      return math.max(_dbBeds.length, _allOccupants.length);
    }
    if (_roomNo == null) return 4;
    final upper = _roomNo!.toUpperCase().trim();
    if (_knownCapacities.containsKey(upper)) {
      return math.max(_knownCapacities[upper]!, _allOccupants.length);
    }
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

  List<_BedSlot> _resolveBedSlots() {
    final allocatedIds = <String>{};
    final allocatedRefs = Set<Map<String, dynamic>>.identity();

    bool isAllocated(Map<String, dynamic> occupant) {
      if (allocatedRefs.contains(occupant)) return true;
      final id = _nonEmptyText(occupant['id']);
      return id != null && allocatedIds.contains(id);
    }

    void markAllocated(Map<String, dynamic> occupant) {
      allocatedRefs.add(occupant);
      final id = _nonEmptyText(occupant['id']);
      if (id != null) allocatedIds.add(id);
    }

    final occupantById = <String, Map<String, dynamic>>{};
    for (final occupant in _allOccupants) {
      final id = _nonEmptyText(occupant['id']);
      if (id != null) {
        occupantById.putIfAbsent(id, () => occupant);
      }
    }

    // Pass 1: Authoritative DB beds matched by resident_id.
    final slots = <_BedSlot>[];
    if (_dbBeds.isNotEmpty) {
      for (var i = 0; i < _dbBeds.length; i++) {
        final dbBed = _dbBeds[i];
        final bedIdentifier = _formatBedNo(
          dbBed['bed_identifier'] ?? (i + 1).toString(),
        );
        final residentId = _nonEmptyText(dbBed['resident_id']);
        Map<String, dynamic>? occupant;
        if (residentId != null) {
          final candidate = occupantById[residentId];
          if (candidate != null && !isAllocated(candidate)) {
            occupant = candidate;
            markAllocated(candidate);
          }
        }
        slots.add((bedIdentifier: bedIdentifier, occupant: occupant));
      }
    } else {
      final cap = _baseCapacity;
      for (var i = 0; i < cap; i++) {
        slots.add((bedIdentifier: '${i + 1}', occupant: null));
      }
    }

    // Pass 2: Build occupantByBed strictly from occupants NOT yet allocated in
    // Pass 1 so one resident can never render on two beds.
    final occupantByBed = <String, Map<String, dynamic>>{};
    for (final occupant in _allOccupants) {
      if (isAllocated(occupant)) continue;
      final rawBed = _nonEmptyText(occupant['bed_no']);
      if (rawBed == null) continue;
      final normalized = _formatBedNo(rawBed);
      occupantByBed.putIfAbsent(normalized, () => occupant);
      occupantByBed.putIfAbsent(rawBed, () => occupant);
    }

    for (var i = 0; i < slots.length; i++) {
      if (slots[i].occupant != null) continue;
      final candidate = occupantByBed[slots[i].bedIdentifier];
      if (candidate != null && !isAllocated(candidate)) {
        slots[i] = (bedIdentifier: slots[i].bedIdentifier, occupant: candidate);
        markAllocated(candidate);
      }
    }

    // Pass 3: Include out-of-range occupied beds (e.g., occupant assigned to
    // Bed 5 when DB beds only define 1..4).
    final existingBeds = {for (final slot in slots) slot.bedIdentifier};
    var addedOutOfRange = false;
    for (final occupant in _allOccupants) {
      if (isAllocated(occupant)) continue;
      final rawBed = _nonEmptyText(occupant['bed_no']);
      if (rawBed == null) continue;
      final normalized = _formatBedNo(rawBed);
      if (!existingBeds.contains(normalized)) {
        existingBeds.add(normalized);
        slots.add((bedIdentifier: normalized, occupant: occupant));
        markAllocated(occupant);
        addedOutOfRange = true;
      }
    }

    // Pass 4: Place any remaining unallocated occupants into vacant slots or
    // append extra slots if all existing slots are full.
    for (final occupant in _allOccupants) {
      if (isAllocated(occupant)) continue;
      final vacantIndex = slots.indexWhere((slot) => slot.occupant == null);
      if (vacantIndex != -1) {
        slots[vacantIndex] = (
          bedIdentifier: slots[vacantIndex].bedIdentifier,
          occupant: occupant,
        );
      } else {
        slots.add((bedIdentifier: '${slots.length + 1}', occupant: occupant));
        addedOutOfRange = true;
      }
      markAllocated(occupant);
    }

    if (addedOutOfRange) {
      final indexed = slots.asMap().entries.toList(growable: false);
      indexed.sort((a, b) {
        final aNum = int.tryParse(a.value.bedIdentifier) ?? 999999;
        final bNum = int.tryParse(b.value.bedIdentifier) ?? 999999;
        if (aNum != bNum) return aNum.compareTo(bNum);
        return a.key.compareTo(b.key);
      });
      return [for (final entry in indexed) entry.value];
    }

    return slots;
  }

  List<_BedSlot> _getBedSlots() {
    if (_cachedBedSlots != null &&
        _cachedSlotsAssignmentOnly == _assignmentOnly &&
        _cachedSlotsRoomNo == _roomNo &&
        _cachedSlotsMyBedNo == _myBedNo &&
        identical(_cachedSlotsOccupants, _allOccupants) &&
        identical(_cachedSlotsDbBeds, _dbBeds)) {
      return _cachedBedSlots!;
    }
    final slots = _assignmentOnly
        ? const <_BedSlot>[]
        : List<_BedSlot>.unmodifiable(_resolveBedSlots());
    _cachedSlotsAssignmentOnly = _assignmentOnly;
    _cachedSlotsRoomNo = _roomNo;
    _cachedSlotsMyBedNo = _myBedNo;
    _cachedSlotsOccupants = _allOccupants;
    _cachedSlotsDbBeds = _dbBeds;
    _cachedBedSlots = slots;
    return slots;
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
    final palette = AppPalette.of(context);
    final bottomInset = MediaQuery.sizeOf(context).width >= 1000 ? 24.0 : 100.0;
    final slots = _getBedSlots();

    return Scaffold(
      backgroundColor: palette.surface,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: LoadStateView(
            state: _load,
            onRetry: _fetchRoomData,
            loadingLabel: 'Loading your room…',
            empty: _buildNotAssigned(palette, bottomInset),
            child: _roomNo == null
                ? _buildNotAssigned(palette, bottomInset)
                : RefreshIndicator(
                    onRefresh: _fetchRoomData,
                    color: palette.brand700,
                    backgroundColor: palette.surface0,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: EdgeInsetsDirectional.fromSTEB(
                        20,
                        16,
                        20,
                        bottomInset,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MotionEntrance(
                            index: 0,
                            child: _buildHeroRoomCard(palette, slots),
                          ),
                          if (!_assignmentOnly) ...[
                            const SizedBox(height: 20),
                            MotionEntrance(
                              index: 1,
                              child: _buildBedLayoutSection(palette, slots),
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

  Widget _buildHeroRoomCard(AppPalette palette, List<_BedSlot> slots) {
    final isDark = palette.isDark;
    final totalCapacity = slots.isNotEmpty ? slots.length : _baseCapacity;
    final occupiedCount = slots.isNotEmpty
        ? slots.where((slot) => slot.occupant != null).length
        : _allOccupants.length;
    final vacantCount = math.max(0, totalCapacity - occupiedCount);
    final accentColor = isDark ? const Color(0xFF81C784) : Colors.white;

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
          PositionedDirectional(
            end: -25,
            top: -25,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accentColor.withValues(alpha: 0.05),
              ),
            ),
          ),
          PositionedDirectional(
            end: 40,
            bottom: -35,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accentColor.withValues(alpha: 0.04),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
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
                                    color: Colors.white.withValues(alpha: 0.8),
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
                      if (_myBedNo != null && _myBedNo!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: accentColor.withValues(alpha: 0.4),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bed_rounded,
                                size: 13,
                                color: accentColor,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Your Bed: #${_formatBedNo(_myBedNo)}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    color: accentColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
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
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
                if (!_assignmentOnly) const SizedBox(height: 18),
                if (!_assignmentOnly)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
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
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: List.generate(totalCapacity, (index) {
                          final isFilled = index < occupiedCount;
                          final barColor = isDark
                              ? const Color(0xFF81C784)
                              : const Color(0xFF80E27E);
                          return Expanded(
                            child: Container(
                              height: 6,
                              margin: EdgeInsetsDirectional.only(
                                end: index == totalCapacity - 1 ? 0 : 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: isFilled
                                    ? barColor
                                    : Colors.white.withValues(alpha: 0.18),
                                boxShadow: isFilled
                                    ? [
                                        BoxShadow(
                                          color: barColor.withValues(
                                            alpha: 0.4,
                                          ),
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

  Widget _buildBedLayoutSection(AppPalette palette, List<_BedSlot> slots) {
    final currentUserId = _supabase.auth.currentUser?.id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          palette: palette,
          title: 'BED ALLOCATION',
          subtitle: 'Interactive layout & live occupancy',
          icon: Icons.grid_view_rounded,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final slotCount = slots.length;
            if (slotCount == 0) return const SizedBox.shrink();
            final scaler = MediaQuery.textScalerOf(context);
            final minCardWidth = math.max(150.0, scaler.scale(150));
            final compactColumns = constraints.maxWidth < minCardWidth * 2 + 10
                ? 1
                : 2;
            final preferredCardWidth = math.max(240.0, scaler.scale(240));
            final wideColumns =
                ((constraints.maxWidth + 10) / (preferredCardWidth + 10))
                    .floor();
            final columnCount = math.max(
              1,
              math.min(
                slotCount,
                math.max(compactColumns, math.min(4, wideColumns)),
              ),
            );

            final rows = <Widget>[];
            for (var start = 0; start < slotCount; start += columnCount) {
              final end = math.min(start + columnCount, slotCount);
              final rowChildren = <Widget>[];
              for (var col = 0; col < columnCount; col++) {
                if (col > 0) rowChildren.add(const SizedBox(width: 10));
                final slotIndex = start + col;
                if (slotIndex < end) {
                  final slot = slots[slotIndex];
                  final occupant = slot.occupant;
                  final isMe =
                      occupant != null && occupant['id'] == currentUserId;
                  rowChildren.add(
                    Expanded(
                      child: MotionEntrance(
                        key: ValueKey('bed-${slot.bedIdentifier}'),
                        index: slotIndex,
                        child: _buildBedSlotCard(
                          palette: palette,
                          bedNumber: slot.bedIdentifier,
                          isOccupied: occupant != null,
                          isMe: isMe,
                          occupant: occupant,
                        ),
                      ),
                    ),
                  );
                } else {
                  rowChildren.add(const Expanded(child: SizedBox.shrink()));
                }
              }
              rows.add(
                Padding(
                  padding: EdgeInsets.only(bottom: end < slotCount ? 10 : 0),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rowChildren,
                    ),
                  ),
                ),
              );
            }

            return Column(children: rows);
          },
        ),
      ],
    );
  }

  Widget _buildBedSlotCard({
    required AppPalette palette,
    required String bedNumber,
    required bool isOccupied,
    required bool isMe,
    Map<String, dynamic>? occupant,
  }) {
    final isDark = palette.isDark;

    if (isMe) {
      return BouncingButton(
        onTap: () => _showMyBedModal(occupant),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1B2A22) : const Color(0xFFE8F5E9),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.brand700, width: 1.8),
            boxShadow: [
              BoxShadow(
                color: palette.brand700.withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.bed_rounded,
                          size: 16,
                          color: palette.brand700,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Bed $bedNumber',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: palette.brand700,
                            ),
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
                        color: palette.brand700,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'YOU',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                          color: palette.onBrand,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  AppAvatar(
                    imageUrl: occupant?['avatar_url']?.toString(),
                    name: occupant?['name']?.toString() ?? 'You',
                    fallback: 'U',
                    radius: 14,
                    fontSize: 11,
                    backgroundColor: palette.brand700,
                    foregroundColor: palette.onBrand,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _nonEmptyText(occupant?['name']) ?? 'You',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                            color: palette.ink900,
                          ),
                        ),
                        Text(
                          'Your Bed',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: palette.brand700,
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
      final occName = _nonEmptyText(occupant?['name']) ?? 'Roommate';
      return BouncingButton(
        onTap: () {
          if (occupant != null) _showRoommateModal(occupant);
        },
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.borderCard, width: 1),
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
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.bed_outlined,
                          size: 15,
                          color: palette.ink500,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'Bed $bedNumber',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.ink700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: palette.statusInfo,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  AppAvatar(
                    imageUrl: occupant?['avatar_url']?.toString(),
                    name: occName,
                    fallback: 'R',
                    radius: 13,
                    fontSize: 10,
                    backgroundColor: palette.mint100,
                    foregroundColor: palette.brand700,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          occName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.ink900,
                          ),
                        ),
                        Text(
                          'Occupied',
                          style: TextStyle(fontSize: 10, color: palette.ink500),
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
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.10),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Text(
                  'Bed $bedNumber',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: palette.ink700,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: palette.ink500.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'VACANT',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      color: palette.ink700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add_circle_outline_rounded,
                  size: 14,
                  color: palette.ink500,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Available',
                    style: TextStyle(fontSize: 11, color: palette.ink500),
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
    final phone = _nonEmptyText(r['phone']);
    final name = _nonEmptyText(r['name']) ?? 'Roommate';
    final bed = _formatBedNo(r['bed_no']);
    final institution = _nonEmptyText(r['institution']);

    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final palette = AppPalette.of(ctx);
        final isDark = palette.isDark;
        return Container(
          decoration: BoxDecoration(
            color: palette.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: palette.borderCard),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.ink500.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 20),
                  AppAvatar(
                    imageUrl: r['avatar_url']?.toString(),
                    name: name,
                    fallback: 'R',
                    radius: 30,
                    fontSize: 22,
                    backgroundColor: palette.mint100,
                    foregroundColor: palette.brand700,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: palette.ink900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Room $_roomNo • Bed #$bed',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.brand700,
                    ),
                  ),
                  if (institution != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.school_rounded,
                          size: 14,
                          color: palette.brand700,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            institution,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: palette.ink700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (phone != null)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? palette.cardColor : palette.surface100,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.phone_rounded,
                            size: 18,
                            color: palette.brand700,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              phone,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: palette.ink900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          BouncingButton(
                            semanticLabel: 'Copy phone number',
                            excludeChildSemantics: true,
                            minTapTargetSize: const Size(48, 48),
                            onTap: () {
                              Navigator.pop(ctx);
                              unawaited(
                                copyWithFeedback(
                                  context,
                                  phone,
                                  'Phone number',
                                ),
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: palette.brand700,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Copy',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: palette.onBrand,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? palette.cardColor : palette.surface100,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'No direct phone number shared by this resident.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: palette.ink500),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showMyBedModal(Map<String, dynamic>? occupant) {
    final name = _nonEmptyText(occupant?['name']) ?? 'You';
    final bed = _formatBedNo(_myBedNo ?? occupant?['bed_no'] ?? '1');
    final institution = _nonEmptyText(occupant?['institution']);

    showMotionBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final palette = AppPalette.of(ctx);
        final isDark = palette.isDark;
        final activeBadgeColor = isDark
            ? const Color(0xFF81C784)
            : const Color(0xFF047857);
        return Container(
          decoration: BoxDecoration(
            color: palette.surface0,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: palette.borderCard),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.ink500.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 20),
                  AppAvatar(
                    imageUrl: occupant?['avatar_url']?.toString(),
                    name: name,
                    fallback: 'U',
                    radius: 32,
                    fontSize: 22,
                    backgroundColor: isDark
                        ? const Color(0xFF1B2A22)
                        : palette.mint100,
                    foregroundColor: palette.brand700,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    name,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: palette.ink900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Your Allocation: Room $_roomNo • Bed #$bed',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.brand700,
                    ),
                  ),
                  if (institution != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.school_rounded,
                          size: 14,
                          color: palette.brand700,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            institution,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.ink700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? palette.cardColor : palette.surface100,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: palette.brand700.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.vpn_key_rounded,
                          size: 20,
                          color: palette.brand700,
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
                                  color: palette.ink900,
                                ),
                              ),
                              Text(
                                'Floor: $_floorName • Room $_roomNo',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.ink500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: activeBadgeColor.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'ACTIVE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: activeBadgeColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // UNASSIGNED STATE
  // ==========================================

  Widget _buildNotAssigned(AppPalette palette, double bottomInset) {
    return RefreshIndicator(
      onRefresh: _fetchRoomData,
      color: palette.brand700,
      backgroundColor: palette.surface0,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: EdgeInsetsDirectional.fromSTEB(28, 28, 28, bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(
                0.0,
                constraints.maxHeight - bottomInset - 28,
              ),
            ),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      color: palette.brand700.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.hotel_outlined,
                      size: 44,
                      color: palette.brand700,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'Room Allocation in Progress',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.ink900,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Your room and bed assignment has not been finalized yet. The warden office is currently processing new admissions.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.ink500,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 24),
                  BouncingButton(
                    semanticLabel: 'Check Status',
                    excludeChildSemantics: true,
                    minTapTargetSize: const Size(48, 48),
                    onTap: () => unawaited(_fetchRoomData()),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: palette.brand700,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.refresh_rounded,
                            size: 16,
                            color: palette.onBrand,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Check Status',
                              style: TextStyle(
                                color: palette.onBrand,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // SHARED HEADER HELPER
  // ==========================================

  Widget _buildSectionHeader({
    required AppPalette palette,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: palette.brand700),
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
                  color: palette.brand700,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: palette.ink500,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
