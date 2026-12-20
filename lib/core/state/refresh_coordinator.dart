import 'dart:async';

import 'package:flutter/widgets.dart';

import '../network/app_connectivity.dart';
import '../network/app_error_handler.dart';
import 'tab_activity_scope.dart';

/// Serializes refreshes and merges a burst into at most one queued follow-up.
class RefreshCoordinator with WidgetsBindingObserver {
  RefreshCoordinator(
    this._load, {
    this.delay = const Duration(milliseconds: 300),
    this.onConnectivityRecovered,
  });

  static final Set<Future<void> Function()> _connectivityRecoveryListeners = {};

  /// Registers a callback invoked when connectivity transitions offline -> available.
  static void registerConnectivityRecoveryListener(
    Future<void> Function() listener,
  ) {
    _connectivityRecoveryListeners.add(listener);
  }

  /// Removes a previously registered connectivity recovery listener.
  static void unregisterConnectivityRecoveryListener(
    Future<void> Function() listener,
  ) {
    _connectivityRecoveryListeners.remove(listener);
  }

  final Future<void> Function() _load;
  final Duration delay;
  final Future<void> Function()? onConnectivityRecovered;
  Future<void>? _inFlight;
  Timer? _timer;
  bool _queued = false;
  bool _disposed = false;
  bool _active = true;
  bool _foreground = true;
  bool _observing = false;
  bool _dirty = false;
  bool _automaticReady = false;
  NetworkAvailability? _availability;

  bool get _canSchedule =>
      _active && _foreground && _availability != NetworkAvailability.offline;

  /// Call from State.didChangeDependencies. Explicit [refresh] calls still run
  /// immediately, including mutation reconciliation; only automatic work waits.
  void bindTo(BuildContext context) {
    if (_disposed) return;
    if (!_observing) {
      _observing = true;
      final binding = WidgetsBinding.instance;
      _foreground =
          binding.lifecycleState == null ||
          binding.lifecycleState == AppLifecycleState.resumed;
      binding.addObserver(this);
    }
    final previous = _availability;
    _availability = AppConnectivityScope.maybeOf(context)?.availability;
    if (previous == NetworkAvailability.offline &&
        _availability == NetworkAvailability.available) {
      _dirty = true;
      _notifyConnectivityRecovered();
    }
    setActive(TabActivityScope.isActiveOf(context));
  }

  void _notifyConnectivityRecovered() {
    final instanceCallback = onConnectivityRecovered;
    if (instanceCallback != null) {
      unawaited(
        instanceCallback().catchError((Object error, StackTrace stack) {
          reportAppError(
            error,
            source: 'Connectivity recovery callback',
            stackTrace: stack,
          );
        }),
      );
    }
    for (final listener in List<Future<void> Function()>.of(
      _connectivityRecoveryListeners,
    )) {
      unawaited(
        listener().catchError((Object error, StackTrace stack) {
          reportAppError(
            error,
            source: 'Connectivity recovery listener',
            stackTrace: stack,
          );
        }),
      );
    }
  }

  void setActive(bool active) {
    if (_disposed) return;
    _active = active;
    if (!_canSchedule) {
      _timer?.cancel();
      _timer = null;
    } else if (_dirty && !(_timer?.isActive ?? false)) {
      schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    // Events can be lost while suspended. Mark dirty on background/suspension
    // transitions so the next resumed frame reconciles without triggering
    // redundant full refetches on brief inactive interruptions.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _dirty = true;
    }
    setActive(_active);
  }

  void schedule() {
    if (_disposed) return;
    _dirty = true;
    _automaticReady = false;
    _timer?.cancel();
    _timer = null;
    if (!_canSchedule) return;
    _timer = Timer(delay, () {
      _timer = null;
      if (_disposed || !_canSchedule || !_dirty) return;
      _automaticReady = true;
      if (_inFlight != null) return; // The current drain consumes dirty work.
      refresh().catchError((Object error, StackTrace stack) {
        reportAppError(error, source: 'Scheduled refresh');
      });
    });
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    _timer?.cancel();
    _timer = null;
    if (_inFlight != null) {
      _queued = true;
      return _inFlight!;
    }
    final completion = Completer<void>();
    _inFlight = completion.future;
    _drain(completion);
    return completion.future;
  }

  Future<void> _drain(Completer<void> completion) async {
    Object? lastError;
    StackTrace? lastStack;
    do {
      _queued = false;
      _dirty = false;
      _automaticReady = false;
      try {
        await _load();
        lastError = null;
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
      }
    } while (!_disposed &&
        (_queued || (_dirty && _canSchedule && _automaticReady)));
    _inFlight = null;
    if (lastError != null && !_disposed) {
      completion.completeError(lastError, lastStack);
    } else {
      completion.complete();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
  }
}
