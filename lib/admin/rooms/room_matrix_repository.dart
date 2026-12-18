import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/state/admin_actions_bus.dart';
import 'room_matrix_models.dart';

class RoomMatrixRepository {
  RoomMatrixRepository(this._client, {AdminActionsBus? adminActionsBus})
    : _adminActionsBus = adminActionsBus ?? AdminActionsBus.instance;

  final SupabaseClient _client;
  final AdminActionsBus _adminActionsBus;
  static const _timeout = Duration(seconds: 15);
  static const _maxRows = 1000;

  static bool _isMissingSchemaObject(Object error) =>
      error is PostgrestException &&
      (error.code == 'PGRST205' || error.code == '42P01');

  Future<List<Map<String, dynamic>>> _fetchResidents() async {
    List<dynamic> rows;
    try {
      rows = await _client
          .from('profiles')
          .select(
            'id, name, avatar_url, phone, guardian_name, guardian_phone, role, institution, deposit_paid, room_no, bed_no, is_approved',
          )
          .inFilter('role', ['student', 'professional'])
          .order('name', ascending: true)
          .order('id', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      if (error.code != '42703') rethrow;
      rows = await _client
          .from('profiles')
          .select(
            'id, name, avatar_url, phone, guardian_name, guardian_phone, role, institution, deposit_paid, room_no, bed_no',
          )
          .inFilter('role', ['student', 'professional'])
          .order('name', ascending: true)
          .order('id', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout);
    }
    return rows
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> _fetchRooms() async {
    try {
      final rows = await _client
          .from('rooms')
          .select('id, floor_number, room_number')
          .order('floor_number', ascending: true)
          .order('room_number', ascending: true)
          .limit(200)
          .timeout(_timeout);
      return rows
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
    } on PostgrestException catch (error) {
      if (_isMissingSchemaObject(error)) return const [];
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> _fetchBeds() async {
    try {
      final rows = await _client
          .from('beds')
          .select('id, room_id, bed_identifier, is_occupied, resident_id')
          .order('bed_identifier', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout);
      return rows
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
    } on PostgrestException catch (error) {
      if (_isMissingSchemaObject(error)) return const [];
      rethrow;
    }
  }

  Future<RoomMatrixSnapshot> fetchMatrix() async {
    final results = await Future.wait<List<Map<String, dynamic>>>([
      _fetchResidents(),
      _fetchRooms(),
      _fetchBeds(),
    ]);
    return buildRoomMatrixSnapshot(
      residents: results[0],
      dbRooms: results[1],
      dbBeds: results[2],
    );
  }

  Future<void> assignBed({
    required String residentId,
    required String roomNumber,
    required String bedIdentifier,
  }) async {
    await _client
        .rpc(
          'assign_bed',
          params: {
            'p_resident_id': residentId,
            'p_room_number': roomNumber,
            'p_bed_identifier': bedIdentifier,
          },
        )
        .timeout(_timeout);
  }

  Future<void> vacateBed({
    required String residentId,
    required String expectedRoom,
    required String expectedBed,
  }) async {
    await _client
        .rpc(
          'vacate_bed',
          params: {
            'p_resident_id': residentId,
            'p_expected_room': expectedRoom,
            'p_expected_bed': expectedBed,
          },
        )
        .timeout(_timeout);
  }

  Future<void> transferBed({
    required String residentId,
    required String fromRoom,
    required String fromBed,
    required String toRoom,
    required String toBed,
  }) async {
    await _client
        .rpc(
          'transfer_bed',
          params: {
            'p_resident_id': residentId,
            'p_from_room': fromRoom,
            'p_from_bed': fromBed,
            'p_to_room': toRoom,
            'p_to_bed': toBed,
          },
        )
        .timeout(_timeout);
  }

  Future<void> broadcastRoomUpdated() =>
      _adminActionsBus.broadcast('room_updated');
}
