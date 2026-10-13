import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import '../core/motion.dart';

import 'app_error_handler.dart';

enum NetworkAvailability { unknown, available, offline }

/// Observes network interfaces, not Internet reachability or server health.
class AppConnectivity extends ChangeNotifier {
  AppConnectivity({
    Future<List<ConnectivityResult>> Function()? check,
    Stream<List<ConnectivityResult>>? changes,
  }) : _check = check ?? Connectivity().checkConnectivity,
       _changes = changes ?? Connectivity().onConnectivityChanged;

  final Future<List<ConnectivityResult>> Function() _check;
  final Stream<List<ConnectivityResult>> _changes;
  NetworkAvailability _availability = NetworkAvailability.unknown;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Future<void>? _inFlight;
  int _revision = 0;
  bool _disposed = false;
  bool _started = false;

  NetworkAvailability get availability => _availability;
  bool get isOffline => availability == NetworkAvailability.offline;

  void start() {
    if (_disposed || _started) return;
    _started = true;
    _subscription = _changes.listen(
      (types) {
        _revision++;
        _apply(types);
      },
      onError: (Object error, StackTrace stack) {
        _revision++;
        _apply([]);
        reportAppError(error, source: 'Connectivity observation');
      },
    );
    unawaited(recheck());
  }

  Future<void> recheck() {
    if (_disposed) return Future<void>.value();
    return _inFlight ??= _read().whenComplete(() => _inFlight = null);
  }

  Future<void> _read() async {
    final revision = _revision;
    try {
      final types = await _check().timeout(const Duration(seconds: 5));
      if (!_disposed && revision == _revision) _apply(types);
    } catch (error) {
      // A missing plugin/failed observation is unknown, never proof of offline.
      if (!_disposed && revision == _revision) _apply([]);
      reportAppError(error, source: 'Connectivity check');
    }
  }

  void _apply(List<ConnectivityResult> types) {
    if (_disposed) return;
    final next = types.isEmpty
        ? NetworkAvailability.unknown
        : types.any((type) => type != ConnectivityResult.none)
        ? NetworkAvailability.available
        : NetworkAvailability.offline;
    if (_availability == next) return;
    _availability = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

class AppConnectivityScope extends InheritedNotifier<AppConnectivity> {
  const AppConnectivityScope({
    super.key,
    required AppConnectivity connectivity,
    required super.child,
  }) : super(notifier: connectivity);

  static AppConnectivity? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AppConnectivityScope>()
      ?.notifier;
}

class ConnectivityStatusHost extends StatefulWidget {
  const ConnectivityStatusHost({
    super.key,
    required this.child,
    this.connectivity,
  });

  final Widget child;
  final AppConnectivity? connectivity;

  @override
  State<ConnectivityStatusHost> createState() => _ConnectivityStatusHostState();
}

class _ConnectivityStatusHostState extends State<ConnectivityStatusHost>
    with WidgetsBindingObserver {
  late AppConnectivity _connection;
  late bool _ownsConnection;

  @override
  void initState() {
    super.initState();
    _connection = widget.connectivity ?? AppConnectivity();
    _ownsConnection = widget.connectivity == null;
    WidgetsBinding.instance.addObserver(this);
    _connection.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_connection.recheck());
  }

  @override
  void didUpdateWidget(ConnectivityStatusHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connectivity == oldWidget.connectivity) return;
    if (_ownsConnection) _connection.dispose();
    _connection = widget.connectivity ?? AppConnectivity();
    _ownsConnection = widget.connectivity == null;
    _connection.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsConnection) _connection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppConnectivityScope(
    connectivity: _connection,
    child: AnimatedBuilder(
      animation: _connection,
      builder: (context, _) => Column(
        children: [
          MotionSwitcher(
            animateSize: true,
            retainOutgoing: false,
            child: _connection.isOffline
                ? Material(
                    key: const ValueKey('offline-notice'),
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    child: SafeArea(
                      bottom: false,
                      child: Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.wifi_off, size: 20),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'No internet. Connect to Wi-Fi or mobile data to load updates.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(child: widget.child),
        ],
      ),
    ),
  );
}
