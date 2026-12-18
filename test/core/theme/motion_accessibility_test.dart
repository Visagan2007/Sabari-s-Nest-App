import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/motion.dart';

void main() {
  testWidgets('iOS Reduce Motion updates mounted custom motion immediately', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    var preferenceBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => AppMotionPreferences(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              Builder(
                builder: (context) {
                  preferenceBuilds++;
                  return Text('Reduced: ${AppMotion.reducedOf(context)}');
                },
              ),
              const MotionEntrance(
                key: ValueKey('entrance'),
                child: Text('Ready'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Reduced: false'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    final entrance = find.descendant(
      of: find.byKey(const ValueKey('entrance')),
      matching: find.byType(FadeTransition),
    );
    expect(tester.widget<FadeTransition>(entrance).opacity.value, lessThan(1));

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    expect(
      tester.platformDispatcher.accessibilityFeatures.disableAnimations,
      isFalse,
    );
    await tester.pump();
    expect(find.text('Reduced: true'), findsOneWidget);
    expect(tester.widget<FadeTransition>(entrance).opacity.value, 1);

    final buildsBeforeUnrelatedChange = preferenceBuilds;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true, boldText: true);
    await tester.pump();
    expect(preferenceBuilds, buildsBeforeUnrelatedChange);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    expect(find.text('Reduced: false'), findsOneWidget);
    // Turning motion back on must not replay an entrance for mounted content.
    expect(tester.widget<FadeTransition>(entrance).opacity.value, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('MediaQuery.reduceMotion zeros MotionPageRoute durations', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(reduceMotion: true),
          child: child!,
        ),
        home: const Scaffold(body: Text('First')),
      ),
    );
    final route = MotionPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Second')),
    );
    navigator.currentState!.push(route);
    await tester.pump();
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'MotionPageRoute pop settles immediately when reduced motion turns on after push',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final navigator = GlobalKey<NavigatorState>();
      var underlyingTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          builder: (context, child) => AppMotionPreferences(child: child!),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => underlyingTaps++,
                child: const Text('Underlying action'),
              ),
            ),
          ),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Second')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Underlying action'), findsNothing);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      await tester.pump();

      expect(route.transitionDuration, Duration.zero);
      expect(route.reverseTransitionDuration, Duration.zero);

      navigator.currentState!.pop('done');
      await tester.pump();

      expect(route.isActive, isFalse);
      expect(route.animation!.isDismissed, isTrue);
      expect(find.text('Second'), findsNothing);
      expect(find.text('Underlying action'), findsOneWidget);
      expect(await pushed, 'done');

      await tester.tap(find.text('Underlying action'));
      await tester.pump();
      expect(underlyingTaps, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionPageRoute pop settles immediately when platform reduceMotion flips right before pop',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final navigator = GlobalKey<NavigatorState>();
      var underlyingTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          builder: (context, child) => AppMotionPreferences(child: child!),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => underlyingTaps++,
                child: const Text('Underlying action'),
              ),
            ),
          ),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Second')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pumpAndSettle();

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      navigator.currentState!.pop('done');
      await tester.pump();

      expect(find.text('Second'), findsNothing);
      expect(find.text('Underlying action'), findsOneWidget);
      expect(await pushed, 'done');

      await tester.tap(find.text('Underlying action'));
      await tester.pump();
      expect(underlyingTaps, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionPageRoute settles mid-pop transition if reduced motion turns on',
    (tester) async {
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      final navigator = GlobalKey<NavigatorState>();
      var underlyingTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reduced,
            child: child,
            builder: (context, value, inner) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: value),
              child: inner!,
            ),
          ),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => underlyingTaps++,
                child: const Text('Underlying action'),
              ),
            ),
          ),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Second')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pumpAndSettle();

      navigator.currentState!.pop('done');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Second'), findsOneWidget);

      reduced.value = true;
      await tester.pump();
      await tester.pump();

      expect(find.text('Second'), findsNothing);
      expect(find.text('Underlying action'), findsOneWidget);
      expect(await pushed, 'done');

      await tester.tap(find.text('Underlying action'));
      await tester.pump();
      expect(underlyingTaps, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionPageRoute restores full durations when reduced motion turns off after push',
    (tester) async {
      final reduced = ValueNotifier(true);
      addTearDown(reduced.dispose);
      final navigator = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reduced,
            child: child,
            builder: (context, value, inner) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: value),
              child: inner!,
            ),
          ),
          home: const Scaffold(body: Text('First')),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Second')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pump();
      expect(find.text('Second'), findsOneWidget);

      reduced.value = false;
      await tester.pump();
      expect(route.transitionDuration, AppMotion.page);
      expect(route.reverseTransitionDuration, AppMotion.emphasized);

      navigator.currentState!.pop('done');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Second'), findsOneWidget);
      expect(route.animation!.isDismissed, isFalse);

      await tester.pumpAndSettle();
      expect(find.text('Second'), findsNothing);
      expect(find.text('First'), findsOneWidget);
      expect(await pushed, 'done');

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionPageRoute respects localHistoryEntries before settling reduced pop',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final navigator = GlobalKey<NavigatorState>();
      var underlyingTaps = 0;
      var localEntryRemoved = false;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          builder: (context, child) => AppMotionPreferences(child: child!),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => underlyingTaps++,
                child: const Text('Underlying action'),
              ),
            ),
          ),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Second')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pumpAndSettle();

      route.addLocalHistoryEntry(
        LocalHistoryEntry(onRemove: () => localEntryRemoved = true),
      );
      await tester.pump();

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(reduceMotion: true);
      await tester.pump();

      expect(await navigator.currentState!.maybePop(), isTrue);
      await tester.pump();
      expect(localEntryRemoved, isTrue);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Underlying action'), findsNothing);
      expect(underlyingTaps, 0);

      navigator.currentState!.pop('done');
      await tester.pump();
      expect(find.text('Second'), findsNothing);
      expect(find.text('Underlying action'), findsOneWidget);
      expect(await pushed, 'done');

      await tester.tap(find.text('Underlying action'));
      await tester.pump();
      expect(underlyingTaps, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
