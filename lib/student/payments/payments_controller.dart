import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/state/admin_actions_bus.dart';
import '../../core/network/app_connectivity.dart';
import '../../core/network/app_failure.dart';
import '../../core/state/load_state.dart';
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
  bool _active = true;
  bool _foreground = true;
  bool _dirty = false;
  bool _automaticReady = false;
  bool _forceNextFetch = false;
  NetworkAvailability? _networkAvailability;

  bool get _canSchedule =>
      _active &&
      _foreground &&
      _networkAvailability != NetworkAvailability.offline;

  /// Last successfully loaded data (kept on screen if a later refresh fails).
  PaymentsSnapshot? get data =>
      _client.auth.currentUser?.id == _userId ? _data : null;

  bool get hasVerifiedBalance =>
      data != null && loadState.hasLoaded && !loadState.isStale;

  void setActive(bool active) {
    _active = active;
    _schedulePendingRefresh();
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    // A resumed tab may have missed realtime events (including UPI handoff).
    if (foreground) requestRefresh();
    _schedulePendingRefresh();
  }

  void setNetworkAvailability(NetworkAvailability? availability) {
    final previous = _networkAvailability;
    if (previous == availability) return;
    _networkAvailability = availability;
    if (previous == NetworkAvailability.offline &&
        availability == NetworkAvailability.available) {
      requestRefresh();
    } else {
      _schedulePendingRefresh();
    }
  }

  void _schedulePendingRefresh() {
    _debounceTimer?.cancel();
    _automaticReady = false;
    if (_disposed || !_canSchedule || !_dirty) return;
    _debounceTimer = Timer(_debounce, () {
      if (_disposed || !_canSchedule || !_dirty) return;
      _automaticReady = true;
      if (_inFlight != null) return;
      refresh();
    });
  }

  void start() {
    if (_disposed || _userId != null) return;
    final user = _client.auth.currentUser;
    if (user == null) {
      loadState.fail(const AppSessionExpiredException());
      return;
    }
    _userId = user.id;
    refresh(force: false);
    unawaited(_restorePayments(user.id));
    _subscribe(user.id);
  }

  Future<void> _restorePayments(String uid) async {
    final saved = await _repository.readCached(uid);
    if (_disposed ||
        saved == null ||
        _client.auth.currentUser?.id != uid ||
        loadState.hasLoaded) {
      return;
    }
    final error = loadState.error;
    if (error != null) {
      final kind = AppFailure.from(error).kind;
      if (kind == FailureKind.sessionExpired ||
          kind == FailureKind.permission) {
        return;
      }
    }
    _data = saved;
    loadState.seedCached();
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
    final uid = _userId;
    if (uid != null) _repository.invalidate(uid);
    _dirty = true;
    _schedulePendingRefresh();
  }

  /// Immediate refresh (pull-to-refresh, retry). Concurrent calls share one
  /// in-flight request plus at most one follow-up.
  Future<void> refresh({bool force = true}) {
    if (_disposed || _userId == null) return Future.value();
    _forceNextFetch = _forceNextFetch || force;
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
        _dirty = false;
        _automaticReady = false;
        final force = _forceNextFetch;
        _forceNextFetch = false;
        loadState.begin();
        try {
          final snapshot = await _repository.fetch(uid, force: force);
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
      } while (!_disposed &&
          (_refetchQueued || (_dirty && _canSchedule && _automaticReady)));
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
