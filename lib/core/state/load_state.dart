import 'dart:async';

import 'package:flutter/foundation.dart';

import '../network/app_failure.dart';

enum LoadPhase { loading, ready, empty, failed }

/// Tracks a read independently of the screen's in-memory data snapshot.
/// Failures preserve the last successful snapshot, except revoked access.
class LoadStateController extends ChangeNotifier {
  LoadStateController({
    this.slowAfter = const Duration(seconds: 4),
    this.staleAfter = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration slowAfter;
  final Duration staleAfter;
  final DateTime Function() _clock;
  LoadPhase _phase = LoadPhase.loading;
  bool _hasLoaded = false;
  bool _hasCachedSnapshot = false;
  bool _wasEmpty = false;
  bool _slow = false;
  bool _stale = false;
  bool _disposed = false;
  Object? _error;
  DateTime? _lastUpdated;
  Timer? _slowTimer;
  Timer? _staleTimer;

  LoadPhase get phase => _phase;
  bool get hasLoaded => _hasLoaded;
  bool get hasCachedSnapshot => _hasCachedSnapshot;
  bool get wasEmpty => _hasLoaded && _wasEmpty;
  bool get isLoading => _phase == LoadPhase.loading;
  bool get isRefreshing => isLoading && hasLoaded;
  bool get isSlow => isLoading && _slow;
  bool get isStale =>
      _hasLoaded &&
      (_stale ||
          (_lastUpdated != null &&
              _clock().difference(_lastUpdated!) >= staleAfter));
  Object? get error => _error;
  DateTime? get lastUpdated => _lastUpdated;

  void begin() {
    if (_disposed) return;
    _slowTimer?.cancel();
    _slowTimer = null;
    _phase = LoadPhase.loading;
    _slow = false;
    _error = null;
    _slowTimer = Timer(slowAfter, () {
      _slowTimer = null;
      if (_disposed || !isLoading) return;
      _slow = true;
      notifyListeners();
    });
    notifyListeners();
  }

  void succeed({bool empty = false}) {
    if (_disposed) return;
    _slowTimer?.cancel();
    _slowTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _phase = empty ? LoadPhase.empty : LoadPhase.ready;
    _hasLoaded = true;
    _hasCachedSnapshot = false;
    _wasEmpty = empty;
    _slow = false;
    _stale = false;
    _error = null;
    _lastUpdated = _clock();
    _staleTimer = Timer(staleAfter, () {
      _staleTimer = null;
      if (_disposed || !_hasLoaded) return;
      _stale = true;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Use only when a real successful snapshot was supplied by a parent.
  void seed({bool empty = false}) => succeed(empty: empty);

  /// Displays a saved snapshot while preserving the current refresh outcome.
  void seedCached({bool empty = false}) {
    if (_disposed || _hasLoaded) return;
    if (_error case final error?) {
      final kind = AppFailure.from(error).kind;
      if (kind == FailureKind.sessionExpired ||
          kind == FailureKind.permission) {
        return;
      }
    }
    _hasLoaded = true;
    _hasCachedSnapshot = true;
    _wasEmpty = empty;
    _stale = true;
    notifyListeners();
  }

  void fail(Object error) {
    if (_disposed) return;
    _slowTimer?.cancel();
    _slowTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _phase = LoadPhase.failed;
    _slow = false;
    _error = error;
    final kind = AppFailure.from(error).kind;
    if (kind == FailureKind.sessionExpired || kind == FailureKind.permission) {
      _hasLoaded = false;
      _hasCachedSnapshot = false;
      _wasEmpty = false;
      _lastUpdated = null;
    }
    _stale = _hasLoaded;
    notifyListeners();
  }

  /// Drops a snapshot when the account/query changes; never reuse another
  /// resident's data or label yesterday's report as today's data.
  void reset() {
    if (_disposed) return;
    _slowTimer?.cancel();
    _slowTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _hasLoaded = false;
    _hasCachedSnapshot = false;
    _wasEmpty = false;
    _lastUpdated = null;
    _stale = false;
    _error = null;
    begin();
  }

  @override
  void dispose() {
    _disposed = true;
    _slowTimer?.cancel();
    _slowTimer = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    super.dispose();
  }
}
