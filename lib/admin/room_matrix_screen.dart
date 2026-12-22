import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/student_read_cache.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/utils/bed_number.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/loading_skeletons.dart';
import 'rooms/room_matrix_cards.dart';
import 'rooms/room_matrix_models.dart';
import 'rooms/room_matrix_repository.dart';
import 'rooms/room_matrix_sheets.dart';

sealed class _MatrixListItem {
  const _MatrixListItem();
}

class _FloorHeaderItem extends _MatrixListItem {
  const _FloorHeaderItem(this.floor);
  final FloorDefinition floor;
}

class _RoomCardItem extends _MatrixListItem {
  const _RoomCardItem(this.room, this.indexInFloor);
  final RoomDefinition room;
  final int indexInFloor;
}

class RoomMatrixScreen extends StatefulWidget {
  const RoomMatrixScreen({
    super.key,
    @visibleForTesting this.adminActionsBus,
    @visibleForTesting this.offlineSyncService,
  });

  final AdminActionsBus? adminActionsBus;
  final OfflineSyncService? offlineSyncService;

  @override
  State<RoomMatrixScreen> createState() => _RoomMatrixScreenState();
}

class _RoomMatrixScreenState extends State<RoomMatrixScreen> {
  static const _snapshotCollection = 'room_matrix_snapshot';
  static const _searchCollection = 'room_matrix_residents';

  final _roomScrollController = ScrollController();
  final _supabase = Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  late final _repository = RoomMatrixRepository(
    _supabase,
    adminActionsBus: widget.adminActionsBus,
  );
  final _loadState = LoadStateController();
  final _roomActionState = LoadStateController();

  bool _isUpdatingRoom = false;
  bool _isChoosingRoom = false;
  bool _requiresRoomRefresh = false;
  bool _isShowingOfflineSnapshot = false;
  int _loadRevision = 0;
  int _roomAmbiguityRevision = 0;
  bool get _mutationsDisabled =>
      _isUpdatingRoom ||
      _requiresRoomRefresh ||
      _isShowingOfflineSnapshot ||
      !_loadState.hasLoaded;
  bool get _roomActionsDisabled => _isChoosingRoom || _mutationsDisabled;

  late final _refresh = RefreshCoordinator(_loadData);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;

  RoomMatrixSnapshot _snapshot = RoomMatrixSnapshot.empty();
  late final ValueNotifier<RoomMatrixSnapshot> _snapshotNotifier =
      ValueNotifier<RoomMatrixSnapshot>(_snapshot);
  late final ValueNotifier<bool> _actionsDisabledNotifier = ValueNotifier<bool>(
    true,
  );

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _ftsSearchKey;
  Set<String>? _ftsMatchedIds;
  int _ftsRevision = 0;
  int? _selectedFloorFilter;
  String _occupancyFilter = 'all';

  List<_MatrixListItem>? _cachedVisibleItems;
  Map<Key, int> _cachedItemIndexByKey = const {};
  RoomMatrixSnapshot? _cachedItemsSnapshot;
  String? _cachedItemsSearchQuery;
  String? _cachedItemsFtsKey;
  Set<String>? _cachedItemsFtsIds;
  int? _cachedItemsFloorFilter;
  String? _cachedItemsOccupancyFilter;

  @override
  void initState() {
    super.initState();
    _loadState.addListener(_syncActionState);
    _searchController.addListener(_onSearchChanged);
    unawaited(_fetchData());
    _setupRealtime();
  }

  void _syncActionState() {
    _actionsDisabledNotifier.value = _mutationsDisabled;
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final next = _searchController.text.trim();
    if (next == _searchQuery) return;
    final rev = ++_ftsRevision;
    setState(() {
      _searchQuery = next;
      _ftsSearchKey = null;
      _ftsMatchedIds = null;
    });
    final nextLower = next.toLowerCase();
    if (nextLower.isEmpty || !_offlineSync.isInitialized) return;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    if (scope == null) return;
    unawaited(_runFtsResidentSearch(scope, nextLower, rev));
  }

