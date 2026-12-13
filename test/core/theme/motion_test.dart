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
