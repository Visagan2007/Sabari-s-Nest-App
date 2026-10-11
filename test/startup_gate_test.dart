import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/startup_gate.dart';

void main() {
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
    expect(accountScreenBuilds, 0);
    expect(backgroundStarts, 0);

    account.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Account ready'), findsOneWidget);
    expect(backgroundStarts, 1);
    expect(notifications.isCompleted, isFalse);

    await tester.pump();
    expect(backgroundStarts, 1);
    notifications.complete();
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
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(starts, 2);
    expect(find.text('Account ready'), findsOneWidget);
  });
}
