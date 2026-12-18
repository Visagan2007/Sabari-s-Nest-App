import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/core/state/load_state.dart';

void main() {
  testWidgets('selects the oldest failure before older successful snapshots', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 10, 13);
    final aged = LoadStateController(clock: () => now)..succeed();
    final newerFailure = LoadStateController(
      clock: () => now.add(const Duration(microseconds: 2)),
    )..succeed();
    final olderFailure = LoadStateController(
      clock: () => now.add(const Duration(microseconds: 1)),
    )..succeed();
    final states = [aged, newerFailure, olderFailure];
    addTearDown(() {
      for (final state in states) {
        state.dispose();
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupedLoadStateBanner(states: states, onRetry: () async {}),
        ),
      ),
    );
    await tester.pump(const Duration(minutes: 5));
    newerFailure.fail(StateError('newer'));
    olderFailure.fail(StateError('older'));
    await tester.pump();
    expect(
      tester.widget<LoadStateBanner>(find.byType(LoadStateBanner)).state,
      same(olderFailure),
    );
    olderFailure.succeed();
    await tester.pump();
    expect(
      tester.widget<LoadStateBanner>(find.byType(LoadStateBanner)).state,
      same(newerFailure),
    );
    newerFailure.succeed();
    await tester.pump();
    expect(
      tester.widget<LoadStateBanner>(find.byType(LoadStateBanner)).state,
      same(aged),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'several aged reads share one compact notice and one guarded refresh',
    (tester) async {
      final states = List.generate(5, (_) => LoadStateController()..succeed());
      addTearDown(() {
        for (final state in states) {
          state.dispose();
        }
      });
      final refresh = Completer<void>();
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                GroupedLoadStateBanner(
                  states: states,
                  onRetry: () {
                    attempts++;
                    return refresh.future;
                  },
                ),
                const Expanded(child: Text('Dashboard content')),
              ],
            ),
          ),
        ),
      );
      expect(find.textContaining('Last updated'), findsNothing);
      await tester.pump(const Duration(minutes: 5));
      expect(find.textContaining('Last updated'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
      expect(find.textContaining('Showing saved data'), findsNothing);
      expect(
        tester.getSize(find.byType(LoadStateBanner)).height,
        lessThanOrEqualTo(56),
      );
      await tester.tap(find.text('Refresh'));
      await tester.tap(find.text('Refresh'));
      await tester.pump();
      expect(attempts, 1);
      for (final state in states) {
        state.succeed();
      }
      refresh.complete();
      await tester.pump();
      expect(find.textContaining('Last updated'), findsNothing);
      expect(find.text('Dashboard content'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'cached refresh failures take priority and initial failures stay with their read',
    (tester) async {
      final aged = LoadStateController()..succeed();
      final failed = LoadStateController()..succeed();
      final initialFailure = LoadStateController()..fail(StateError('private'));
      addTearDown(() {
        aged.dispose();
        failed.dispose();
        initialFailure.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GroupedLoadStateBanner(
              states: [aged, failed, initialFailure],
              onRetry: () async {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(minutes: 5));
      failed.fail(TimeoutException('private'));
      await tester.pump();
      expect(find.textContaining('Showing saved data'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Refresh'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      failed.succeed();
      await tester.pump();
      expect(find.textContaining('Showing saved data'), findsNothing);
      expect(find.text('Refresh'), findsOneWidget);
      expect(find.textContaining('Last updated'), findsOneWidget);
      aged.succeed();
      await tester.pump();
      expect(find.text('Refresh'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
