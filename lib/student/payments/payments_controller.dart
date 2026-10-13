import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/admin_actions_bus.dart';
import '../../shared/app_failure.dart';
import '../../shared/load_state.dart';
import 'payments_models.dart';
import 'payments_repository.dart';

/// Owns payments data, realtime subscriptions and refresh scheduling.
///
/// * One realtime channel (two postgres_changes bindings) instead of three.
/// * `admin_actions` is consumed through [AdminActionsBus] — never joined or
///   left directly, so this screen can't kill the dashboard's subscription.
/// * Bursts of events (an admin batch-marking invoices fires N row events plus
///   a broadcast) are debounced into a single fetch, and a fetch requested
///   while one is in flight is coalesced into exactly one follow-up.
/// * Fetch errors never masquerade as "₹0 due / Account in Good Standing".
class PaymentsController extends ChangeNotifier {
  PaymentsController({SupabaseClient? client, AdminActionsBus? bus})
    : _client = client ?? Supabase.instance.client,
      _bus = bus ?? AdminActionsBus.instance {
    _repository = PaymentsRepository(_client);
    loadState.addListener(_notifyStateChanged);
  }

  static const Duration _debounce = Duration(milliseconds: 400);

  final SupabaseClient _client;
  final AdminActionsBus _bus;
  late final PaymentsRepository _repository;
  final loadState = LoadStateController();

  void _notifyStateChanged() {
    if (!_disposed) notifyListeners();
  }

  PaymentsSnapshot? _data;
  String? _userId;

  RealtimeChannel? _channel;
  StreamSubscription<AdminAction>? _adminSub;
  Timer? _debounceTimer;
  Future<void>? _inFlight;
  bool _refetchQueued = false;
  bool _resyncOnJoin = true;
  bool _disposed = false;

  /// Last successfully loaded data (kept on screen if a later refresh fails).
  PaymentsSnapshot? get data => _data;

  void start() {
    if (_disposed || _userId != null) return;
    final user = _client.auth.currentUser;
    if (user == null) {
      loadState.fail(const AppSessionExpiredException());
      return;
    }
    _userId = user.id;
    refresh();
    _subscribe(user.id);
  }

  void _subscribe(String uid) {
    _channel = _client
        .channel('student_payments_$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'resident_id',
            value: uid,
          ),
          callback: (_) => requestRefresh(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: uid,
          ),
          callback: (_) => requestRefresh(),
        )
        .subscribe((status, _) {
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              // Events emitted while we were disconnected are lost; re-sync.
              if (_resyncOnJoin) {
                _resyncOnJoin = false;
                requestRefresh();
              }
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              _resyncOnJoin = true;
          }
        });

    // Filtered postgres_changes don't deliver DELETE events, so the admin
    // broadcast is still needed to catch deleted / regenerated invoices.
    _adminSub = _bus
        .on('rent_updated')
        .where((action) => action.targets(uid))
        .listen((_) => requestRefresh());
  }

  /// Debounced refresh for realtime / lifecycle triggers.
  void requestRefresh() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, refresh);
  }

  /// Immediate refresh (pull-to-refresh, retry). Concurrent calls share one
  /// in-flight request plus at most one follow-up.
  Future<void> refresh() {
    if (_disposed || _userId == null) return Future.value();
    _debounceTimer?.cancel();
    final inFlight = _inFlight;
    if (inFlight != null) {
      _refetchQueued = true;
      return inFlight;
    }
    return _inFlight = _run(_userId!);
  }

  Future<void> _run(String uid) async {
    try {
      do {
        _refetchQueued = false;
        loadState.begin();
        try {
          final snapshot = await _repository.fetch(uid);
          if (_disposed) return;
          if (_client.auth.currentUser?.id != uid) {
            _data = null;
            loadState.fail(const AppSessionExpiredException());
            return;
          }
          _data = snapshot;
          loadState.succeed();
        } catch (error) {
          if (kDebugMode) {
            debugPrint('[payments] fetch failed (${error.runtimeType}).');
          }
          if (_disposed) return;
          _clearUnavailableData(error);
          loadState.fail(error);
        }
      } while (_refetchQueued && !_disposed);
    } catch (e) {
      if (kDebugMode) debugPrint('[payments] fetch failed (${e.runtimeType}).');
      if (_disposed) return;
      _clearUnavailableData(e);
      loadState.fail(e);
    } finally {
      _inFlight = null;
    }
  }

  void _clearUnavailableData(Object error) {
    final kind = AppFailure.from(error).kind;
    if (!loadState.hasLoaded ||
        kind == FailureKind.sessionExpired ||
        kind == FailureKind.permission) {
      _data = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    loadState.removeListener(_notifyStateChanged);
    loadState.dispose();
    _debounceTimer?.cancel();
    _adminSub?.cancel();
    final channel = _channel;
    _channel = null;
    if (channel != null) _client.removeChannel(channel);
    super.dispose();
  }
}
