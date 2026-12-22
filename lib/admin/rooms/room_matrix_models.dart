import 'dart:collection';

import '../../shared/utils/bed_number.dart';

export '../../shared/utils/phone_utils.dart'
    show extractPhoneDigits, formatDialPhone;

class BedDefinition {
  const BedDefinition({
    required this.rawIdentifier,
    required this.bedNumber,
    this.id,
    this.roomId,
  });

  final String? id;
  final String? roomId;
  final String rawIdentifier;
  final String bedNumber;
}

class RoomDefinition {
  const RoomDefinition({
    required this.floorNumber,
    required this.roomNumber,
    required this.roomType,
    required this.beds,
    this.id,
  });

  final String? id;
  final int floorNumber;
  final String roomNumber;
  final String roomType;
  final List<BedDefinition> beds;

  int get capacity => beds.length;
}

class FloorDefinition {
  const FloorDefinition({
    required this.floorNumber,
    required this.floorName,
    required this.rooms,
  });

  final int floorNumber;
  final String floorName;
  final List<RoomDefinition> rooms;
}

class VacantBedSlot {
  const VacantBedSlot({
    required this.roomNumber,
    required this.bedIdentifier,
    required this.bedNumber,
    required this.floorName,
    required this.roomType,
  });

  final String roomNumber;
  final String bedIdentifier;
  final String bedNumber;
  final String floorName;
  final String roomType;
}

class RoomMatrixSnapshot {
  const RoomMatrixSnapshot({
    required this.floors,
    required this.residents,
    required this.occupantsByBed,
    required this.unassignedResidents,
    this.precomputedTotalRooms,
    this.precomputedTotalCapacity,
    this.precomputedOccupiedBeds,
  });

  factory RoomMatrixSnapshot.empty() => const RoomMatrixSnapshot(
    floors: [],
    residents: [],
    occupantsByBed: {},
    unassignedResidents: [],
    precomputedTotalRooms: 0,
    precomputedTotalCapacity: 0,
    precomputedOccupiedBeds: 0,
  );

