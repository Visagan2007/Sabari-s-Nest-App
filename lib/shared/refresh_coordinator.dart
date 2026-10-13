import 'dart:async';

import 'app_error_handler.dart';

/// Serializes refreshes and merges a burst into at most one queued follow-up.
class RefreshCoordinator {
  RefreshCoordinator(
    this._load, {
    this.delay = const Duration(milliseconds: 300),
  });

  final Future<void> Function() _load;
  final Duration delay;
  Future<void>? _inFlight;
  Timer? _timer;
  bool _queued = false;
  bool _disposed = false;

  void schedule() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(delay, () {
      refresh().catchError((Object error, StackTrace stack) {
        reportAppError(error, source: 'Scheduled refresh');
      });
    });
  }

  Future<void> refresh() {
    if (_disposed) return Future.value();
    _timer?.cancel();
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
      try {
        await _load();
        lastError = null;
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
      }
    } while (_queued && !_disposed);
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
  }
}
