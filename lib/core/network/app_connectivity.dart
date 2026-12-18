import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../services/time_service.dart';
import '../theme/motion.dart';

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
  bool _recheckQueued = false;
  int _revision = 0;
  bool _disposed = false;
  bool _started = false;

  NetworkAvailability get availability => _availability;
  bool get isOffline => availability == NetworkAvailability.offline;
  bool get isDisposed => _disposed;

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

  Future<void> recheck({bool force = false}) {
    if (_disposed) return Future<void>.value();
    final active = _inFlight;
    if (active != null) {
      if (force) _recheckQueued = true;
      return active;
    }
    return _inFlight = _read();
  }

  Future<void> _read() async {
    final revision = _revision;
    late final List<ConnectivityResult> types;
    var followUp = false;
    try {
      types = await _check().timeout(const Duration(seconds: 5));
    } catch (error) {
      // A missing plugin/failed observation is unknown, never proof of offline.
      types = const [];
      reportAppError(error, source: 'Connectivity check');
    } finally {
      _inFlight = null;
      followUp = _recheckQueued;
      _recheckQueued = false;
    }
    if (!_disposed && revision == _revision) _apply(types);
    if (followUp && !_disposed) {
      await (_inFlight ?? recheck(force: true));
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
    if (_disposed) return;
    _disposed = true;
    _recheckQueued = false;
    unawaited(_subscription?.cancel());
    _subscription = null;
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
  NetworkAvailability? _lastAvailability;

  @override
  void initState() {
    super.initState();
    _connection = widget.connectivity ?? AppConnectivity();
    _ownsConnection = widget.connectivity == null;
    _lastAvailability = _connection.availability;
    WidgetsBinding.instance.addObserver(this);
    if (!_connection.isDisposed) {
      _connection.addListener(_onConnectivityChanged);
      _connection.start();
    }
  }

  void _onConnectivityChanged() {
    final next = _connection.availability;
    final shouldResync =
        next == NetworkAvailability.available &&
        (_lastAvailability == NetworkAvailability.offline ||
            (_lastAvailability == NetworkAvailability.unknown &&
                !TimeService.hasSynced));
    _lastAvailability = next;
    if (shouldResync && TimeService.shouldAutoResync) {
      unawaited(TimeService.resync());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_connection.isDisposed) {
        unawaited(_connection.recheck(force: true));
      }
      if (TimeService.shouldAutoResync) unawaited(TimeService.resync());
    }
  }

  @override
  void didUpdateWidget(ConnectivityStatusHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connectivity == oldWidget.connectivity) return;
    if (!_connection.isDisposed) {
      _connection.removeListener(_onConnectivityChanged);
      if (_ownsConnection) _connection.dispose();
    }
    _connection = widget.connectivity ?? AppConnectivity();
    _ownsConnection = widget.connectivity == null;
    _lastAvailability = _connection.availability;
    if (!_connection.isDisposed) {
      _connection.addListener(_onConnectivityChanged);
      _connection.start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!_connection.isDisposed) {
      _connection.removeListener(_onConnectivityChanged);
      if (_ownsConnection) _connection.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _connection.isDisposed
      ? widget.child
      : AppConnectivityScope(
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
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.wifi_off, size: 20),
                                    SizedBox(width: 12),
                                    Expanded(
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
