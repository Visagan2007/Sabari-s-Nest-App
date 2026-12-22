import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/animated_startup_splash.dart';
import 'package:hostel_admin/app/startup_gate.dart';

void main() {
  final startupLogo = find.byKey(const ValueKey('startup-logo'));

  testWidgets('first frame renders while account initialization is pending', (
    tester,
  ) async {
    final account = Completer<void>();
    final notifications = Completer<void>();
    var accountScreenBuilds = 0;
    var backgroundStarts = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          initialize: () => account.future,
          onReady: () {
            backgroundStarts++;
            unawaited(notifications.future);
          },
          builder: (_) {
            accountScreenBuilds++;
            return const Scaffold(body: Text('Account ready'));
          },
        ),
      ),
    );

    expect(find.text("Sabari's Nest"), findsOneWidget);
    expect(find.text('Opening your account…'), findsOneWidget);
    expect(find.byType(AnimatedStartupSplash), findsOneWidget);
    expect(startupLogo, findsOneWidget);
    expect(accountScreenBuilds, 0);
    expect(backgroundStarts, 0);

    account.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Account ready'), findsOneWidget);
    expect(find.byType(AnimatedStartupSplash), findsNothing);
    expect(startupLogo, findsNothing);
    expect(backgroundStarts, 1);
    expect(notifications.isCompleted, isFalse);

    await tester.pump();
    expect(backgroundStarts, 1);
    notifications.complete();
    expect(tester.takeException(), isNull);
  });

  testWidgets('slow startup keeps its status visible and finishes when ready', (
    tester,
  ) async {
    final account = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          initialize: () => account.future,
          builder: (_) => const Scaffold(body: Text('Account ready')),
        ),
      ),
    );
    const slowMessage =
        'This is taking longer than expected. Check your connection while we keep trying.';
    expect(find.text(slowMessage), findsNothing);

    await tester.pump(const Duration(seconds: 4));
    expect(find.text(slowMessage), findsOneWidget);
    expect(find.byType(AnimatedStartupSplash), findsOneWidget);

    account.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Account ready'), findsOneWidget);
    expect(find.byType(AnimatedStartupSplash), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final preference in [
    'reduced motion',
    'accessible navigation',
    'muted',
  ]) {
    testWidgets('startup animation stops for $preference', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: preference == 'reduced motion',
              accessibleNavigation: preference == 'accessible navigation',
            ),
            child: TickerMode(enabled: preference != 'muted', child: child!),
          ),
          home: const AnimatedStartupSplash(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Opening your account…'), findsOneWidget);
      expect(startupLogo, findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('startup splash fits a narrow screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final font = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
      await font.load();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const AnimatedStartupSplash(slow: true),
        ),
      );
      final logoImage = find.descendant(
        of: startupLogo,
        matching: find.byType(Image),
        matchRoot: true,
      );
      await precacheImage(
        tester.widget<Image>(logoImage).image,
        tester.element(logoImage),
      );
    });
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: startupLogo,
        matching: find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        ),
      ),
      findsOneWidget,
    );
    expect(find.text("Sabari's Nest"), findsOneWidget);
    final status = find.text('Opening your account…');
    expect(status, findsOneWidget);
    expect(tester.getBottomRight(status).dy, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
  });

  testWidgets('removing an animated startup splash disposes its ticker', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AnimatedStartupSplash()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));

    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stalled initialization can retry without starting a second SDK',
    (tester) async {
      final account = Completer<void>();
      var starts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StartupGate(
            timeout: const Duration(seconds: 1),
            initialize: () {
              starts++;
              return account.future;
            },
            builder: (_) => const Scaffold(body: Text('Account ready')),
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(
        find.text('Unable to start the app. Please try again.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(starts, 1);

      account.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Account ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('initialization errors show a retry that can recover', (
    tester,
  ) async {
    var starts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          initialize: () async {
            if (++starts == 1) throw StateError('Local session unavailable');
          },
          builder: (_) => const Scaffold(body: Text('Account ready')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    expect(startupLogo, findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(starts, 2);
    expect(find.text('Account ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AnimatedStartupSplash skips _StartupLogo when width leaves no room',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SizedBox(
              width: 40,
              height: 600,
              child: AnimatedStartupSplash(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(startupLogo, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AnimatedStartupSplash completes entrance when only artwork asset fails to decode',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultAssetBundle(
            bundle: _FailingAssetBundle(
              failKeys: {'assets/images/startup_logo_artwork.png'},
            ),
            child: const AnimatedStartupSplash(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(startupLogo, findsOneWidget);
      // When _entrance reaches 1, ShaderMask & Opacity wrapper are bypassed.
      expect(find.byType(Opacity), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AnimatedStartupSplash falls back cleanly when assets fail to decode',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultAssetBundle(
            bundle: _FailingAssetBundle(
              failKeys: {
                'assets/images/startup_logo_artwork.png',
                'assets/images/startup_logo.png',
              },
            ),
            child: const AnimatedStartupSplash(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.byIcon(Icons.home_work_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'StartupGate error view uses SafeArea, liveRegion semantics, and image errorBuilder',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 34)),
              child: child!,
            ),
            home: DefaultAssetBundle(
              bundle: _FailingAssetBundle(failKeys: {'assets/images/logo.png'}),
              child: StartupGate(
                initialize: () async {
                  throw StateError('Local session unavailable');
                },
                builder: (_) => const Scaffold(body: Text('Account ready')),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.byType(SafeArea), findsOneWidget);
        expect(find.byIcon(Icons.home_work_rounded), findsOneWidget);

        final titleNode = tester
            .getSemantics(find.text('Something went wrong'))
            .getSemanticsData();
        expect(titleNode.flagsCollection.isLiveRegion, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets(
    'AnimatedStartupSplash pauses dots ticker when backgrounded and resumes on foreground',
    (tester) async {
      addTearDown(() {
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      await tester.pumpWidget(const MaterialApp(home: AnimatedStartupSplash()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.hasScheduledFrame, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}

class _FailingAssetBundle extends CachingAssetBundle {
  _FailingAssetBundle({required this.failKeys});

  final Set<String> failKeys;

  @override
  Future<ByteData> load(String key) async {
    if (failKeys.contains(key)) {
      throw FlutterError('Simulated missing asset: $key');
    }
    return rootBundle.load(key);
  }
}
