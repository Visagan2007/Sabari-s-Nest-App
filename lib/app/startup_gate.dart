import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/network/app_connectivity.dart';
import '../core/network/app_failure.dart';
import '../core/theme/motion.dart';
import 'animated_startup_splash.dart';

/// Draws the first frame before account services finish initializing.
class StartupGate extends StatefulWidget {
  const StartupGate({
    super.key,
    required this.initialize,
    required this.builder,
    this.onReady,
    this.timeout = const Duration(seconds: 15),
  });

  final Future<void> Function() initialize;
  final WidgetBuilder builder;
  final VoidCallback? onReady;
  final Duration timeout;

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  Future<void>? _inFlight;
  late Future<void> _startup;
  bool _readyNotified = false;
  Timer? _slowTimer;
  bool _slow = false;

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _startup = _initialize();
  }

  Future<void> _initialize() async {
    _slowTimer?.cancel();
    _slow = false;
    _slowTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _slow = true);
    });
    // A timeout stops waiting, but cannot cancel native initialization. Reuse
    // that operation when retrying instead of initializing the SDK twice.
    _inFlight ??= Future<void>.sync(widget.initialize).whenComplete(() {
      _inFlight = null;
    });
    try {
      await _inFlight!.timeout(widget.timeout);
    } finally {
      _slowTimer?.cancel();
    }
    if (!mounted || _readyNotified) return;
    _readyNotified = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _startup,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done &&
            !snapshot.hasError) {
          return widget.builder(context);
        }
        final error = snapshot.error;
        if (error == null) {
          return AnimatedStartupSplash(
            key: const ValueKey('startup-loading'),
            slow: _slow,
          );
        }
        final failure = AppFailure.from(
          error,
          offline: AppConnectivityScope.maybeOf(context)?.isOffline ?? false,
          fallback: 'Unable to start the app. Please try again.',
        );
        return Scaffold(
          body: SafeArea(
            child: MotionSwitcher(
              retainOutgoing: false,
              child: Center(
                key: const ValueKey('startup-error'),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MotionEntrance(
                          child: Image.asset(
                            'assets/images/logo.png',
                            frameBuilder: MotionImage.frameBuilder,
                            height: 72,
                            width: 72,
                            excludeFromSemantics: true,
                            cacheWidth:
                                (72 * MediaQuery.devicePixelRatioOf(context))
                                    .round(),
                            errorBuilder: (context, error, stackTrace) =>
                                const SizedBox(
                                  width: 72,
                                  height: 72,
                                  child: Icon(
                                    Icons.home_work_rounded,
                                    size: 48,
                                  ),
                                ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          "Sabari's Nest",
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 24),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            failure.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Unable to start the app. Please try again.',
                          textAlign: TextAlign.center,
                        ),
                        if (failure.kind != FailureKind.unknown) ...[
                          const SizedBox(height: 12),
                          Text(failure.message, textAlign: TextAlign.center),
                        ],
                        const SizedBox(height: 12),
                        MotionPress(
                          child: ElevatedButton(
                            onPressed: () {
                              final startup = _initialize();
                              setState(() {
                                _startup = startup;
                              });
                            },
                            child: const Text('Retry'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