  /// Reconstructs a [RoomMatrixSnapshot] from serialized offline cache JSON.
  static RoomMatrixSnapshot? tryFromJson(Map<String, dynamic> json) {
    final rawFloors = json['floors'];
    final rawResidents = json['residents'];
    if (rawFloors is! List || rawResidents is! List) return null;

    final residents = <Map<String, dynamic>>[
      for (final item in rawResidents)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    final floors = <FloorDefinition>[];
    for (final rawFloor in rawFloors) {
      if (rawFloor is! Map) return null;
      final floorNumber = rawFloor['floor_number'];
      final floorName = rawFloor['floor_name'];
      final rawRooms = rawFloor['rooms'];
      if (floorNumber is! int || floorName is! String || rawRooms is! List) {
        return null;
      }
      final rooms = <RoomDefinition>[];
      for (final rawRoom in rawRooms) {
        if (rawRoom is! Map) return null;
        final roomNumber = rawRoom['room_number'];
        final roomType = rawRoom['room_type'];
        final roomFloorNumber = rawRoom['floor_number'];
        final rawBeds = rawRoom['beds'];
        if (roomNumber is! String ||
            roomType is! String ||
            roomFloorNumber is! int ||
            rawBeds is! List) {
          return null;
        }
        final beds = <BedDefinition>[];
        for (final rawBed in rawBeds) {
          if (rawBed is! Map) return null;
          final rawIdentifier = rawBed['raw_identifier'];
          final bedNumber = rawBed['bed_number'];
          if (rawIdentifier is! String || bedNumber is! String) return null;
          beds.add(
            BedDefinition(
              id: rawBed['id']?.toString(),
              roomId: rawBed['room_id']?.toString(),
              rawIdentifier: rawIdentifier,
              bedNumber: bedNumber,
            ),
          );
        }
        rooms.add(
          RoomDefinition(
            id: rawRoom['id']?.toString(),
            floorNumber: roomFloorNumber,
            roomNumber: roomNumber,
            roomType: roomType,
            beds: List.unmodifiable(beds),
          ),
        );
      }
      floors.add(
        FloorDefinition(
          floorNumber: floorNumber,
          floorName: floorName,
          rooms: List.unmodifiable(rooms),
        ),
      );
    }

    final unmodifiableFloors = List<FloorDefinition>.unmodifiable(floors);
    final partitioned = _partitionResidents(residents);
    final counts = _computeSnapshotCounts(
      unmodifiableFloors,
      partitioned.occupantsByBed,
    );
    return RoomMatrixSnapshot(
      floors: unmodifiableFloors,
      residents: partitioned.residents,
      occupantsByBed: partitioned.occupantsByBed,
      unassignedResidents: partitioned.unassignedResidents,
      precomputedTotalRooms: counts.totalRooms,
      precomputedTotalCapacity: counts.totalCapacity,
      precomputedOccupiedBeds: counts.occupiedBeds,
    );
  }

  /// Serializes this snapshot cleanly for encrypted offline cache storage.
  Map<String, dynamic> toJson() => {
    'residents': residents,
    'floors': [
      for (final floor in floors)
        {
          'floor_number': floor.floorNumber,
          'floor_name': floor.floorName,
          'rooms': [
            for (final room in floor.rooms)
              {
                'id': room.id,
                'floor_number': room.floorNumber,
                'room_number': room.roomNumber,
                'room_type': room.roomType,
                'beds': [
                  for (final bed in room.beds)
                    {
                      'id': bed.id,
                      'room_id': bed.roomId,
                      'raw_identifier': bed.rawIdentifier,
                      'bed_number': bed.bedNumber,
                    },
                ],
              },
          ],
        },
    ],
  };

  final List<FloorDefinition> floors;
  final List<Map<String, dynamic>> residents;
  final Map<String, Map<String, dynamic>> occupantsByBed;
  final List<Map<String, dynamic>> unassignedResidents;
  final int? precomputedTotalRooms;
  final int? precomputedTotalCapacity;
  final int? precomputedOccupiedBeds;

  Map<String, dynamic>? occupantFor(String roomNo, String bedNo) =>
      _lookupOccupant(occupantsByBed, roomNo, bedNo);

  List<VacantBedSlot> allVacantBeds() {
    final vacant = <VacantBedSlot>[];
    for (final floor in floors) {
      for (final room in floor.rooms) {
        for (final bed in room.beds) {
          if (occupantFor(room.roomNumber, bed.bedNumber) == null) {
            vacant.add(
              VacantBedSlot(
                roomNumber: room.roomNumber,
                bedIdentifier: bed.rawIdentifier,
                bedNumber: bed.bedNumber,
                floorName: floor.floorName,
                roomType: room.roomType,
              ),
            );
          }
        }
      }
    }
    return vacant;
  }

  int get totalRooms =>
      precomputedTotalRooms ??
      _computeSnapshotCounts(floors, occupantsByBed).totalRooms;

  int get totalCapacity =>
      precomputedTotalCapacity ??
      _computeSnapshotCounts(floors, occupantsByBed).totalCapacity;

  int get occupiedBeds =>
      precomputedOccupiedBeds ??
      _computeSnapshotCounts(floors, occupantsByBed).occupiedBeds;

  int get vacantBeds {
    final cap = precomputedTotalCapacity;
    final occ = precomputedOccupiedBeds;
    if (cap != null && occ != null) {
      return (cap - occ).clamp(0, cap);
    }
    final summary = _computeSnapshotCounts(floors, occupantsByBed);
    final resolvedCap = cap ?? summary.totalCapacity;
    final resolvedOcc = occ ?? summary.occupiedBeds;
    return (resolvedCap - resolvedOcc).clamp(0, resolvedCap);
  }

  FloorDefinition? floorForRoom(String roomNumber) {
    final target = roomNumber.trim().toUpperCase();
    for (final floor in floors) {
      for (final room in floor.rooms) {
        if (room.roomNumber.trim().toUpperCase() == target) return floor;
      }
    }
    return null;
  }

  RoomDefinition? roomByNumber(String roomNumber) {
    final target = roomNumber.trim().toUpperCase();
    for (final floor in floors) {
      for (final room in floor.rooms) {
        if (room.roomNumber.trim().toUpperCase() == target) return room;
      }
    }
    return null;
  }
}

final RegExp _naturalRoomPattern = RegExp(r'^([A-Za-z]*)(\d+)(.*)$');

String? nonEmptyTrimmed(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

String floorLabelForNumber(int floorNumber) {
  switch (floorNumber) {
    case 0:
      return 'Ground Floor';
    case 1:
      return '1st Floor';
    case 2:
      return '2nd Floor';
    case 3:
      return '3rd Floor';
    default:
      return '${floorNumber}th Floor';
  }
}

int compareNaturalBed(String a, String b) {
  final normA = normalizedBedNumber(a);
  final normB = normalizedBedNumber(b);
  final intA = int.tryParse(normA);
  final intB = int.tryParse(normB);
  if (intA != null && intB != null) {
    final cmp = intA.compareTo(intB);
    return cmp != 0 ? cmp : normA.compareTo(normB);
  }
  if (intA != null) return -1;
  if (intB != null) return 1;
  return normA.compareTo(normB);
}

int _compareNaturalRoom(String a, String b) {
  final matchA = _naturalRoomPattern.firstMatch(a.trim());
  final matchB = _naturalRoomPattern.firstMatch(b.trim());
  if (matchA != null && matchB != null) {
    final prefixCmp = matchA
        .group(1)!
        .toUpperCase()
        .compareTo(matchB.group(1)!.toUpperCase());
    if (prefixCmp != 0) return prefixCmp;
    final numCmp = int.parse(matchA.group(2)!)
        .compareTo(int.parse(matchB.group(2)!));
    if (numCmp != 0) return numCmp;
    return matchA.group(3)!.compareTo(matchB.group(3)!);
  }
  return a.toUpperCase().compareTo(b.toUpperCase());
}

const Map<String, int> _defaultRoomCapacities = {
  'F1': 4,
  'F2': 4,
  'F3': 6,
  'F4': 5,
  'F5': 8,
  'S1': 5,
  'S2': 6,
  'S3': 6,
};

List<FloorDefinition> defaultHostelFloors() {
  RoomDefinition makeRoom(int floor, String roomNumber, int capacity) =>
      RoomDefinition(
        floorNumber: floor,
        roomNumber: roomNumber,
        roomType: '$capacity-Share',
        beds: List.generate(
          capacity,
          (i) =>
              BedDefinition(rawIdentifier: '${i + 1}', bedNumber: '${i + 1}'),
          growable: false,
        ),
      );

  return [
    FloorDefinition(
      floorNumber: 1,
      floorName: '1st Floor',
      rooms: [
        makeRoom(1, 'F1', 4),
        makeRoom(1, 'F2', 4),
        makeRoom(1, 'F3', 6),
        makeRoom(1, 'F4', 5),
        makeRoom(1, 'F5', 8),
      ],
    ),
    FloorDefinition(
      floorNumber: 2,
      floorName: '2nd Floor',
      rooms: [makeRoom(2, 'S1', 5), makeRoom(2, 'S2', 6), makeRoom(2, 'S3', 6)],
    ),
  ];
}

({
  List<Map<String, dynamic>> residents,
  Map<String, Map<String, dynamic>> occupantsByBed,
  List<Map<String, dynamic>> unassignedResidents,
  Map<String, Set<String>> extraRoomBeds,
})
_partitionResidents(List<Map<String, dynamic>> residents) {
  final normalizedResidents = residents
      .map((r) => Map<String, dynamic>.from(r))
      .toList(growable: false);
  final occupants = <String, Map<String, dynamic>>{};
  final unassigned = <Map<String, dynamic>>[];
  final extraRoomBeds = <String, Set<String>>{};

  for (final resident in normalizedResidents) {
    final room = nonEmptyTrimmed(resident['room_no']);
    final bed = nonEmptyTrimmed(resident['bed_no']);
    if (room == null || bed == null) {
      unassigned.add(resident);
      continue;
    }
    final roomKey = room.toUpperCase();
    final canonicalBed = normalizedBedNumber(bed);
    occupants.putIfAbsent('${roomKey}_$canonicalBed', () => resident);
    if (bed != canonicalBed) {
      occupants.putIfAbsent('${roomKey}_$bed', () => resident);
    }
    extraRoomBeds.putIfAbsent(roomKey, () => <String>{}).add(canonicalBed);
  }

  return (
    residents: List.unmodifiable(normalizedResidents),
    occupantsByBed: Map.unmodifiable(occupants),
    unassignedResidents: List.unmodifiable(unassigned),
    extraRoomBeds: extraRoomBeds,
  );
}

RoomMatrixSnapshot buildRoomMatrixSnapshot({
  required List<Map<String, dynamic>> residents,
  required List<Map<String, dynamic>> dbRooms,
  required List<Map<String, dynamic>> dbBeds,
}) {
  final partitioned = _partitionResidents(residents);
  final normalizedResidents = partitioned.residents;
  final occupants = partitioned.occupantsByBed;
  final unassigned = partitioned.unassignedResidents;
  final extraRoomBeds = partitioned.extraRoomBeds;

  final List<FloorDefinition> floors;
  if (dbRooms.isEmpty) {
    floors = defaultHostelFloors();
  } else {
    final bedsByRoomId = <String, List<BedDefinition>>{};
    for (final rawBed in dbBeds) {
      final roomId = nonEmptyTrimmed(rawBed['room_id']);
      final rawIdentifier = nonEmptyTrimmed(rawBed['bed_identifier']);
      if (roomId == null || rawIdentifier == null) continue;
      final bedNumber = normalizedBedNumber(rawIdentifier);
      bedsByRoomId
          .putIfAbsent(roomId, () => [])
          .add(
            BedDefinition(
              id: nonEmptyTrimmed(rawBed['id']),
              roomId: roomId,
              rawIdentifier: rawIdentifier,
              bedNumber: bedNumber,
            ),
          );
    }

    final roomsByFloor = SplayTreeMap<int, List<RoomDefinition>>();
    for (final rawRoom in dbRooms) {
      final roomId = nonEmptyTrimmed(rawRoom['id']);
      final roomNumber = nonEmptyTrimmed(rawRoom['room_number']);
      if (roomNumber == null) continue;
      final rawFloor = rawRoom['floor_number'];
      final floorNumber = rawFloor is int
          ? rawFloor
          : (rawFloor is num
                ? rawFloor.toInt()
                : int.tryParse(rawFloor?.toString().trim() ?? '') ?? 1);

      final rawRoomBeds = roomId != null
          ? (bedsByRoomId[roomId] ?? const <BedDefinition>[])
          : const <BedDefinition>[];
      final dedupedBeds = <String, BedDefinition>{};
      for (final bed in rawRoomBeds) {
        dedupedBeds.putIfAbsent(bed.bedNumber, () => bed);
      }

      if (dedupedBeds.isEmpty) {
        final fallbackCap =
            _defaultRoomCapacities[roomNumber.toUpperCase()] ?? 0;
        for (var i = 1; i <= fallbackCap; i++) {
          final id = '$i';
          dedupedBeds[id] = BedDefinition(rawIdentifier: id, bedNumber: id);
        }
      }

      for (final assignedBed
          in extraRoomBeds[roomNumber.toUpperCase()] ?? const <String>{}) {
        dedupedBeds.putIfAbsent(
          assignedBed,
          () =>
              BedDefinition(rawIdentifier: assignedBed, bedNumber: assignedBed),
        );
      }

      final sortedBeds = dedupedBeds.values.toList()
        ..sort((a, b) => compareNaturalBed(a.bedNumber, b.bedNumber));

      roomsByFloor
          .putIfAbsent(floorNumber, () => [])
          .add(
            RoomDefinition(
              id: roomId,
              floorNumber: floorNumber,
              roomNumber: roomNumber,
              roomType: '${sortedBeds.length}-Share',
              beds: List.unmodifiable(sortedBeds),
            ),
          );
    }

    floors = roomsByFloor.entries
        .map((entry) {
          final rooms = List<RoomDefinition>.from(entry.value)
            ..sort((a, b) => _compareNaturalRoom(a.roomNumber, b.roomNumber));
          return FloorDefinition(
            floorNumber: entry.key,
            floorName: floorLabelForNumber(entry.key),
            rooms: List.unmodifiable(rooms),
          );
        })
        .toList(growable: false);
  }

  final unmodifiableFloors = List<FloorDefinition>.unmodifiable(floors);
  final unmodifiableOccupants = Map<String, Map<String, dynamic>>.unmodifiable(
    occupants,
  );
  final counts = _computeSnapshotCounts(
    unmodifiableFloors,
    unmodifiableOccupants,
  );
  return RoomMatrixSnapshot(
    floors: unmodifiableFloors,
    residents: List.unmodifiable(normalizedResidents),
    occupantsByBed: unmodifiableOccupants,
    unassignedResidents: List.unmodifiable(unassigned),
    precomputedTotalRooms: counts.totalRooms,
    precomputedTotalCapacity: counts.totalCapacity,
    precomputedOccupiedBeds: counts.occupiedBeds,
  );
}

Map<String, dynamic>? _lookupOccupant(
  Map<String, Map<String, dynamic>> occupantsByBed,
  String roomNo,
  String bedNo,
) {
  final rKey = roomNo.trim().toUpperCase();
  final trimmedBed = bedNo.trim();
  if (rKey.isEmpty || trimmedBed.isEmpty) return null;
  final canonical = normalizedBedNumber(trimmedBed);
  if (occupantsByBed.containsKey('${rKey}_$canonical')) {
    return occupantsByBed['${rKey}_$canonical'];
  }
  if (occupantsByBed.containsKey('${rKey}_$trimmedBed')) {
    return occupantsByBed['${rKey}_$trimmedBed'];
  }
  final numVal = int.tryParse(canonical);
  if (numVal != null && numVal >= 1 && numVal <= 26) {
    final letter = String.fromCharCode(64 + numVal);
    if (occupantsByBed.containsKey('${rKey}_$letter')) {
      return occupantsByBed['${rKey}_$letter'];
    }
  }
  return null;
}

({int totalRooms, int totalCapacity, int occupiedBeds}) _computeSnapshotCounts(
  List<FloorDefinition> floors,
  Map<String, Map<String, dynamic>> occupantsByBed,
) {
  var totalRooms = 0;
  var totalCapacity = 0;
  var occupiedBeds = 0;
  for (final floor in floors) {
    totalRooms += floor.rooms.length;
    for (final room in floor.rooms) {
      totalCapacity += room.capacity;
      for (final bed in room.beds) {
        if (_lookupOccupant(occupantsByBed, room.roomNumber, bed.bedNumber) !=
            null) {
          occupiedBeds++;
        }
      }
    }
  }
  return (
    totalRooms: totalRooms,
    totalCapacity: totalCapacity,
    occupiedBeds: occupiedBeds,
  );
}