  Future<void> _runFtsResidentSearch(
    String scope,
    String queryLower,
    int revision,
  ) async {
    final hits = await _offlineSync.searchSnapshot(
      scope: scope,
      collection: _searchCollection,
      query: queryLower,
      limit: 200,
    );
    if (!mounted ||
        revision != _ftsRevision ||
        _searchQuery.toLowerCase() != queryLower ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return;
    }
    setState(() {
      _ftsSearchKey = queryLower;
      _ftsMatchedIds = {for (final hit in hits) hit.id};
    });
  }

  void _setupRealtime() {
    final bus = widget.adminActionsBus ?? AdminActionsBus.instance;
    _adminSub = bus.stream
        .where(
          (action) =>
              action.event == 'room_updated' ||
              action.event == AdminActionsBus.reconnectEvent,
        )
        .listen((_) {
          if (mounted) _refresh.schedule();
        });

    var needsResync = false;
    _realtimeChannel = _supabase
        .channel('admin_room_matrix_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'beds',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rooms',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (!mounted) return;
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              if (needsResync) {
                needsResync = false;
                _refresh.schedule();
              }
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              needsResync = true;
          }
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void dispose() {
    _loadState.removeListener(_syncActionState);
    _searchController.removeListener(_onSearchChanged);
    _roomScrollController.dispose();
    _loadState.dispose();
    _roomActionState.dispose();
    _searchController.dispose();
    _snapshotNotifier.dispose();
    _actionsDisabledNotifier.dispose();
    _refresh.dispose();
    _adminSub?.cancel();
    final channel = _realtimeChannel;
    if (channel != null) {
      unawaited(
        _supabase.removeChannel(channel).then<void>((_) {}).catchError((
          Object error,
          StackTrace stack,
        ) {
          reportAppError(
            error,
            source: 'Admin room matrix realtime cleanup',
            stackTrace: stack,
          );
        }),
      );
    }
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  Future<void> _loadData() async {
    if (!mounted) return;
    final revision = ++_loadRevision;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    _loadState.begin();
    final ambiguityAtStart = _roomAmbiguityRevision;
    try {
      final snapshot = await _repository.fetchMatrix();
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        if (ambiguityAtStart == _roomAmbiguityRevision) {
          _requiresRoomRefresh = false;
        }
        _isShowingOfflineSnapshot = false;
        _snapshot = snapshot;
      });
      _snapshotNotifier.value = snapshot;
      // Vacant beds remain useful even when there are no registered residents.
      _loadState.succeed();
      _syncActionState();
      if (scope != null) {
        unawaited(_persistOfflineSnapshot(scope: scope, snapshot: snapshot));
      }
    } catch (e) {
      if (scope != null &&
          AppFailure.from(e).isConnectionFailure &&
          await _restoreOfflineSnapshot(scope: scope, revision: revision)) {
        return;
      }
      reportAppError(e, source: 'Room residents');
      if (mounted && revision == _loadRevision) {
        if (_isShowingOfflineSnapshot) {
          setState(() => _isShowingOfflineSnapshot = false);
        }
        _loadState.fail(e);
        _syncActionState();
      }
    }
  }

