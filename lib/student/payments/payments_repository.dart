import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'payments_models.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/network/app_failure.dart';
import '../../core/services/student_read_cache.dart';

typedef _PaymentAccount = ({String id, String? scope});

/// Data access for the student payments screen.
///
/// Prefers the server-side `get_my_payment_summary()` RPC (one round trip,
/// totals computed in Postgres). If that function hasn't been deployed yet it
/// transparently falls back to parallel table reads, so this file is safe to
/// ship before the migration.
class PaymentsRepository {
  factory PaymentsRepository(SupabaseClient client) =>
      _instances[client] ??= PaymentsRepository._(client);

  PaymentsRepository._(this._client) {
    _syncAccount();
    // This repository is shared for the lifetime of this client. Its auth
    // stream closes with the client; no individual screen owns this listener.
    _client.auth.onAuthStateChange.listen(
      (_) => _syncAccount(),
      onError: (Object error) =>
          reportAppError(error, source: 'Payments auth events'),
    );
  }

  static final _instances = Expando<PaymentsRepository>();
  static const _cacheLifetime = Duration(seconds: 5);
  static const _cacheKey = 'payments';

  final SupabaseClient _client;
  _PaymentAccount? _account;
  PaymentsSnapshot? _cached;
  final Stopwatch _cacheWatch = Stopwatch();
  Future<PaymentsSnapshot>? _inFlight;
  int? _inFlightGeneration;
  int _generation = 0;
  int _accountGeneration = 0;

  static const String _rpcName = 'get_my_payment_summary';

  /// Remembered for the app session so we don't probe a missing RPC on every
  /// refresh.
  bool _rpcMissing = false;

  _PaymentAccount? _syncAccount() {
    // GoTrue replays historical auth events to new listeners. Treat them as
    // change signals and compare against the current session identity.
    final session = _client.auth.currentSession;
    final scope = StudentReadCache.scopeFor(session);
    final account = session == null
        ? null
        : (id: session.user.id, scope: scope);
    if (_account == account) return account;
    _account = account;
    _cached = null;
    _cacheWatch
      ..stop()
      ..reset();
    _inFlight = null;
    _inFlightGeneration = null;
    _generation++;
    _accountGeneration++;
    return account;
  }

  /// Invalidation is shared by Home and Payments. An older in-flight response
  /// may still be displayed by its caller, but cannot repopulate this cache.
  void invalidate(String userId) {
    if (_syncAccount()?.id != userId) return;
    _cached = null;
    _cacheWatch
      ..stop()
      ..reset();
    _generation++;
  }

  /// Saved display data. Call [fetch] separately to confirm the latest balance.
  Future<PaymentsSnapshot?> readCached(String userId) async {
    final account = _syncAccount();
    final scope = account?.scope;
    if (scope == null || account?.id != userId) return null;
    final accountGeneration = _accountGeneration;
    final snapshot = await StudentReadCache.instance.read(
      scope,
      _cacheKey,
      (json) => PaymentsSnapshot.fromSummaryJson(
        Map<String, dynamic>.from(json as Map),
      ),
    );
    _syncAccount();
    return accountGeneration == _accountGeneration ? snapshot : null;
  }

  Future<PaymentsSnapshot> fetch(String userId, {bool force = false}) {
    final account = _syncAccount();
    if (account == null || account.id != userId) {
      return Future.error(const AppSessionExpiredException());
    }
    if (force) {
      _cached = null;
      _cacheWatch
        ..stop()
        ..reset();
      _generation++;
    }
    final inFlight = _inFlight;
    // Reconciliation after a mutation or forced refresh must not join an older
    // generation that another screen was already reading.
    if (inFlight != null && _inFlightGeneration == _generation) {
      return inFlight;
    }
    final cached = _cached;
    if (!force &&
        cached != null &&
        _cacheWatch.isRunning &&
        _cacheWatch.elapsed < _cacheLifetime) {
      return Future.value(cached);
    }
    final generation = _generation;
    final accountGeneration = _accountGeneration;
    final scope = account.scope;
    late final Future<PaymentsSnapshot> request;
    request = _fetch(userId)
        .timeout(StudentReadCache.requestTimeout)
        .then((summary) {
          _syncAccount();
          if (accountGeneration != _accountGeneration) {
            throw const AppSessionExpiredException();
          }
          final snapshot = PaymentsSnapshot.fromSummaryJson(summary);
          if (generation == _generation) {
            _cached = snapshot;
            _cacheWatch
              ..reset()
              ..start();
            if (scope != null) {
              unawaited(
                StudentReadCache.instance.write(
                  scope,
                  _cacheKey,
                  _cacheJson(summary),
                ),
              );
            }
          }
          return snapshot;
        })
        .catchError((Object error, StackTrace stack) {
          _syncAccount();
          final kind = AppFailure.from(error).kind;
          if (scope != null &&
              generation == _generation &&
              (kind == FailureKind.permission ||
                  kind == FailureKind.sessionExpired)) {
            unawaited(StudentReadCache.instance.remove(scope, _cacheKey));
          }
          Error.throwWithStackTrace(error, stack);
        })
        .whenComplete(() {
          if (identical(_inFlight, request)) _inFlight = null;
        });
    _inFlightGeneration = generation;
    return _inFlight = request;
  }

  Future<Map<String, dynamic>> _fetch(String userId) async {
    if (!_rpcMissing) {
      try {
        final res = await _client.rpc(_rpcName);
        if (res is Map) {
          return Map<String, dynamic>.from(res);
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

  Future<Map<String, dynamic>> _fetchDirect(String userId) async {
    // `select()` (= `*`) on purpose: it picks up the optional `room_rent` /
    // `mess_charges` itemisation columns once they exist, without breaking
    // on databases that don't have them yet. Rows are per-resident and tiny.
    final Future<List<Map<String, dynamic>>> ledgerFuture = _client
        .from('rent_ledger')
        .select()
        .eq('resident_id', userId)
        .order('created_at', ascending: false)
        .limit(100)
        .retry(enabled: false);

    final Future<Map<String, dynamic>?> profileFuture = _client
        .from('profiles')
        .select('name, room_no, bed_no, deposit_paid, security_deposit')
        .eq('id', userId)
        .maybeSingle()
        .retry(enabled: false);

    final results = await Future.wait<Object?>([
      ledgerFuture,
      profileFuture,
    ], eagerError: true);
    final profile = results[1] as Map<String, dynamic>?;
    if (profile == null) {
      throw const PostgrestException(
        message: 'Resident profile not found',
        code: '42501',
      );
    }
    return {'invoices': results[0], 'profile': profile};
  }

  /// Persist only the fields displayed by the payment models, even when the
  /// fallback ledger query returns additional columns.
  static Map<String, dynamic> _cacheJson(Map<String, dynamic> summary) {
    const invoiceFields = [
      'id',
      'status',
      'amount_due',
      'amount_paid',
      'month_year',
      'due_date',
      'created_at',
      'room_rent',
      'mess_charges',
    ];
    const profileFields = [
      'name',
      'room_no',
      'bed_no',
      'deposit_paid',
      'security_deposit',
    ];
    final profile = summary['profile'] as Map?;
    return {
      'invoices': [
        for (final invoice in (summary['invoices'] as List).cast<Map>())
          {for (final key in invoiceFields) key: invoice[key]},
      ],
      'profile': profile == null
          ? null
          : {for (final key in profileFields) key: profile[key]},
      'total_due': summary['total_due'],
      'total_paid': summary['total_paid'],
    };
  }
}
