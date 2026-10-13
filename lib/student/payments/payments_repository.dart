import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'payments_models.dart';
import '../../shared/app_failure.dart';

/// Data access for the student payments screen.
///
/// Prefers the server-side `get_my_payment_summary()` RPC (one round trip,
/// totals computed in Postgres). If that function hasn't been deployed yet it
/// transparently falls back to parallel table reads, so this file is safe to
/// ship before the migration.
class PaymentsRepository {
  PaymentsRepository(this._client);

  final SupabaseClient _client;

  static const String _rpcName = 'get_my_payment_summary';

  /// Remembered for the app session so we don't probe a missing RPC on every
  /// refresh.
  bool _rpcMissing = false;

  Future<PaymentsSnapshot> fetch(String userId) {
    if (_client.auth.currentUser?.id != userId) {
      return Future.error(const AppSessionExpiredException());
    }
    return _fetch(userId).timeout(const Duration(seconds: 15));
  }

  Future<PaymentsSnapshot> _fetch(String userId) async {
    if (!_rpcMissing) {
      try {
        final res = await _client.rpc(_rpcName);
        if (res is Map) {
          return PaymentsSnapshot.fromSummaryJson(
            Map<String, dynamic>.from(res),
          );
        }
      } on PostgrestException catch (e) {
        if (!_isMissingFunction(e)) rethrow;
        _rpcMissing = true;
        if (kDebugMode) {
          debugPrint('[payments] $_rpcName not deployed; using table reads.');
        }
      }
    }
    return _fetchDirect(userId);
  }

  /// PGRST202 = function not in PostgREST schema cache; 42883 = undefined
  /// function in Postgres.
  static bool _isMissingFunction(PostgrestException e) =>
      e.code == 'PGRST202' ||
      e.code == '42883' ||
      (e.message.toLowerCase().contains('function') &&
          e.message.toLowerCase().contains('does not exist')) ||
      e.message.toLowerCase().contains('could not find the function');

  Future<PaymentsSnapshot> _fetchDirect(String userId) async {
    // `select()` (= `*`) on purpose: it picks up the optional `room_rent` /
    // `mess_charges` itemisation columns once they exist, without breaking
    // on databases that don't have them yet. Rows are per-resident and tiny.
    final Future<List<Map<String, dynamic>>> ledgerFuture = _client
        .from('rent_ledger')
        .select()
        .eq('resident_id', userId)
        .order('created_at', ascending: false);

    final Future<Map<String, dynamic>?> profileFuture = _client
        .from('profiles')
        .select('name, room_no, bed_no, deposit_paid, security_deposit')
        .eq('id', userId)
        .maybeSingle();

    final results = await Future.wait<Object?>([ledgerFuture, profileFuture]);
    final rawLedger = results[0] as List? ?? const [];
    final profile = results[1] as Map<String, dynamic>?;

    final invoices = rawLedger
        .map((e) {
          if (e is! Map || e['amount_due'] == null) {
            throw const FormatException('Invalid rent invoice.');
          }
          return RentInvoice.fromJson(Map<String, dynamic>.from(e));
        })
        .toList(growable: false);

    return PaymentsSnapshot.compute(
      invoices: invoices,
      profile: ResidentProfile.fromJson(profile),
    );
  }
}
