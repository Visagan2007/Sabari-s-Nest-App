import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/state/admin_actions_bus.dart';

class RentLedgerRepository {
  RentLedgerRepository(this._client, {AdminActionsBus? adminActionsBus})
    : _adminActionsBus = adminActionsBus ?? AdminActionsBus.instance;

  final SupabaseClient _client;
  final AdminActionsBus _adminActionsBus;
  static const _timeout = Duration(seconds: 15);
  static const _maxRows = 1000;

  Future<
    ({
      List<Map<String, dynamic>> residents,
      Map<String, Map<String, dynamic>> invoicesByResidentId,
    })
  >
  fetchMonthLedger(String monthYear) async {
    final results = await Future.wait<List<dynamic>>([
      _client
          .from('profiles')
          .select(
            'id, name, avatar_url, room_no, bed_no, security_deposit, deposit_paid',
          )
          .inFilter('role', ['student', 'professional'])
          .not('room_no', 'is', null)
          .neq('room_no', '')
          .order('room_no', ascending: true)
          .order('bed_no', ascending: true)
          .order('id', ascending: true)
          .limit(_maxRows)
          .timeout(_timeout),
      _client
          .from('rent_ledger')
          .select(
            'id, resident_id, amount_due, amount_paid, status, created_at',
          )
          .eq('month_year', monthYear)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(_maxRows)
          .timeout(_timeout),
    ]);

    final residents = <Map<String, dynamic>>[];
    for (final raw in results[0]) {
      final row = Map<String, dynamic>.from(raw as Map);
      final id = (row['id'] ?? '').toString().trim();
      final roomNo = (row['room_no'] ?? '').toString().trim();
      if (id.isEmpty || roomNo.isEmpty) continue;
      residents.add({...row, 'id': id, 'room_no': roomNo});
    }

    final invoices = <String, Map<String, dynamic>>{};
    for (final raw in results[1]) {
      final row = Map<String, dynamic>.from(raw as Map);
      final residentId = (row['resident_id'] ?? '').toString().trim();
      if (residentId.isEmpty) continue;
      // Preserve the newest row when legacy duplicates exist for the month.
      invoices.putIfAbsent(residentId, () => row);
    }

    return (residents: residents, invoicesByResidentId: invoices);
  }

  Future<void> markRentPaid(String invoiceId) async {
    await _client
        .rpc('mark_rent_paid', params: {'invoice_id': invoiceId})
        .timeout(_timeout);
  }

  Future<void> updateResidentFinances({
    required String residentId,
    required String invoiceId,
    required num rentAmount,
    required int depositAmount,
    required bool depositIsPaid,
  }) async {
    await _client
        .rpc(
          'update_resident_finances',
          params: {
            'target_resident_id': residentId,
            'target_invoice_id': invoiceId,
            'rent_amount': rentAmount,
            'deposit_amount': depositAmount,
            'deposit_is_paid': depositIsPaid,
          },
        )
        .timeout(_timeout);
  }

  Future<bool> generateSingleInvoice({
    required String residentId,
    required String monthYear,
    required num amountDue,
    required DateTime dueDate,
  }) async {
    final rows = await _client
        .from('rent_ledger')
        .upsert(
          {
            'resident_id': residentId,
            'month_year': monthYear,
            'amount_due': amountDue,
            'amount_paid': 0,
            'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
            'status': 'pending',
          },
          onConflict: 'resident_id,month_year',
          ignoreDuplicates: true,
        )
        .select('id')
        .timeout(_timeout);
    return (rows as List).isNotEmpty;
  }

  Future<int> generateMissingInvoices({
    required List<String> residentIds,
    required String monthYear,
    required num amountDue,
    required DateTime dueDate,
  }) async {
    final formattedDueDate = DateFormat('yyyy-MM-dd').format(dueDate);
    final payload = residentIds
        .map(
          (id) => {
            'resident_id': id,
            'month_year': monthYear,
            'amount_due': amountDue,
            'amount_paid': 0,
            'due_date': formattedDueDate,
            'status': 'pending',
          },
        )
        .toList(growable: false);
    final rows = await _client
        .from('rent_ledger')
        .upsert(
          payload,
          onConflict: 'resident_id,month_year',
          ignoreDuplicates: true,
        )
        .select('id')
        .timeout(_timeout);
    return (rows as List).length;
  }

  Future<void> broadcastRentUpdated() =>
      _adminActionsBus.broadcast('rent_updated', {'user_id': '*'});
}
