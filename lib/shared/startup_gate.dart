import '../core/motion.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'app_connectivity.dart';
import 'app_failure.dart';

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
        final failure = snapshot.error == null
            ? null
            : AppFailure.from(
                snapshot.error!,
                offline:
                    AppConnectivityScope.maybeOf(context)?.isOffline ?? false,
                fallback: 'Unable to start the app. Please try again.',
              );
        return Scaffold(
          body: MotionSwitcher(
            retainOutgoing: false,
            child: Center(
              key: ValueKey(
                snapshot.hasError ? 'startup-error' : 'startup-loading',
              ),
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
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "Sabari's Nest",
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 24),
                      if (snapshot.hasError) ...[
                        Text(
                          failure!.title,
                          style: Theme.of(context).textTheme.titleMedium,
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
                      ] else ...[
                        const MotionProgress(
                          child: CircularProgressIndicator(),
                        ),
                        const SizedBox(height: 16),
                        const Text('Opening your account…'),
                        if (_slow) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: const Text(
                              'This is taking longer than expected. Check your connection while we keep trying.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ],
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
