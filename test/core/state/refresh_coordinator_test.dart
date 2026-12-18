import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/state/refresh_coordinator.dart';
import 'package:hostel_admin/core/state/tab_activity_scope.dart';

void main() {
  group('refresh concurrency', () {
    test(
      'a burst shares the running read and queues exactly one follow-up',
      () async {
        final gates = [Completer<void>(), Completer<void>()];
        var calls = 0;
        final refresh = RefreshCoordinator(() => gates[calls++].future);
        addTearDown(refresh.dispose);
        final first = refresh.refresh();
        for (var i = 0; i < 20; i++) {
          expect(identical(refresh.refresh(), first), isTrue);
        }
        expect(calls, 1);
        gates[0].complete();
        await Future<void>.delayed(Duration.zero);
        expect(calls, 2);
        gates[1].complete();
        await first;
        expect(calls, 2);
      },
    );
    test('a failed read still runs a queued successful refresh', () async {
      final firstRead = Completer<void>();
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) await firstRead.future;
      });
      addTearDown(refresh.dispose);
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      firstRead.completeError(StateError('offline'));
      await request;
      expect(calls, 2);
    });
    test('errors propagate and a retry can succeed', () async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) throw StateError('offline');
      });
      addTearDown(refresh.dispose);
      await expectLater(refresh.refresh(), throwsStateError);
      await refresh.refresh();
      expect(calls, 2);
    });
    testWidgets('debounces events and cancels scheduled work on dispose', (
      tester,
    ) async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        calls++;
      });
      addTearDown(refresh.dispose);
      for (var i = 0; i < 20; i++) {
        refresh.schedule();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1);
      refresh.schedule();
      refresh.dispose();
      await tester.pump(const Duration(seconds: 1));
      await refresh.refresh();
      expect(calls, 1);
    });
    test('dispose prevents a queued follow-up', () async {
      final gate = Completer<void>();
      var calls = 0;
      final refresh = RefreshCoordinator(() {
        calls++;
        return gate.future;
      });
      addTearDown(refresh.dispose);
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      refresh.dispose();
      gate.complete();
      await request;
      expect(calls, 1);
    });

    testWidgets(
      'repeated bindTo/setActive calls while dirty do not starve the 300ms timer',
      (tester) async {
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        var reads = 0;
        final coordinator = RefreshCoordinator(() async => reads++);
        addTearDown(coordinator.dispose);

        final tick = ValueNotifier(0);
        addTearDown(tick.dispose);
        await tester.pumpWidget(
          ValueListenableBuilder<int>(
            valueListenable: tick,
            builder: (context, value, _) => _DependencyProbe(
              token: value,
              child: TabActivityScope(
                active: true,
                child: _BindProbe(coordinator: coordinator),
              ),
            ),
          ),
        );

        coordinator.schedule();
        await tester.pump(const Duration(milliseconds: 100));
        tick.value = 1;
        await tester.pump();
        expect(reads, 0);

        await tester.pump(const Duration(milliseconds: 100));
        tick.value = 2;
        await tester.pump();
        expect(reads, 0);

        await tester.pump(const Duration(milliseconds: 100));
        expect(reads, 1);
      },
    );

    testWidgets(
      'brief inactive does not refetch while paused, hidden, and detached mark dirty',
      (tester) async {
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        var reads = 0;
        final coordinator = RefreshCoordinator(() async => reads++);
        addTearDown(coordinator.dispose);

        await tester.pumpWidget(
          TabActivityScope(
            active: true,
            child: _BindProbe(coordinator: coordinator),
          ),
        );

        // Brief inactive -> resumed without backgrounding should not refetch.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(reads, 0);

        // Events scheduled while inactive must still flush once resumed.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        coordinator.schedule();
        await tester.pump(const Duration(milliseconds: 350));
        expect(reads, 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(reads, 1);

        var expected = 1;
        for (final backgroundState in [
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.detached,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(backgroundState);
          await tester.pump(const Duration(milliseconds: 350));
          expect(reads, expected);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump(const Duration(milliseconds: 300));
          expected++;
          expect(reads, expected);
        }
      },
    );
  });
}

class _DependencyProbe extends InheritedWidget {
  const _DependencyProbe({required this.token, required super.child});
  final int token;

  @override
  bool updateShouldNotify(_DependencyProbe oldWidget) =>
      token != oldWidget.token;
}

class _BindProbe extends StatefulWidget {
  const _BindProbe({required this.coordinator});
  final RefreshCoordinator coordinator;

  @override
  State<_BindProbe> createState() => _BindProbeState();
}

class _BindProbeState extends State<_BindProbe> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.dependOnInheritedWidgetOfExactType<_DependencyProbe>();
    widget.coordinator.bindTo(context);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