  Future<void> _persistOfflineSnapshot({
    required String scope,
    required RoomMatrixSnapshot snapshot,
  }) async {
    await _offlineSync.upsertSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      rows: [
        (id: 'matrix', searchText: 'room_matrix', payload: snapshot.toJson()),
      ],
    );
    final indexedResidents = [
      for (final resident in snapshot.residents)
        if ((resident['id'] ?? '').toString().trim().isNotEmpty)
          (
            id: (resident['id'] ?? '').toString().trim(),
            searchText:
                '${resident['name'] ?? ''} ${resident['phone'] ?? ''} ${resident['guardian_name'] ?? ''} ${resident['guardian_phone'] ?? ''} ${resident['institution'] ?? ''} ${resident['room_no'] ?? ''} ${resident['bed_no'] ?? ''} ${resident['role'] ?? ''} ${resident['deposit_paid'] == true ? 'deposit paid' : 'deposit pending'}',
            payload: resident,
          ),
    ];
    if (indexedResidents.isNotEmpty) {
      await _offlineSync.upsertSnapshot(
        scope: scope,
        collection: _searchCollection,
        rows: indexedResidents,
      );
    }
  }

  Future<bool> _restoreOfflineSnapshot({
    required String scope,
    required int revision,
  }) async {
    final hit = await _offlineSync.readExactSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      id: 'matrix',
    );
    if (!mounted ||
        revision != _loadRevision ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return false;
    }
    final data = hit?.tryDecodePayload();
    final restored = data == null ? null : RoomMatrixSnapshot.tryFromJson(data);
    if (restored == null) return false;
    setState(() {
      _isShowingOfflineSnapshot = true;
      _requiresRoomRefresh = true;
      _snapshot = restored;
    });
    _snapshotNotifier.value = restored;
    _loadState.succeed();
    _syncActionState();
    return true;
  }

  void _handleRoomFailure(Object error, String fallback) {
    if (!mounted) return;
    _roomActionState.fail(error);
    if (AppFailure.from(error).isConnectionFailure) {
      setState(() {
        _requiresRoomRefresh = true;
        _roomAmbiguityRevision++;
      });
      _syncActionState();
    }
    showActionFailure(context, error, fallback: fallback);
  }

  Future<void> _runRoomAction(Future<void> Function() action) async {
    if (!mounted || _roomActionsDisabled) return;
    setState(() => _isChoosingRoom = true);
    _syncActionState();
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _isChoosingRoom = false);
        _syncActionState();
      }
    }
  }

  Future<void> _assignResident(
    String roomNo,
    String bedIdentifier,
    String bedNumber,
  ) => _runRoomAction(
    () => _assignResidentImpl(roomNo, bedIdentifier, bedNumber),
  );

  Future<void> _assignSpecificResidentToBed(Map<String, dynamic> resident) =>
      _runRoomAction(() => _assignSpecificResidentToBedImpl(resident));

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

  Future<void> _assignResidentImpl(
    String roomNo,
    String bedIdentifier,
    String bedNumber,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    if (_snapshot.unassignedResidents.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'No unassigned residents available. All registered residents have rooms.',
            ),
          ),
        );
      return;
    }

    final selectedResident = await showAssignResidentForBedSheet(
      context,
      roomNumber: roomNo,
      bedNumber: bedNumber,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
    );
    if (selectedResident == null || !mounted || _isUpdatingRoom) return;

    final resId = (selectedResident['id'] ?? '').toString().trim();
    final resName = nonEmptyTrimmed(selectedResident['name']) ?? 'Resident';
    if (resId.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Invalid resident record selected.')),
        );
      return;
    }

    final existing = _snapshot.occupantFor(roomNo, bedNumber);
    if (existing != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Error: Bed already occupied by ${existing['name'] ?? 'another resident'}',
            ),
          ),
        );
      return;
    }

    await _executeAssignBed(
      residentId: resId,
      residentName: resName,
      roomNumber: roomNo,
      bedIdentifier: bedIdentifier,
      bedDisplayNumber: bedNumber,
    );
  }

  Future<void> _assignSpecificResidentToBedImpl(
    Map<String, dynamic> resident,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    final resId = (resident['id'] ?? '').toString().trim();
    final resName = nonEmptyTrimmed(resident['name']) ?? 'Resident';
    if (resId.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Invalid resident record selected.')),
        );
      return;
    }

    if (_snapshot.allVacantBeds().isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('No vacant beds available in the hostel.'),
          ),
        );
      return;
    }

    final selectedSlot = await showAssignBedForResidentSheet(
      context,
      resident: resident,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
    );
    if (selectedSlot == null || !mounted || _isUpdatingRoom) return;

    await _executeAssignBed(
      residentId: resId,
      residentName: resName,
      roomNumber: selectedSlot.roomNumber,
      bedIdentifier: selectedSlot.bedIdentifier,
      bedDisplayNumber: selectedSlot.bedNumber,
    );
  }

  Future<void> _executeAssignBed({
    required String residentId,
    required String residentName,
    required String roomNumber,
    required String bedIdentifier,
    required String bedDisplayNumber,
  }) async {
    setState(() => _isUpdatingRoom = true);
    _syncActionState();
    _roomActionState.begin();
    final palette = AppPalette.of(context);
    try {
      await _repository.assignBed(
        residentId: residentId,
        roomNumber: roomNumber,
        bedIdentifier: bedIdentifier,
      );
      _roomActionState.succeed();
      await _fetchData();
      if (!mounted) return;
      setState(() {
        _isUpdatingRoom = false;
        _isChoosingRoom = false;
      });
      _syncActionState();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: palette.brand700,
            content: Text(
              '$residentName successfully assigned to Room $roomNumber \u2022 Bed $bedDisplayNumber',
            ),
          ),
        );
      unawaited(
        _repository.broadcastRoomUpdated().catchError((Object e, StackTrace s) {
          reportAppError(e, source: 'Room update notification', stackTrace: s);
        }),
      );
    } catch (e) {
      if (mounted) {
        _handleRoomFailure(e, 'Could not assign this bed.');
      }
    } finally {
      if (mounted && _isUpdatingRoom) {
        setState(() => _isUpdatingRoom = false);
        _syncActionState();
      }
    }
  }

  Future<void> _unassignResidentImpl(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    final residentName = nonEmptyTrimmed(occupant['name']) ?? 'resident';
    final occupantId = (occupant['id'] ?? '').toString().trim();
    if (occupantId.isEmpty) return;

    final confirm = await showConfirmVacateDialog(
      context,
      residentName: residentName,
      roomNumber: roomNo,
      bedNumber: bedNo,
    );
    if (confirm != true || !mounted || _isUpdatingRoom) return;

    final expectedRoom = nonEmptyTrimmed(occupant['room_no']) ?? roomNo;
    final expectedBed = nonEmptyTrimmed(occupant['bed_no']) ?? bedNo;

    setState(() => _isUpdatingRoom = true);
    _syncActionState();
    _roomActionState.begin();
    try {
      await _repository.vacateBed(
        residentId: occupantId,
        expectedRoom: expectedRoom,
        expectedBed: expectedBed,
      );
      _roomActionState.succeed();
      await _fetchData();
      if (!mounted) return;
      setState(() {
        _isUpdatingRoom = false;
        _isChoosingRoom = false;
      });
      _syncActionState();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '$residentName removed from Room $roomNo \u2022 Bed $bedNo',
            ),
          ),
        );
      unawaited(
        _repository.broadcastRoomUpdated().catchError((Object e, StackTrace s) {
          reportAppError(e, source: 'Room update notification', stackTrace: s);
        }),
      );
    } catch (e) {
      if (mounted) {
        _handleRoomFailure(e, 'Could not vacate this bed.');
      }
    } finally {
      if (mounted && _isUpdatingRoom) {
        setState(() => _isUpdatingRoom = false);
        _syncActionState();
      }
    }
  }

  Future<void> _transferResidentImpl(
    Map<String, dynamic> occupant,
    String currentRoom,
    String currentBed,
  ) async {
    if (!mounted || _isUpdatingRoom) return;
    final occupantId = (occupant['id'] ?? '').toString().trim();
    final residentName = nonEmptyTrimmed(occupant['name']) ?? 'Resident';
    if (occupantId.isEmpty) return;

    if (_snapshot.allVacantBeds().isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Hostel is at 100% capacity! No vacant beds available to transfer.',
            ),
          ),
        );
      return;
    }

    final targetBed = await showTransferBedSheet(
      context,
      occupant: occupant,
      currentRoom: currentRoom,
      currentBed: currentBed,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
    );
    if (targetBed == null || !mounted) return;

    final confirm = await showConfirmTransferDialog(
      context,
      residentName: residentName,
      fromRoom: currentRoom,
      fromBed: currentBed,
      toRoom: targetBed.roomNumber,
      toBed: targetBed.bedNumber,
    );
    if (confirm != true || !mounted || _isUpdatingRoom) return;

    final fromRoom = nonEmptyTrimmed(occupant['room_no']) ?? currentRoom;
    final fromBed = nonEmptyTrimmed(occupant['bed_no']) ?? currentBed;

    setState(() => _isUpdatingRoom = true);
    _syncActionState();
    _roomActionState.begin();
    final palette = AppPalette.of(context);
    try {
      await _repository.transferBed(
        residentId: occupantId,
        fromRoom: fromRoom,
        fromBed: fromBed,
        toRoom: targetBed.roomNumber,
        toBed: targetBed.bedIdentifier,
      );
      _roomActionState.succeed();
      await _fetchData();
      if (!mounted) return;
      setState(() {
        _isUpdatingRoom = false;
        _isChoosingRoom = false;
      });
      _syncActionState();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: palette.brand700,
            content: Text(
              '$residentName transferred to Room ${targetBed.roomNumber} \u2022 Bed ${targetBed.bedNumber}',
            ),
          ),
        );
      unawaited(
        _repository.broadcastRoomUpdated().catchError((Object e, StackTrace s) {
          reportAppError(e, source: 'Room update notification', stackTrace: s);
        }),
      );
    } catch (e) {
      if (mounted) {
        _handleRoomFailure(e, 'Could not transfer this resident.');
      }
    } finally {
      if (mounted && _isUpdatingRoom) {
        setState(() => _isUpdatingRoom = false);
        _syncActionState();
      }
    }
  }

  Future<void> _openResidentManagement(
    Map<String, dynamic> occupant,
    String roomNo,
    String bedNo,
  ) async {
    final action = await showResidentManagementSheet(
      context,
      occupant: occupant,
      roomNumber: roomNo,
      bedNumber: bedNo,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
      onCall: _makePhoneCall,
      onWhatsApp: _launchWhatsApp,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case ResidentSheetAction.transfer:
        await _transferResident(occupant, roomNo, bedNo);
      case ResidentSheetAction.vacate:
        await _unassignResident(occupant, roomNo, bedNo);
    }
  }

  Future<void> _openRoomDetails(String roomNumber) async {
    final action = await showRoomDetailsSheet(
      context,
      roomNumber: roomNumber,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case ManageRoomOccupantAction():
        await _openResidentManagement(
          action.occupant,
          action.roomNumber,
          action.bedNumber,
        );
      case AssignRoomBedAction():
        await _assignResident(
          action.roomNumber,
          action.bedIdentifier,
          action.bedNumber,
        );
    }
  }

  Future<void> _openUnassignedResidents() async {
    final selectedResident = await showUnassignedResidentsSheet(
      context,
      snapshotListenable: _snapshotNotifier,
      actionsDisabledListenable: _actionsDisabledNotifier,
    );
    if (!mounted || selectedResident == null) return;
    if (selectedResident['_no_vacant_beds'] == true) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('No vacant beds available in the hostel.'),
          ),
        );
      return;
    }
    await _assignSpecificResidentToBed(selectedResident);
  }

  Future<void> _makePhoneCall(String phone) async {
    final cleanPhone = formatDialPhone(phone);
    if (cleanPhone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('No valid phone number provided.')),
          );
      }
      return;
    }
    await _launchExternal(Uri.parse('tel:$cleanPhone'));
  }

  Future<void> _launchWhatsApp(String phone, String name) async {
    var digits = extractPhoneDigits(phone);
    if (digits.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('No valid phone number provided.')),
          );
      }
      return;
    }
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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not open this app. Please try again.'),
          ),
        );
    }
  }

  List<_MatrixListItem> _buildVisibleItems() {
    if (_cachedVisibleItems != null &&
        identical(_cachedItemsSnapshot, _snapshot) &&
        _cachedItemsSearchQuery == _searchQuery &&
        _cachedItemsFtsKey == _ftsSearchKey &&
        identical(_cachedItemsFtsIds, _ftsMatchedIds) &&
        _cachedItemsFloorFilter == _selectedFloorFilter &&
        _cachedItemsOccupancyFilter == _occupancyFilter) {
      return _cachedVisibleItems!;
    }
    final queryLower = _searchQuery.toLowerCase();
    final activeFtsIds = _ftsSearchKey == queryLower ? _ftsMatchedIds : null;
    final items = <_MatrixListItem>[];
    final indexByKey = <Key, int>{};

    for (final floor in _snapshot.floors) {
      if (_selectedFloorFilter != null &&
          floor.floorNumber != _selectedFloorFilter) {
        continue;
      }

      final visibleRooms = <RoomDefinition>[];
      for (final room in floor.rooms) {
        var vacant = 0;
        var hasMatchingOccupant = false;
        for (final bed in room.beds) {
          final occ = _snapshot.occupantFor(room.roomNumber, bed.bedNumber);
          if (occ == null) {
            vacant++;
          } else if (queryLower.isNotEmpty) {
            final occId = (occ['id'] ?? '').toString().trim();
            final name = (occ['name'] ?? '').toString().toLowerCase();
            final phone = (occ['phone'] ?? '').toString().toLowerCase();
            final inst = (occ['institution'] ?? '').toString().toLowerCase();
            final bedRaw = (occ['bed_no'] ?? '').toString().toLowerCase();
            final bedNorm = normalizedBedNumber(bed.bedNumber).toLowerCase();
            if (name.contains(queryLower) ||
                phone.contains(queryLower) ||
                inst.contains(queryLower) ||
                bedRaw.contains(queryLower) ||
                bedNorm.contains(queryLower) ||
                (activeFtsIds != null &&
                    occId.isNotEmpty &&
                    activeFtsIds.contains(occId))) {
              hasMatchingOccupant = true;
            }
          }
        }

        if (_occupancyFilter == 'available' && vacant == 0) continue;
        if (_occupancyFilter == 'full' && vacant > 0) continue;

        if (queryLower.isNotEmpty) {
          final matchesRoomNo = room.roomNumber.toLowerCase().contains(
            queryLower,
          );
          final matchesType = room.roomType.toLowerCase().contains(queryLower);
          if (!matchesRoomNo && !matchesType && !hasMatchingOccupant) {
            continue;
          }
        }
        visibleRooms.add(room);
      }

      if (visibleRooms.isEmpty) continue;
      indexByKey[ValueKey('floor-${floor.floorNumber}')] = items.length;
      items.add(_FloorHeaderItem(floor));
      for (var i = 0; i < visibleRooms.length; i++) {
        indexByKey[ValueKey('room-${visibleRooms[i].roomNumber}')] =
            items.length;
        items.add(_RoomCardItem(visibleRooms[i], i));
      }
    }

    final result = List<_MatrixListItem>.unmodifiable(items);
    _cachedItemsSnapshot = _snapshot;
    _cachedItemsSearchQuery = _searchQuery;
    _cachedItemsFtsKey = _ftsSearchKey;
    _cachedItemsFtsIds = _ftsMatchedIds;
    _cachedItemsFloorFilter = _selectedFloorFilter;
    _cachedItemsOccupancyFilter = _occupancyFilter;
    _cachedItemIndexByKey = Map.unmodifiable(indexByKey);
    _cachedVisibleItems = result;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final visibleItems = _buildVisibleItems();
    final unassignedCount = _snapshot.unassignedResidents.length;

    return Scaffold(
      backgroundColor: palette.surface,
      body: LoadStateView(
        state: _loadState,
        onRetry: _fetchData,
        loadingLabel: 'Loading rooms\u2026',
        loadingSkeleton: const AppLoadingSkeleton.rooms(),
        child: RefreshIndicator(
          color: palette.brand700,
          onRefresh: _fetchData,
          child: CustomScrollView(
            controller: _roomScrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                sliver: SliverList.list(
                  children: [
                    MotionSwitcher(
                      animateSize: true,
                      retainOutgoing: false,
                      child: _isShowingOfflineSnapshot
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: OfflineSnapshotBanner(
                                  onRetry: _fetchData,
                                ),
                              ),
                            )
                          : _requiresRoomRefresh
                          ? Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                children: [
                                  Text(
                                    'Refresh rooms to confirm the last result before making another change.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: palette.ink700),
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
                                      : 'Saving room changes\u2026',
                                  style: TextStyle(color: palette.brand700),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    MotionEntrance(
                      index: 0,
                      child: RoomMatrixHeader(onSync: _fetchData),
                    ),
                    const SizedBox(height: 18),
                    MotionEntrance(
                      index: 1,
                      child: RoomOccupancyOverviewCard(snapshot: _snapshot),
                    ),
                    MotionSwitcher(
                      animateSize: true,
                      retainOutgoing: false,
                      child: _snapshot.residents.isEmpty
                          ? const AppEmptyState(
                              title: 'No residents yet.',
                              message: 'Vacant beds are available below.',
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (unassignedCount > 0) ...[
                      const SizedBox(height: 14),
                      MotionEntrance(
                        index: 2,
                        child: UnassignedResidentsBanner(
                          count: unassignedCount,
                          onTap: _openUnassignedResidents,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                  ],
                ),
              ),
              PinnedHeaderSliver(
                child: ColoredBox(
                  color: palette.surface,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: RoomFilterBar(
                      searchController: _searchController,
                      searchQuery: _searchQuery,
                      floors: _snapshot.floors,
                      selectedFloorFilter: _selectedFloorFilter,
                      occupancyFilter: _occupancyFilter,
                      onClearSearch: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      onFloorChanged: (val) =>
                          setState(() => _selectedFloorFilter = val),
                      onOccupancyChanged: (val) =>
                          setState(() => _occupancyFilter = val),
                    ),
                  ),
                ),
              ),
              if (visibleItems.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
                  sliver: SliverToBoxAdapter(
                    child: _EmptyFilterState(
                      onResetFilters: () {
                        _searchController.clear();
                        setState(() {
                          _searchQuery = '';
                          _selectedFloorFilter = null;
                          _occupancyFilter = 'all';
                        });
                      },
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
                  sliver: SliverList.builder(
                    itemCount: visibleItems.length,
                    findChildIndexCallback: (key) => _cachedItemIndexByKey[key],
                    itemBuilder: (context, index) {
                      final item = visibleItems[index];
                      return switch (item) {
                        _FloorHeaderItem() => FloorHeaderTile(
                          key: ValueKey('floor-${item.floor.floorNumber}'),
                          floor: item.floor,
                          snapshot: _snapshot,
                        ),
                        _RoomCardItem() => MotionEntrance(
                          key: ValueKey('room-${item.room.roomNumber}'),
                          index: item.indexInFloor,
                          child: RoomMatrixCard(
                            room: item.room,
                            snapshot: _snapshot,
                            actionsDisabled: _roomActionsDisabled,
                            onRoomDetailsTap: () =>
                                _openRoomDetails(item.room.roomNumber),
                            onVacantBedTap: (bed) => _assignResident(
                              item.room.roomNumber,
                              bed.rawIdentifier,
                              bed.bedNumber,
                            ),
                            onOccupiedBedTap: (bed, occupant) =>
                                _openResidentManagement(
                                  occupant,
                                  item.room.roomNumber,
                                  bed.bedNumber,
                                ),
                          ),
                        ),
                      };
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyFilterState extends StatelessWidget {
  const _EmptyFilterState({required this.onResetFilters});

  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 54,
              color: palette.ink500.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              'No rooms or occupants match your filters',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: palette.ink900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Try clearing your search query or selecting "All Floors"',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: palette.ink500),
            ),
            const SizedBox(height: 16),
            MotionPress(
              child: OutlinedButton(
                onPressed: onResetFilters,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: palette.brand700),
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  'Reset Filters',
                  style: TextStyle(
                    color: palette.brand700,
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
}
