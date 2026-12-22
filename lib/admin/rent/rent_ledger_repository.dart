import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/state/admin_actions_bus.dart';
import 'rent_ledger_models.dart';

class RentLedgerRepository {
  RentLedgerRepository(this._client, {AdminActionsBus? adminActionsBus})
    : _adminActionsBus = adminActionsBus ?? AdminActionsBus.instance;

  final SupabaseClient _client;
  final AdminActionsBus _adminActionsBus;
  static const _timeout = Duration(seconds: 15);
  static const _maxRows = 1000;
  static final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');

  static const _extendedRentColumns =
      'id, resident_id, amount_due, amount_paid, due_date, status, room_rent, mess_charges, payment_method, upi_reference, created_at';
  static const _legacyRentColumns =
      'id, resident_id, amount_due, amount_paid, due_date, status, created_at';

  bool _isMissingColumn(PostgrestException error) => error.code == '42703';

  bool _isMissingRpc(PostgrestException error, String fnName) =>
      error.code == 'PGRST202' ||
      error.code == '42883' ||
      error.message.toLowerCase().contains(fnName.toLowerCase());

  Future<List<dynamic>> _fetchRentRows(String monthYear) async {
    Future<List<dynamic>> runSelect(String columns) => _client
        .from('rent_ledger')
        .select(columns)
        .eq('month_year', monthYear)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(_maxRows)
        .timeout(_timeout);

    try {
      return await runSelect(_extendedRentColumns);
    } on PostgrestException catch (error) {
      if (!_isMissingColumn(error)) rethrow;
      return runSelect(_legacyRentColumns);
    }
  }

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
      _fetchRentRows(monthYear),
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

  Future<void> recordPayment({
    required String invoiceId,
    required num paymentAmount,
    required num currentPaid,
    required num amountDue,
    String? paymentMethod,
    String? reference,
  }) async {
    final trimmedId = invoiceId.trim();
    if (trimmedId.isEmpty) {
      throw const FormatException('Invoice ID cannot be empty.');
    }
    if (!paymentAmount.isFinite || paymentAmount <= 0) {
      throw const FormatException('Payment amount must be greater than zero.');
    }
    final trimmedMethod = paymentMethod?.trim();
    final effectiveMethod = (trimmedMethod == null || trimmedMethod.isEmpty)
        ? null
        : trimmedMethod;
    final trimmedRef = reference?.trim();
    final effectiveRef = (trimmedRef == null || trimmedRef.isEmpty)
        ? null
        : trimmedRef;

    try {
      await _client
          .rpc(
            'record_rent_payment',
            params: {
              'p_invoice_id': trimmedId,
              'p_payment_amount': paymentAmount,
              'p_payment_method': effectiveMethod,
              'p_reference': effectiveRef,
            },
          )
          .timeout(_timeout);
      return;
    } on PostgrestException catch (error) {
      if (!_isMissingRpc(error, 'record_rent_payment')) rethrow;
    }

    final newPaidPaise =
        RentMoney.toPaise(currentPaid) + RentMoney.toPaise(paymentAmount);
    final newPaid = RentMoney.fromPaise(newPaidPaise);
    final status = computeRentStatus(amountDue: amountDue, amountPaid: newPaid);

    final extendedPayload = <String, dynamic>{
      'amount_paid': newPaid,
      'status': status,
      'payment_method': ?effectiveMethod,
      'upi_reference': ?effectiveRef,
    };

    try {
      await _client
          .from('rent_ledger')
          .update(extendedPayload)
          .eq('id', trimmedId)
          .select('id')
          .single()
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      if (!_isMissingColumn(error)) rethrow;
      await _client
          .from('rent_ledger')
          .update({'amount_paid': newPaid, 'status': status})
          .eq('id', trimmedId)
          .select('id')
          .single()
          .timeout(_timeout);
    }
  }

  Future<bool> generateSingleInvoice({
    required String residentId,
    required String monthYear,
    required num amountDue,
    required DateTime dueDate,
    num? roomRent,
    num? messCharges,
  }) async {
    Future<List<dynamic>> runUpsert({required bool includeBreakdown}) => _client
        .from('rent_ledger')
        .upsert(
          {
            'resident_id': residentId,
            'month_year': monthYear,
            'amount_due': amountDue,
            'amount_paid': 0,
            'due_date': _isoDateFormat.format(dueDate),
            'status': 'pending',
            if (includeBreakdown && roomRent != null) 'room_rent': roomRent,
            if (includeBreakdown && messCharges != null)
              'mess_charges': messCharges,
          },
          onConflict: 'resident_id,month_year',
          ignoreDuplicates: true,
        )
        .select('id')
        .timeout(_timeout);

    List<dynamic> rows;
    if (roomRent != null || messCharges != null) {
      try {
        rows = await runUpsert(includeBreakdown: true);
      } on PostgrestException catch (error) {
        if (!_isMissingColumn(error)) rethrow;
        rows = await runUpsert(includeBreakdown: false);
      }
    } else {
      rows = await runUpsert(includeBreakdown: false);
    }
    return rows.isNotEmpty;
  }

  Future<int> generateMissingInvoices({
    required List<String> residentIds,
    required String monthYear,
    required num amountDue,
    required DateTime dueDate,
  }) async {
    final formattedDueDate = _isoDateFormat.format(dueDate);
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
