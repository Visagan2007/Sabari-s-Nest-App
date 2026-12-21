import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/app_error_handler.dart';
import '../network/app_failure.dart';
import 'meal_cutoff.dart';
import 'offline_sync_service.dart';
import 'time_service.dart';

/// Replays queued offline mutations from `sync_outbox` idempotently.
class HostelOutboxProcessor {
  HostelOutboxProcessor({
    SupabaseClient? client,
    this._clientResolver,
    DateTime Function()? now,
    this._requestTimeout = const Duration(seconds: 15),
  }) : _clientOverride = client,
       _now = now ?? TimeService.now;

  static const opMessOptInSet = 'mess_opt_in_set';
  static const opGatePassComplete = 'gate_pass_complete';

  static final RegExp _isoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static const Set<String> _validMeals = {'breakfast', 'lunch', 'dinner'};
  static const Set<String> _permanentPostgrestCodes = {
    '401',
    '403',
    '42501',
    'PGRST301',
    'PGRST302',
    'PGRST303',
    '23503',
    '23505',
    '23502',
    '23514',
    '22P02',
    '42703',
    '42P01',
    'PGRST116',
    'PGRST204',
    'PGRST205',
  };

  final SupabaseClient? _clientOverride;
  final SupabaseClient? Function()? _clientResolver;
  final DateTime Function() _now;
  final Duration _requestTimeout;

  SupabaseClient? _resolveClient() {
    if (_clientOverride != null) return _clientOverride;
    if (_clientResolver != null) return _clientResolver();
    try {
      if (!Supabase.instance.isInitialized) return null;
      return Supabase.instance.client;
    } on AssertionError {
      return null;
    }
  }

  /// Processes a single pending outbox [mutation].
  ///
  /// Returns `true` when the mutation succeeded, was safely discarded due to
  /// expiry/account mismatch, or failed permanently so the outbox deletes it.
  /// Returns `false` on transient failures so the outbox retains it for retry.
  Future<bool> processMutation(PendingSyncMutation mutation) {
    final payload = mutation.tryDecodePayload();
    if (payload == null) {
      reportAppError(
        const FormatException('Malformed sync_outbox mutation payload'),
        source: 'Outbox processor (${mutation.opType})',
      );
      return Future<bool>.value(true);
    }

    return switch (mutation.opType) {
      opMessOptInSet => _processMessOptInSet(payload),
      opGatePassComplete => _processGatePassComplete(payload),
      _ => _dropUnknownOp(mutation.opType),
    };
  }

  Future<bool> _dropUnknownOp(String opType) async {
    reportAppError(
      FormatException('Unknown outbox op_type: $opType'),
      source: 'Outbox processor',
    );
    return true;
  }

  static DateTime? _parseCalendarDate(String raw) {
    final match = _isoDatePattern.firstMatch(raw);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  Future<bool> _processMessOptInSet(Map<String, dynamic> payload) async {
    final residentId = payload['resident_id'];
    final optInDateRaw = payload['opt_in_date'];
    final mealType = payload['meal_type'];
    final attending = payload['attending'];

    if (residentId is! String ||
        residentId.trim().isEmpty ||
        optInDateRaw is! String ||
        mealType is! String ||
        !_validMeals.contains(mealType) ||
        attending is! bool) {
      reportAppError(
        const FormatException('Invalid mess_opt_in_set payload'),
        source: 'Outbox mess replay',
      );
      return true;
    }

    final mealDate = _parseCalendarDate(optInDateRaw);
    if (mealDate == null) {
      reportAppError(
        const FormatException('Invalid opt_in_date in mess_opt_in_set'),
        source: 'Outbox mess replay',
      );
      return true;
    }

    if (hasMealCutoffPassed(mealType, mealDate, _now())) {
      return true;
    }

    final client = _resolveClient();
    final currentUserId = client?.auth.currentUser?.id;
    if (client == null ||
        currentUserId == null ||
        currentUserId != residentId) {
      return true;
    }

    try {
      if (attending) {
        await client
            .from('mess_opt_ins')
            .upsert(
              {
                'resident_id': residentId,
                'opt_in_date': optInDateRaw,
                'meal_type': mealType,
              },
              onConflict: 'resident_id,opt_in_date,meal_type',
              ignoreDuplicates: true,
            )
            .timeout(_requestTimeout);
      } else {
        await client
            .from('mess_opt_ins')
            .delete()
            .match({
              'resident_id': residentId,
              'opt_in_date': optInDateRaw,
              'meal_type': mealType,
            })
            .timeout(_requestTimeout);
      }
      return true;
    } catch (error, stack) {
      return _handleMutationError(error, stack, source: 'Outbox mess replay');
    }
  }

  Future<bool> _processGatePassComplete(Map<String, dynamic> payload) async {
    final rawPassId = payload['pass_id'];
    if (rawPassId is! String || rawPassId.trim().isEmpty) {
      reportAppError(
        const FormatException('Invalid gate_pass_complete payload'),
        source: 'Outbox gate check-in replay',
      );
      return true;
    }
    final passId = rawPassId.trim();

    final client = _resolveClient();
    final currentUserId = client?.auth.currentUser?.id;
    if (client == null || currentUserId == null) {
      return true;
    }

    final rawWardenId = payload['warden_id'];
    if (rawWardenId != null &&
        (rawWardenId is! String || rawWardenId != currentUserId)) {
      return true;
    }

    try {
      await client
          .from('outpasses')
          .update({'status': 'completed'})
          .eq('id', passId)
          .inFilter('status', ['approved', 'Approved'])
          .timeout(_requestTimeout);
      return true;
    } catch (error, stack) {
      return _handleMutationError(
        error,
        stack,
        source: 'Outbox gate check-in replay',
      );
    }
  }

  bool _handleMutationError(
    Object error,
    StackTrace stack, {
    required String source,
  }) {
    reportAppError(error, source: source, stackTrace: stack);
    return _isPermanentError(error);
  }

  bool _isPermanentError(Object error) {
    if (error is AccountVerificationRequiredException ||
        error is TimeoutException ||
        error is AccountRequestTimeoutException ||
        error is http.ClientException ||
        error is AuthRetryableFetchException) {
      return false;
    }
    if (error is PostgrestException) {
      final code = error.code?.trim();
      if (code != null && _permanentPostgrestCodes.contains(code)) {
        return true;
      }
      final status = int.tryParse(code ?? '');
      if (status != null &&
          status >= 400 &&
          status <= 499 &&
          status != 408 &&
          status != 429) {
        return true;
      }
      return false;
    }
    if (error is AuthException) {
      if (error.statusCode == '401' || error.statusCode == '403') {
        return true;
      }
    }
    if (error is AppSessionExpiredException ||
        error is AppPermissionDeniedException ||
        error is FormatException) {
      return true;
    }
    final failure = AppFailure.from(error);
    if (failure.isConnectionFailure || failure.kind == FailureKind.server) {
      return false;
    }
    return failure.requiresSignIn ||
        failure.kind == FailureKind.permission ||
        failure.kind == FailureKind.validation ||
        failure.kind == FailureKind.conflict;
  }
}
