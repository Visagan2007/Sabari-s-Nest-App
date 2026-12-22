import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/motion.dart';
import 'package:hostel_admin/shared/navigation/lazy_indexed_stack.dart';

Widget _harness(Widget child, {ValueNotifier<bool>? reducedMotion}) {
  return MaterialApp(
    theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
    builder: reducedMotion == null
        ? null
        : (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reducedMotion,
            child: child,
            builder: (context, reduced, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
          ),
    home: Scaffold(body: child),
  );
}

double _entranceOpacity(WidgetTester tester, Key key) {
  final fade = tester.widget<FadeTransition>(
    find.descendant(of: find.byKey(key), matching: find.byType(FadeTransition)),
  );
  return fade.opacity.value;
}

double _pressScale(WidgetTester tester, Key key) {
  final transform = tester.widget<Transform>(
    find.descendant(of: find.byKey(key), matching: find.byType(Transform)),
  );
  return transform.transform.storage[0];
}

Iterable<String> _rowLabels(WidgetTester tester) => tester.semantics
    .simulatedAccessibilityTraversal()
    .map((node) => node.label)
    .where((label) => label.startsWith('Row '));

void main() {
  testWidgets('reduced size motion stays immediate across viewport changes', (
    tester,
  ) async {
    final width = ValueNotifier(180.0);
    final reduced = ValueNotifier(true);
    addTearDown(width.dispose);
    addTearDown(reduced.dispose);
    await tester.pumpWidget(
      _harness(
        ValueListenableBuilder<double>(
          valueListenable: width,
          builder: (context, value, _) => Center(
            child: SizedBox(
              width: value,
              child: const MotionSize(
                duration: AppMotion.standard,
                child: Text('Profile details wrap as the viewport changes.'),
              ),
            ),
          ),
        ),
        reducedMotion: reduced,
      ),
    );
    expect(find.byType(AnimatedSize), findsNothing);
    for (final value in [320.0, 120.0, 500.0]) {
      width.value = value;
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    reduced.value = false;
    await tester.pump();
    expect(find.byType(AnimatedSize), findsOneWidget);
    width.value = 180;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('motion settings ignore unrelated keyboard inset changes', (
    tester,
  ) async {
    final query = ValueNotifier(const MediaQueryData());
    addTearDown(query.dispose);
    var builds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<MediaQueryData>(
          valueListenable: query,
          child: Builder(
            builder: (context) {
              builds++;
              return Text('Reduced: ${AppMotion.reducedOf(context)}');
            },
          ),
          builder: (context, data, child) =>
              MediaQuery(data: data, child: child!),
        ),
      ),
    );
    expect(builds, 1);
    query.value = query.value.copyWith(
      viewInsets: const EdgeInsets.only(bottom: 240),
    );
    await tester.pump();
    expect(builds, 1);
    query.value = query.value.copyWith(disableAnimations: true);
    await tester.pump();
    expect(find.text('Reduced: true'), findsOneWidget);
    expect(builds, 2);
  });

  testWidgets('disabling a held native button releases its press feedback', (
    tester,
  ) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    const key = ValueKey('live-disabled-press');
    await tester.pumpWidget(
      _harness(
        Center(
          child: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (context, active, _) => MotionPress(
              key: key,
              child: ElevatedButton(
                onPressed: active ? () {} : null,
                child: const Text('Save'),
              ),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Save')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_pressScale(tester, key), lessThan(1));
    enabled.value = false;
    await tester.pump();
    expect(_pressScale(tester, key), 1);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('expanded content collapses without reflow overflow', (
    tester,
  ) async {
    final expanded = ValueNotifier(true);
    addTearDown(expanded.dispose);
    await tester.pumpWidget(
      _harness(
        Center(
          child: SizedBox(
            width: 280,
            child: ValueListenableBuilder<bool>(
              valueListenable: expanded,
              builder: (context, open, _) => MotionSwitcher(
                animateSize: true,
                child: open
                    ? const Column(
                        key: ValueKey('expanded'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(height: 90),
                          Text('Expanded details'),
                          SizedBox(height: 90),
                        ],
                      )
                    : const SizedBox(key: ValueKey('collapsed'), height: 0),
              ),
            ),
          ),
        ),
      ),
    );
    expanded.value = false;
    for (var frame = 0; frame < 35; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reduced in [false, true]) {
    testWidgets('iOS edge back remains available (reduced=$reduced)', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(
            platform: TargetPlatform.iOS,
            pageTransitionsTheme: AppMotion.pageTransitions,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!,
          ),
          home: const Scaffold(body: Text('First page')),
        ),
      );
      navigator.currentState!.push(
        MotionPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Second page')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(2, 300), const Offset(700, 0));
      await tester.pumpAndSettle();
      expect(find.text('Second page'), findsNothing);
      expect(find.text('First page'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'reduced motion presents content and keeps press feedback still',
    (tester) async {
      final reduced = ValueNotifier(true);
      addTearDown(reduced.dispose);
      var activations = 0;
      const entranceKey = ValueKey('entrance');
      const pressKey = ValueKey('press');
      await tester.pumpWidget(
        _harness(
          const MotionEntrance(
            key: entranceKey,
            index: 4,
            child: Text('Immediately readable'),
          ),
          reducedMotion: reduced,
        ),
      );
      expect(_entranceOpacity(tester, entranceKey), 1);

      await tester.pumpWidget(
        _harness(
          Center(
            child: MotionPress(
              key: pressKey,
              child: ElevatedButton(
                onPressed: () => activations++,
                child: const Text('Activate'),
              ),
            ),
          ),
          reducedMotion: reduced,
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Activate')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, pressKey), 1);
      await gesture.up();
      await tester.pump();
      expect(activations, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('live reduced-motion changes finish an entrance without replay', (
    tester,
  ) async {
    final reduced = ValueNotifier(false);
    addTearDown(reduced.dispose);
    const key = ValueKey('live-entrance');
    await tester.pumpWidget(
      _harness(
        const MotionEntrance(key: key, index: 4, child: Text('Content')),
        reducedMotion: reduced,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_entranceOpacity(tester, key), lessThan(1));
    reduced.value = true;
    await tester.pump();
    expect(_entranceOpacity(tester, key), 1);
    reduced.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_entranceOpacity(tester, key), 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('sibling entrances begin at separate times and settle together', (
    tester,
  ) async {
    const first = ValueKey('first-entry');
    const second = ValueKey('second-entry');
    const last = ValueKey('last-entry');
    await tester.pumpWidget(
      _harness(
        const Column(
          children: [
            MotionEntrance(key: first, child: Text('Header')),
            MotionEntrance(key: second, index: 1, child: Text('Body')),
            MotionEntrance(key: last, index: 4, child: Text('Actions')),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 25));
    expect(_entranceOpacity(tester, first), greaterThan(0));
    expect(_entranceOpacity(tester, second), 0);
    expect(_entranceOpacity(tester, last), 0);
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _entranceOpacity(tester, first),
      greaterThan(_entranceOpacity(tester, second)),
    );
    expect(_entranceOpacity(tester, second), greaterThan(0));
    expect(_entranceOpacity(tester, last), 0);
    await tester.pumpAndSettle();
    expect(_entranceOpacity(tester, first), 1);
    expect(_entranceOpacity(tester, second), 1);
    expect(_entranceOpacity(tester, last), 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('progress stops for reduced motion and resumes when allowed', (
    tester,
  ) async {
    final reduced = ValueNotifier(false);
    final ticker = GlobalKey<_TickingProbeState>();
    addTearDown(reduced.dispose);
    await tester.pumpWidget(
      _harness(
        MotionProgress(child: _TickingProbe(key: ticker)),
        reducedMotion: reduced,
      ),
    );
    await tester.pump(const Duration(milliseconds: 75));
    expect(ticker.currentState!.ticks, greaterThan(0));
    reduced.value = true;
    await tester.pump();
    final pausedTicks = ticker.currentState!.ticks;
    await tester.pump(const Duration(seconds: 1));
    expect(ticker.currentState!.ticks, pausedTicks);
    reduced.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(ticker.currentState!.ticks, greaterThan(pausedTicks));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('spring feedback preserves one gesture and keyboard activation', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var activations = 0;
    const key = ValueKey('spring-button');
    await tester.pumpWidget(
      _harness(
        Center(
          child: MotionPress(
            key: key,
            child: ElevatedButton(
              focusNode: focus,
              onPressed: () => activations++,
              child: const Text('Submit'),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Submit')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_pressScale(tester, key), lessThan(1));
    expect(activations, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(activations, 1);
    expect(_pressScale(tester, key), closeTo(1, 0.001));
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activations, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled buttons keep their native disabled behavior', (
    tester,
  ) async {
    const key = ValueKey('disabled-press');
    await tester.pumpWidget(
      _harness(
        const Center(
          child: MotionPress(
            key: key,
            child: ElevatedButton(onPressed: null, child: Text('Unavailable')),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Unavailable')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_pressScale(tester, key), 1);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'live reduced motion releases a spring without losing its action',
    (tester) async {
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      var activations = 0;
      const key = ValueKey('live-press');
      await tester.pumpWidget(
        _harness(
          Center(
            child: MotionPress(
              key: key,
              child: ElevatedButton(
                onPressed: () => activations++,
                child: const Text('Continue'),
              ),
            ),
          ),
          reducedMotion: reduced,
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Continue')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, key), lessThan(1));
      reduced.value = true;
      await tester.pump();
      expect(_pressScale(tester, key), 1);
      await gesture.up();
      await tester.pump();
      expect(activations, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching content makes outgoing actions, focus, and tickers inert',
    (tester) async {
      final oldFocus = FocusNode();
      final outgoingTicker = GlobalKey<_TickingProbeState>();
      final current = ValueNotifier(false);
      addTearDown(oldFocus.dispose);
      addTearDown(current.dispose);
      var oldActions = 0;
      var newActions = 0;
      await tester.pumpWidget(
        _harness(
          Center(
            child: ValueListenableBuilder<bool>(
              valueListenable: current,
              builder: (context, next, _) => MotionSwitcher(
                child: SizedBox(
                  key: ValueKey(next),
                  width: 240,
                  height: 100,
                  child: next
                      ? TextButton(
                          onPressed: () => newActions++,
                          child: const Text('Current action'),
                        )
                      : Stack(
                          children: [
                            _TickingProbe(key: outgoingTicker),
                            Positioned.fill(
                              child: TextButton(
                                focusNode: oldFocus,
                                onPressed: () => oldActions++,
                                child: const Text('Old action'),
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
      oldFocus.requestFocus();
      await tester.pump(const Duration(milliseconds: 75));
      expect(oldFocus.hasFocus, isTrue);
      current.value = true;
      await tester.pump();
      // Both visuals coexist, but only the new content can be operated.
      expect(find.text('Old action'), findsOneWidget);
      final frozenTicks = outgoingTicker.currentState!.ticks;
      await tester.tap(find.text('Old action'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(oldActions, 0);
      expect(newActions, 1);
      expect(outgoingTicker.currentState!.ticks, frozenTicks);
      oldFocus.requestFocus();
      await tester.pump();
      expect(oldFocus.hasFocus, isFalse);
      final labels = tester.semantics.simulatedAccessibilityTraversal().map(
        (node) => node.label,
      );
      expect(labels, isNot(contains('Old action')));
      expect(labels, contains('Current action'));
      await tester.pumpAndSettle();
      expect(find.text('Old action'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets('forms can switch without retaining a previous editor', (
    tester,
  ) async {
    final next = ValueNotifier(false);
    addTearDown(next.dispose);
    await tester.pumpWidget(
      _harness(
        ValueListenableBuilder<bool>(
          valueListenable: next,
          builder: (context, value, _) => MotionSwitcher(
            retainOutgoing: false,
            child: value
                ? const Text('Saved', key: ValueKey('saved'))
                : const TextField(key: ValueKey('editor')),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Draft');
    next.value = true;
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Saved'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sliver rows survive rapid diffs without stale interactive items',
    (tester) async {
      final rows = ValueNotifier(<String>['a', 'b', 'c']);
      addTearDown(rows.dispose);
      final actions = <String>[];
      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<List<String>>(
            valueListenable: rows,
            builder: (context, items, _) => CustomScrollView(
              slivers: [
                MotionSliverList<String>(
                  items: items,
                  itemKey: (item) => item,
                  itemBuilder: (context, item, index) => Semantics(
                    label: 'Row $item',
                    child: TextButton(
                      key: ValueKey('action-$item'),
                      onPressed: () => actions.add(item),
                      child: Text('Item $item'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      rows.value = ['a', 'c'];
      await tester.pump();
      expect(find.text('Item b'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('action-b')),
        warnIfMissed: false,
      );
      expect(actions, isNot(contains('b')));
      expect(
        _rowLabels(tester).where((label) => label.contains('Row b')),
        isEmpty,
      );

      for (final update in <List<String>>[
        ['d', 'c', 'a'],
        ['e', 'a', 'd'],
        ['d', 'e', 'a', 'f'],
        ['f', 'a'],
        [],
        ['g', 'h'],
        ['h', 'g'],
        [],
      ]) {
        rows.value = update;
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.takeException(),
          isNull,
          reason: 'Reconcile $update during an unfinished exit.',
        );
      }
      await tester.pumpAndSettle();
      expect(find.byType(TextButton), findsNothing);
      expect(_rowLabels(tester), isEmpty);

      rows.value = ['j', 'i', 'k'];
      await tester.pumpAndSettle();
      final labels = _rowLabels(tester).toList();
      expect(labels, hasLength(3));
      expect(labels[0], startsWith('Row j'));
      expect(labels[1], startsWith('Row i'));
      expect(labels[2], startsWith('Row k'));
      await tester.tap(find.byKey(const ValueKey('action-i')));
      expect(actions.last, 'i');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    semanticsEnabled: true,
  );

  testWidgets(
    'sliver updates remain immediate when reduced motion is enabled',
    (tester) async {
      final reduced = ValueNotifier(true);
      final rows = ValueNotifier(<String>['one', 'two']);
      addTearDown(reduced.dispose);
      addTearDown(rows.dispose);
      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<List<String>>(
            valueListenable: rows,
            builder: (context, items, _) => CustomScrollView(
              slivers: [
                MotionSliverList<String>(
                  items: items,
                  itemKey: (item) => item,
                  itemBuilder: (context, item, _) => Text(item),
                ),
              ],
            ),
          ),
          reducedMotion: reduced,
        ),
      );
      rows.value = ['three', 'one'];
      await tester.pump();
      await tester.pump();
      expect(find.text('two'), findsNothing);
      expect(find.text('three'), findsOneWidget);
      rows.value = [];
      await tester.pump();
      await tester.pump();
      expect(find.text('one'), findsNothing);
      expect(find.text('three'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reordering rows preserves their state without remounting', (
    tester,
  ) async {
    final rows = ValueNotifier(<String>['a', 'b', 'c']);
    final mounts = <String, int>{};
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      _harness(
        ValueListenableBuilder<List<String>>(
          valueListenable: rows,
          builder: (context, items, _) => CustomScrollView(
            slivers: [
              MotionSliverList<String>(
                items: items,
                itemKey: (item) => item,
                itemBuilder: (context, item, _) => _CounterRow(
                  key: ValueKey('counter-$item'),
                  id: item,
                  onMount: () => mounts.update(
                    item,
                    (count) => count + 1,
                    ifAbsent: () => 1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Increment c'));
    await tester.pump();
    expect(find.text('c count: 1'), findsOneWidget);
    rows.value = ['c', 'a', 'b'];
    await tester.pumpAndSettle();
    expect(find.text('c count: 1'), findsOneWidget);
    expect(mounts, {'a': 1, 'b': 1, 'c': 1});
    rows.value = ['b', 'c', 'a'];
    await tester.pump(const Duration(milliseconds: 16));
    rows.value = ['a', 'b', 'c'];
    await tester.pumpAndSettle();
    expect(find.text('c count: 1'), findsOneWidget);
    expect(mounts, {'a': 1, 'b': 1, 'c': 1});
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'lazy tabs preserve state and stop outgoing tickers immediately',
    (tester) async {
      final selected = ValueNotifier(0);
      final first = GlobalKey<_TickingProbeState>();
      final second = GlobalKey<_TickingProbeState>();
      addTearDown(selected.dispose);
      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<int>(
            valueListenable: selected,
            builder: (context, index, _) => LazyIndexedStack(
              index: index,
              children: [
                _TickingProbe(key: first),
                _TickingProbe(key: second),
              ],
            ),
          ),
        ),
      );
      expect(second.currentState, isNull);
      final originalFirstState = first.currentState;
      await tester.pump(const Duration(milliseconds: 50));
      first.currentState!.remembered = 7;
      selected.value = 1;
      await tester.pump();
      final outgoingTicks = first.currentState!.ticks;
      expect(second.currentState, isNotNull);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(first.currentState!.ticks, outgoingTicks);
      expect(second.currentState!.ticks, greaterThan(0));
      selected.value = 0;
      await tester.pump();
      expect(first.currentState, same(originalFirstState));
      expect(first.currentState!.remembered, 7);
      final inactiveSecondTicks = second.currentState!.ticks;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(second.currentState!.ticks, inactiveSecondTicks);
      expect(first.currentState!.ticks, greaterThan(outgoingTicks));
      for (final index in [1, 0, 1, 0]) {
        selected.value = index;
        await tester.pump(const Duration(milliseconds: 16));
        expect(first.currentState, same(originalFirstState));
        expect(first.currentState!.remembered, 7);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'page transitions preserve route results and the previous state',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final page = GlobalKey<_RememberedPageState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(pageTransitionsTheme: AppMotion.pageTransitions),
          home: _RememberedPage(key: page),
        ),
      );
      await tester.tap(find.text('Remember'));
      await tester.pump();
      final originalState = page.currentState;
      final result = navigator.currentState!.push<String>(
        MotionPageRoute<String>(
          settings: const RouteSettings(name: '/detail'),
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop('receipt'),
                child: const Text('Return receipt'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Return receipt'), findsOneWidget);
      expect(find.text('Remembered: 1', skipOffstage: false), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Return receipt'));
      await tester.pumpAndSettle();
      expect(await result, 'receipt');
      expect(page.currentState, same(originalState));
      expect(find.text('Remembered: 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reduced dialogs complete before their editor is disposed', (
    tester,
  ) async {
    final reduced = ValueNotifier(true);
    final navigator = GlobalKey<NavigatorState>();
    final editor = TextEditingController(text: 'Saved value');
    addTearDown(reduced.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: reduced,
          builder: (context, value, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: value),
            child: child!,
          ),
        ),
        home: const Scaffold(body: Text('Home')),
      ),
    );
    final context = tester.element(find.text('Home'));
    final route = MotionDialogRoute<String>(
      context: context,
      builder: (context) => AlertDialog(
        content: TextField(controller: editor),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(editor.text),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    var completed = false;
    final result = navigator.currentState!.push(route);
    final completion = route.completed.then((_) {
      completed = true;
      editor.dispose();
    });
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Result');
    await tester.tap(find.text('Accept'));
    await tester.pump();
    await tester.pump();
    expect(await result, 'Result');
    await completion;
    expect(completed, isTrue);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced sheets retain their result and dismiss without ticks', (
    tester,
  ) async {
    final reduced = ValueNotifier(true);
    addTearDown(reduced.dispose);
    await tester.pumpWidget(
      _harness(const Text('Open sheet'), reducedMotion: reduced),
    );
    final result = showMotionBottomSheet<String>(
      context: tester.element(find.text('Open sheet')),
      builder: (context) => SizedBox(
        height: 200,
        child: TextButton(
          onPressed: () => Navigator.of(context).pop('selected'),
          child: const Text('Select'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Select'));
    await tester.pump();
    await tester.pump();
    expect(await result, 'selected');
    expect(find.text('Select'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'MotionPageRoute uses zero duration under reduced motion and avoids double easing',
    (tester) async {
      final reduced = ValueNotifier(true);
      final navigator = GlobalKey<NavigatorState>();
      addTearDown(reduced.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: ThemeData(
            platform: TargetPlatform.android,
            pageTransitionsTheme: AppMotion.pageTransitions,
          ),
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reduced,
            builder: (context, value, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: value),
              child: child!,
            ),
          ),
          home: const Scaffold(body: Text('Root page')),
        ),
      );

      final route = MotionPageRoute<String>(
        builder: (_) => const Scaffold(body: Text('Next page')),
      );
      final pushed = navigator.currentState!.push(route);
      await tester.pump();
      expect(route.transitionDuration, Duration.zero);
      expect(route.reverseTransitionDuration, Duration.zero);
      expect(find.text('Next page'), findsOneWidget);
      expect(find.text('Root page'), findsNothing);

      navigator.currentState!.pop('done');
      await tester.pump();
      expect(await pushed, 'done');
      expect(find.text('Next page'), findsNothing);
      expect(find.text('Root page'), findsOneWidget);

      reduced.value = false;
      await tester.pump();
      final animatedRoute = MotionPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Animated page')),
      );
      navigator.currentState!.push(animatedRoute);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final transition = tester.widget<DualTransitionBuilder>(
        find
            .ancestor(
              of: find.text('Animated page'),
              matching: find.byType(DualTransitionBuilder),
            )
            .last,
      );
      expect(identical(transition.animation, animatedRoute.animation), isTrue);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'MotionSwitcher and MotionSize preserve child state across live reduced motion flips',
    (tester) async {
      final reduced = ValueNotifier(false);
      final switcherChild = ValueNotifier<String>('one');
      addTearDown(reduced.dispose);
      addTearDown(switcherChild.dispose);

      await tester.pumpWidget(
        _harness(
          Column(
            children: [
              const MotionSize(
                duration: AppMotion.standard,
                child: _CounterRow(id: 'size', onMount: _noop),
              ),
              ValueListenableBuilder<String>(
                valueListenable: switcherChild,
                builder: (context, label, _) => MotionSwitcher(
                  animateSize: true,
                  child: _CounterRow(
                    key: ValueKey(label),
                    id: 'switch-$label',
                    onMount: _noop,
                  ),
                ),
              ),
            ],
          ),
          reducedMotion: reduced,
        ),
      );

      await tester.tap(find.text('Increment size'));
      await tester.tap(find.text('Increment switch-one'));
      await tester.pump();
      expect(find.text('size count: 1'), findsOneWidget);
      expect(find.text('switch-one count: 1'), findsOneWidget);

      reduced.value = true;
      await tester.pump();
      expect(find.text('size count: 1'), findsOneWidget);
      expect(find.text('switch-one count: 1'), findsOneWidget);

      reduced.value = false;
      await tester.pump();
      expect(find.text('size count: 1'), findsOneWidget);
      expect(find.text('switch-one count: 1'), findsOneWidget);

      // Rapidly switch A -> B -> C mid-transition with keyed outgoing wrappers.
      switcherChild.value = 'two';
      await tester.pump(const Duration(milliseconds: 40));
      switcherChild.value = 'three';
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pumpAndSettle();
      expect(find.text('switch-three count: 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'showMotionDialog propagates caller Directionality and MediaQuery without subscribing caller',
    (tester) async {
      var callerBuilds = 0;
      final reduced = ValueNotifier(false);
      addTearDown(reduced.dispose);
      late BuildContext callerContext;
      TextDirection? dialogDirection;
      double? dialogTextScale;
      final probe = _StaticCallerProbe(
        onBuild: (ctx) {
          callerBuilds++;
          callerContext = ctx;
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => ValueListenableBuilder<bool>(
            valueListenable: reduced,
            child: child,
            builder: (context, isReduced, inner) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: isReduced),
              child: inner!,
            ),
          ),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: probe,
              ),
            ),
          ),
        ),
      );
      expect(callerBuilds, 1);

      final dialogFuture = showMotionDialog<String>(
        context: callerContext,
        useRootNavigator: true,
        builder: (context) {
          dialogDirection = Directionality.of(context);
          dialogTextScale = MediaQuery.textScalerOf(context).scale(10);
          return AlertDialog(
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop('ok'),
                child: const Text('Close'),
              ),
            ],
          );
        },
      );
      await tester.pumpAndSettle();
      expect(dialogDirection, TextDirection.rtl);
      expect(dialogTextScale, 20);

      // Toggling disableAnimations must not rebuild caller via constructor subscription.
      final buildsBeforeFlip = callerBuilds;
      reduced.value = true;
      await tester.pump();
      expect(callerBuilds, buildsBeforeFlip);

      await tester.tap(find.text('Close'));
      await tester.pump();
      expect(await dialogFuture, 'ok');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionPress resets hover on disable/reduced motion, respects TickerMode, and handles IconButton.onLongPress',
    (tester) async {
      final reduced = ValueNotifier(false);
      final tickers = ValueNotifier(true);
      addTearDown(reduced.dispose);
      addTearDown(tickers.dispose);
      const pressKey = ValueKey('hover-press');
      const iconKey = ValueKey('icon-long-press');

      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<bool>(
            valueListenable: tickers,
            builder: (context, enabled, _) => TickerMode(
              enabled: enabled,
              child: Column(
                children: [
                  MotionPress(
                    key: pressKey,
                    child: ElevatedButton(
                      onPressed: () {},
                      child: const Text('Hover me'),
                    ),
                  ),
                  MotionPress(
                    key: iconKey,
                    child: IconButton(
                      onPressed: null,
                      onLongPress: () {},
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ],
              ),
            ),
          ),
          reducedMotion: reduced,
        ),
      );

      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.addPointer());
      await tester.sendEventToBinding(
        pointer.hover(tester.getCenter(find.text('Hover me'))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, pressKey), lessThan(1));

      // Flip reduced motion on -> scale settles to 1 and hover is cleared.
      reduced.value = true;
      await tester.pump();
      expect(_pressScale(tester, pressKey), 1);

      // Flip reduced motion back off without onExit -> must not spring back to hover.
      reduced.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, pressKey), 1);

      // With TickerMode disabled, pointer down must not start a spring ticker.
      tickers.value = false;
      await tester.pump();
      final disabledGesture = await tester.startGesture(
        tester.getCenter(find.text('Hover me')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, pressKey), 1);
      await disabledGesture.up();

      // IconButton with onLongPress != null is treated as enabled by MotionPress.
      tickers.value = true;
      await tester.pump();
      final iconGesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.add)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_pressScale(tester, iconKey), lessThan(1));
      await iconGesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('MotionSliverList asserts unique keys in debug mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        CustomScrollView(
          slivers: [
            MotionSliverList<String>(
              items: const ['dup', 'dup'],
              itemKey: (item) => item,
              itemBuilder: (context, item, _) => Text(item),
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isA<FlutterError>());
  });

  testWidgets('MotionSliverList prunes stale measured heights on removal', (
    tester,
  ) async {
    final rows = ValueNotifier<List<(String, double)>>([
      ('a', 40),
      ('b', 120),
      ('c', 40),
    ]);
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      _harness(
        ValueListenableBuilder<List<(String, double)>>(
          valueListenable: rows,
          builder: (context, items, _) => CustomScrollView(
            slivers: [
              MotionSliverList<(String, double)>(
                items: items,
                itemKey: (item) => item.$1,
                itemBuilder: (context, item, _) =>
                    SizedBox(height: item.$2, child: Text('Item ${item.$1}')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Remove 'b' (120px) and verify clean exit, then re-insert 'b' at 30px and relocate.
    rows.value = [('a', 40), ('c', 40)];
    await tester.pumpAndSettle();
    rows.value = [('a', 40), ('b', 30), ('c', 40)];
    await tester.pumpAndSettle();
    rows.value = [('b', 30), ('a', 40), ('c', 40)];
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      find.byWidgetPredicate((w) => w is SizedBox && w.height == 120),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate((w) => w is SizedBox && w.height == 30),
      findsAtLeastNWidgets(1),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('Item b')).height, 30);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'MotionShimmer paints visible highlight in light and dark themes',
    (tester) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: const Scaffold(
              body: Center(
                child: SizedBox(
                  width: 120,
                  height: 40,
                  child: MotionShimmer(child: SizedBox.expand()),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final customPaint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(MotionShimmer),
            matching: find.byType(CustomPaint),
          ),
        );
        final painter = customPaint.foregroundPainter!;
        final bytes = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 120, 40));
          painter.paint(canvas, const Size(120, 40));
          final picture = recorder.endRecording();
          final image = await picture.toImage(120, 40);
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            );
            return data!.buffer.asUint8List();
          } finally {
            image.dispose();
            picture.dispose();
          }
        });
        var maxAlpha = 0;
        var hasDarkTint = false;
        for (var i = 0; i < bytes!.length; i += 4) {
          final a = bytes[i + 3];
          if (a > maxAlpha) maxAlpha = a;
          if (a > 0 && bytes[i] < 128) hasDarkTint = true;
        }
        expect(maxAlpha, greaterThan(0), reason: 'Visible in $brightness');
        if (brightness == Brightness.light) {
          expect(
            hasDarkTint,
            isTrue,
            reason: 'Light mode shimmer must not be invisible white-on-white.',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'MotionPress ignores MouseRegion.onExit after the widget unmounts',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          const Center(
            child: MotionPress(
              child: SizedBox(width: 100, height: 48, child: Text('Press')),
            ),
          ),
        ),
      );
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        pointer.hover(tester.getCenter(find.text('Press'))),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionSliverList handles reversals, front removals, and interleaved relocations without losing row state',
    (tester) async {
      final rows = ValueNotifier<List<String>>(['a', 'b', 'c', 'd', 'e']);
      final mounts = <String, int>{};
      addTearDown(rows.dispose);

      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<List<String>>(
            valueListenable: rows,
            builder: (context, items, _) => CustomScrollView(
              slivers: [
                MotionSliverList<String>(
                  items: items,
                  itemKey: (item) => item,
                  itemBuilder: (context, item, _) => _CounterRow(
                    key: ValueKey('counter-$item'),
                    id: item,
                    onMount: () => mounts.update(
                      item,
                      (count) => count + 1,
                      ifAbsent: () => 1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Increment b'));
      await tester.tap(find.text('Increment e'));
      await tester.pump();
      expect(find.text('b count: 1'), findsOneWidget);
      expect(find.text('e count: 1'), findsOneWidget);

      // Front removal ('a'), middle removal ('c'), new insertion ('x'), and relocation ('e' before 'd').
      rows.value = ['e', 'b', 'x', 'd'];
      await tester.pumpAndSettle();
      expect(find.text('a count: 0'), findsNothing);
      expect(find.text('c count: 0'), findsNothing);
      expect(find.text('e count: 1'), findsOneWidget);
      expect(find.text('b count: 1'), findsOneWidget);
      expect(find.text('x count: 0'), findsOneWidget);
      expect(find.text('d count: 0'), findsOneWidget);
      expect(mounts['e'], 1);
      expect(mounts['b'], 1);
      expect(mounts['d'], 1);
      expect(mounts['x'], 1);

      // Full reversal while preserving state.
      rows.value = ['d', 'x', 'b', 'e'];
      await tester.pumpAndSettle();
      expect(find.text('e count: 1'), findsOneWidget);
      expect(find.text('b count: 1'), findsOneWidget);
      expect(mounts['e'], 1);
      expect(mounts['b'], 1);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MotionSliverList scales across large reversals and front removals under reduced motion',
    (tester) async {
      final initial = List<String>.generate(500, (i) => 'item-$i');
      final rows = ValueNotifier<List<String>>(initial);
      final reduced = ValueNotifier(true);
      addTearDown(rows.dispose);
      addTearDown(reduced.dispose);

      await tester.pumpWidget(
        _harness(
          ValueListenableBuilder<List<String>>(
            valueListenable: rows,
            builder: (context, items, _) => CustomScrollView(
              slivers: [
                MotionSliverList<String>(
                  items: items,
                  itemKey: (item) => item,
                  itemBuilder: (context, item, _) =>
                      SizedBox(height: 40, child: Text(item)),
                ),
              ],
            ),
          ),
          reducedMotion: reduced,
        ),
      );
      await tester.pump();

      // Remove first 150 items, prepend 100 new items, and reverse the remaining 350 items.
      rows.value = [
        for (var i = 0; i < 100; i++) 'new-$i',
        for (var i = 499; i >= 150; i--) 'item-$i',
      ];
      await tester.pump();
      await tester.pump();
      expect(find.text('new-0'), findsOneWidget);
      expect(find.text('item-0'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}

void _noop() {}

class _StaticCallerProbe extends StatelessWidget {
  const _StaticCallerProbe({required this.onBuild});
  final void Function(BuildContext context) onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild(context);
    return const Scaffold(body: Text('Scoped host'));
  }
}

class _TickingProbe extends StatefulWidget {
  const _TickingProbe({super.key});

  @override
  State<_TickingProbe> createState() => _TickingProbeState();
}

class _TickingProbeState extends State<_TickingProbe>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int ticks = 0;
  int remembered = 0;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 150),
          )
          ..addListener(() => ticks++)
          ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 10, height: 10);
}

class _RememberedPage extends StatefulWidget {
  const _RememberedPage({super.key});

  @override
  State<_RememberedPage> createState() => _RememberedPageState();
}

class _RememberedPageState extends State<_RememberedPage> {
  int remembered = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        Text('Remembered: $remembered'),
        TextButton(
          onPressed: () => setState(() => remembered++),
          child: const Text('Remember'),
        ),
      ],
    ),
  );
}

class _CounterRow extends StatefulWidget {
  const _CounterRow({super.key, required this.id, required this.onMount});

  final String id;
  final VoidCallback onMount;

  @override
  State<_CounterRow> createState() => _CounterRowState();
}

class _CounterRowState extends State<_CounterRow> {
  int count = 0;

  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text('${widget.id} count: $count'),
      TextButton(
        onPressed: () => setState(() => count++),
        child: Text('Increment ${widget.id}'),
      ),
    ],
  );
}
