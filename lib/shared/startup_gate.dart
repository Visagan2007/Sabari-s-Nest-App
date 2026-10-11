import 'dart:async';

import 'package:flutter/material.dart';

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

  @override
  void initState() {
    super.initState();
    _startup = _initialize();
  }

  Future<void> _initialize() async {
    // A timeout stops waiting, but cannot cancel native initialization. Reuse
    // that operation when retrying instead of initializing the SDK twice.
    _inFlight ??= Future<void>.sync(widget.initialize).whenComplete(() {
      _inFlight = null;
    });
    await _inFlight!.timeout(widget.timeout);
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
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset('assets/images/logo.png', height: 72, width: 72),
                  const SizedBox(height: 16),
                  Text(
                    "Sabari's Nest",
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 24),
                  if (snapshot.hasError) ...[
                    const Text(
                      'Unable to start the app. Please try again.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () {
                        final startup = _initialize();
                        setState(() {
                          _startup = startup;
                        });
                      },
                      child: const Text('Retry'),
                    ),
                  ] else ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    const Text('Opening your account…'),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
