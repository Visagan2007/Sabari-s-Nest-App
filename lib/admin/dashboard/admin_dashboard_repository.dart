import 'dart:convert';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';
import '../../core/services/time_service.dart';

class AdminDashboardRepository {
  AdminDashboardRepository(this._client);

  final SupabaseClient _client;
  static const _timeout = Duration(seconds: 15);
  static final RegExp _whitespacePattern = RegExp(r'\s+');
  static final DateFormat _isoDateFormat = DateFormat('yyyy-MM-dd');
  static final DateFormat _monthYearFormat = DateFormat('MMMM yyyy');

  static bool _isMissingSchemaObject(Object error) {
    if (error is! PostgrestException) return false;
    if (error.code == 'PGRST205' || error.code == '42P01') return true;
    if ((error.code == '400' || error.code == '404') &&
        error.message.trimLeft().startsWith('{')) {
      try {
        final decoded = jsonDecode(error.message);
        if (decoded is Map) {
          final nestedCode = decoded['code']?.toString();
          return nestedCode == 'PGRST205' || nestedCode == '42P01';
        }
      } on FormatException {
        return false;
      }
    }
    return false;
  }

  static int _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    return int.tryParse(raw?.toString().trim() ?? '') ?? 0;
  }

  static num _asNum(Object? raw) {
    if (raw is num) return raw.isFinite ? raw : 0;
    final parsed = num.tryParse(raw?.toString().trim() ?? '');
    return parsed != null && parsed.isFinite ? parsed : 0;
  }

  static int _toPaise(num value) => value.isFinite ? (value * 100).round() : 0;

  Future<String> fetchAdminFirstName() async {
    final user = _client.auth.currentUser;
    if (user == null) throw const AppSessionExpiredException();
    final res = await _client
        .from('profiles')
        .select('name')
        .eq('id', user.id)
        .maybeSingle()
        .timeout(_timeout);
    if (res == null) throw const AppPermissionDeniedException();
    final name = res['name']?.toString().trim() ?? '';
    return name.isEmpty ? 'Admin' : name.split(_whitespacePattern).first;
  }

  Future<({int occupiedBeds, int totalBeds})> fetchOccupancy() async {
    Future<int> readOccupied() async {
      try {
        final row = await _client
            .from('occupancy_summary')
            .select('occupied_beds')
            .maybeSingle()
            .timeout(_timeout);
        return math.max(0, _asInt(row?['occupied_beds']));
      } on PostgrestException catch (error) {
        if (!_isMissingSchemaObject(error)) rethrow;
        return _client
            .from('profiles')
            .count(CountOption.exact)
            .inFilter('role', ['student', 'professional'])
            .not('room_no', 'is', null)
            .neq('room_no', '')
            .timeout(_timeout);
      }
    }

    Future<int> readTotalBeds() async {
      try {
        return await _client
            .from('beds')
            .count(CountOption.exact)
            .timeout(_timeout);
      } on PostgrestException catch (error) {
        if (!_isMissingSchemaObject(error)) rethrow;
        return 0;
      }
    }

    final results = await Future.wait<int>([readOccupied(), readTotalBeds()]);
    return (occupiedBeds: results[0], totalBeds: results[1]);
  }

  Future<({int diners, int optedOut})> fetchDiners() async {
    try {
      final row = await _client
          .from('today_diner_summary')
          .select('total_residents, opted_out')
          .maybeSingle()
          .timeout(_timeout);
      final total = math.max(0, _asInt(row?['total_residents']));
      final optedOut = math.max(0, _asInt(row?['opted_out'])).clamp(0, total);
      final diners = (total - optedOut).clamp(0, total);
      return (diners: diners, optedOut: optedOut);
    } on PostgrestException catch (error) {
      if (!_isMissingSchemaObject(error)) rethrow;
      final todayStr = _isoDateFormat.format(TimeService.now());
      final results = await Future.wait<Object>([
        _client.from('profiles').count(CountOption.exact).inFilter('role', [
          'student',
          'professional',
        ]),
        _client
            .from('mess_opt_ins')
            .select('resident_id')
            .eq('opt_in_date', todayStr)
            .limit(1000),
      ]).timeout(_timeout);
      final totalResidents = math.max(0, results[0] as int);
      final optInsRes = results[1] as List;
      final dinerIds = <String>{};
      for (final row in optInsRes) {
        final id = (row as Map)['resident_id']?.toString();
        if (id != null && id.isNotEmpty) dinerIds.add(id);
      }
      final dinersCount = dinerIds.length;
      final optedOutCount = totalResidents > dinersCount
          ? totalResidents - dinersCount
          : 0;
      return (diners: dinersCount, optedOut: optedOutCount);
    }
  }

  Future<int> fetchPendingOutpasses() => _client
      .from('outpasses')
      .count(CountOption.exact)
      .ilike('status', 'pending')
      .gt('return_time', TimeService.nowUtc().toIso8601String())
      .timeout(_timeout);

  Future<({num collected, num pending})> fetchCollections() async {
    try {
      final row = await _client
          .from('current_month_rent_summary')
          .select('collected_amount, pending_amount')
          .maybeSingle()
          .timeout(_timeout);
      final collected = math.max<num>(0, _asNum(row?['collected_amount']));
      final pending = math.max<num>(0, _asNum(row?['pending_amount']));
      return (collected: collected, pending: pending);
    } on PostgrestException catch (error) {
      if (!_isMissingSchemaObject(error)) rethrow;
      final currentMonthStr = _monthYearFormat.format(TimeService.now());
      final res = await _client
          .from('rent_ledger')
          .select('amount_due, amount_paid, status')
          .eq('month_year', currentMonthStr)
          .limit(1000)
          .timeout(_timeout);
      var collectedPaise = 0;
      var pendingPaise = 0;
      for (final row in res) {
        final status = (row['status']?.toString() ?? '').trim().toLowerCase();
        final duePaise = math.max(0, _toPaise(_asNum(row['amount_due'])));
        final paidPaise = math.max(0, _toPaise(_asNum(row['amount_paid'])));
        final isPaid = status == 'paid' || paidPaise >= duePaise;
        if (isPaid) {
          collectedPaise += math.max(paidPaise, duePaise);
        } else {
          collectedPaise += paidPaise;
          pendingPaise += math.max(duePaise - paidPaise, 0);
        }
      }
      return (collected: collectedPaise / 100, pending: pendingPaise / 100);
    }
  }

  Future<int> fetchPendingApprovals() async {
    try {
      return await _client
          .from('profiles')
          .count(CountOption.exact)
          .inFilter('role', ['student', 'professional'])
          .eq('is_approved', false)
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      if (error.code == '42703') return 0;
      if (error.code == '400') {
        // PostgREST HEAD responses carry no body so column errors arrive as 400.
        try {
          await _client
              .from('profiles')
              .select('id')
              .inFilter('role', ['student', 'professional'])
              .eq('is_approved', false)
              .limit(1)
              .timeout(_timeout);
        } on PostgrestException catch (probeError) {
          if (probeError.code == '42703') return 0;
        }
      }
      rethrow;
    }
  }
}
