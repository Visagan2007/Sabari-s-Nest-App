import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/state/refresh_coordinator.dart';

void main() {
  group('refresh concurrency', () {
    test(
      'a burst shares the running read and queues exactly one follow-up',
      () async {
        final gates = [Completer<void>(), Completer<void>()];
        var calls = 0;
        final refresh = RefreshCoordinator(() => gates[calls++].future);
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
        refresh.dispose();
      },
    );
    test('a failed read still runs a queued successful refresh', () async {
      final firstRead = Completer<void>();
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) await firstRead.future;
      });
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      firstRead.completeError(StateError('offline'));
      await request;
      expect(calls, 2);
      refresh.dispose();
    });
    test('errors propagate and a retry can succeed', () async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        if (++calls == 1) throw StateError('offline');
      });
      await expectLater(refresh.refresh(), throwsStateError);
      await refresh.refresh();
      expect(calls, 2);
      refresh.dispose();
    });
    testWidgets('debounces events and cancels scheduled work on dispose', (
      tester,
    ) async {
      var calls = 0;
      final refresh = RefreshCoordinator(() async {
        calls++;
      });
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
      final request = refresh.refresh();
      unawaited(refresh.refresh());
      refresh.dispose();
      gate.complete();
      await request;
      expect(calls, 1);
    });
  });
}
