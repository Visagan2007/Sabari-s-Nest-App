import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_error_handler.dart';
import '../../core/state/admin_actions_bus.dart';

class AdminApprovalsRepository {
  AdminApprovalsRepository(this._client, {AdminActionsBus? adminActionsBus})
    : _adminActionsBus = adminActionsBus ?? AdminActionsBus.instance;

  final SupabaseClient _client;
  final AdminActionsBus _adminActionsBus;
  static const _timeout = Duration(seconds: 15);
  static const _maxRows = 500;

  Future<List<Map<String, dynamic>>> fetchResidents() async {
    List<dynamic> res;
    try {
      res = await _client
          .from('profiles')
          .select(
            'id, name, phone, role, institution, guardian_name, guardian_phone, is_approved, created_at, avatar_url',
          )
          .inFilter('role', ['student', 'professional'])
          .order('created_at', ascending: false)
          .order('id', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      if (error.code != '42703') rethrow;
      res = await _client
          .from('profiles')
          .select(
            'id, name, phone, role, institution, guardian_name, guardian_phone, created_at, avatar_url',
          )
          .inFilter('role', ['student', 'professional'])
          .order('created_at', ascending: false)
          .order('id', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout);
    }
    return res
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList(growable: false);
  }

  Future<void> approveResident(String userId) async {
    await _client
        .from('profiles')
        .update({'is_approved': true})
        .eq('id', userId)
        .select('id')
        .single()
        .timeout(_timeout);
    unawaited(
      _adminActionsBus
          .broadcast('user_approved', {'user_id': userId})
          .catchError((Object error, StackTrace stack) {
            reportAppError(
              error,
              source: 'User approval broadcast',
              stackTrace: stack,
            );
          }),
    );
  }

  Future<void> declineResident(String userId) async {
    await _client
        .rpc('delete_user_by_id', params: {'target_user_id': userId})
        .timeout(_timeout);
    unawaited(
      _adminActionsBus
          .broadcast('user_deleted', {'user_id': userId})
          .catchError((Object error, StackTrace stack) {
            reportAppError(
              error,
              source: 'User decline broadcast',
              stackTrace: stack,
            );
          }),
    );
  }
}
