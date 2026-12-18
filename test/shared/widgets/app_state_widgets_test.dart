import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/onesignal_manager.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'NotificationPermissionNotice passes fallbackToSettings: true and spaces button',
    (tester) async {
      final permissionArgs = <bool>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      void mockChannel(
        String name,
        Future<Object?> Function(MethodCall) handler,
      ) {
        final channel = MethodChannel(name);
        messenger.setMockMethodCallHandler(channel, handler);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }

      mockChannel('OneSignal', (_) async => null);
      mockChannel('OneSignal#debug', (_) async => null);
      mockChannel('OneSignal#inappmessages', (_) async => null);
      mockChannel('OneSignal#user', (_) async => null);
      mockChannel('OneSignal#pushsubscription', (_) async => null);
      mockChannel('OneSignal#notifications', (call) async {
        if (call.method == 'OneSignal#permission') return false;
        if (call.method == 'OneSignal#requestPermission') {
          final args = Map<Object?, Object?>.from(call.arguments as Map);
          permissionArgs.add(args['fallbackToSettings'] as bool);
          return true;
        }
        return null;
      });

      final manager = OneSignalManager.forTesting(
        supported: true,
        currentUserId: () => null,
      );
      await tester.runAsync(() async {
        await manager.initialize('app-id');
        await Future<void>.delayed(Duration.zero);
      });
      permissionArgs.clear();
      manager.permissionGranted.value = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NotificationPermissionNotice(manager: manager)),
        ),
      );
      await tester.pumpAndSettle();

      final bodyBottom = tester
          .getBottomLeft(find.textContaining('allow notifications for Sabari'))
          .dy;
      final buttonTop = tester.getTopLeft(find.byType(TextButton)).dy;
      expect(buttonTop - bodyBottom, greaterThanOrEqualTo(8));

      await tester.tap(find.text('Enable notifications'));
      await tester.pumpAndSettle();

      expect(permissionArgs, [true]);
      expect(manager.permissionGranted.value, isTrue);
    },
  );

  testWidgets(
    'NotificationPermissionNotice shows settings fallback when push unavailable',
    (tester) async {
      final manager = OneSignalManager.forTesting(
        supported: false,
        currentUserId: () => null,
      )..permissionGranted.value = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NotificationPermissionNotice(manager: manager)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Enable notifications'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('We could not open notification settings.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AppFailureView fires onSessionExpired once per failure transition, not on rebuilds',
    (tester) async {
      var expiredCount = 0;
      var tick = 0;
      Object error = const AppSessionExpiredException();
      late StateSetter updateHarness;

      await tester.pumpWidget(
        MaterialApp(
          home: AppSessionActions(
            onSignInAgain: () async {},
            onSessionExpired: () => expiredCount++,
            child: StatefulBuilder(
              builder: (context, setState) {
                updateHarness = setState;
                return Scaffold(
                  body: Column(
                    children: [
                      Text('Tick $tick'),
                      Expanded(child: AppFailureView(error: error)),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(expiredCount, 1);

      updateHarness(() => tick++);
      await tester.pump();
      updateHarness(() => tick++);
      await tester.pump();
      expect(expiredCount, 1);

      updateHarness(() => error = TimeoutException('transient'));
      await tester.pump();
      expect(expiredCount, 1);

      updateHarness(() => error = const AppSessionExpiredException());
      await tester.pump();
      expect(expiredCount, 2);
    },
  );

  testWidgets('LoadStateBanner omits empty Align and labels busy spinner', (
    tester,
  ) async {
    final completer = Completer<void>();
    final state = LoadStateController()..succeed();
    state.fail(TimeoutException('timeout'));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            child: LoadStateBanner(
              state: state,
              onRetry: () => completer.future,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final actionAlign = find.byWidgetPredicate(
      (w) => w is Align && w.alignment == AlignmentDirectional.centerEnd,
    );
    expect(actionAlign, findsOneWidget);
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();

    final spinner = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(spinner.semanticsLabel, isNotNull);
    expect(spinner.semanticsLabel, isNotEmpty);

    completer.complete();
    await tester.pumpAndSettle();

    state.begin();
    await tester.pump();
    expect(
      find.descendant(of: find.byType(LoadStateBanner), matching: actionAlign),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });

  testWidgets(
    'GroupedLoadStateBanner reuses merged listenable across parent rebuilds',
    (tester) async {
      final s1 = LoadStateController()..succeed();
      final s2 = LoadStateController()..succeed();
      var buildTick = 0;
      late StateSetter updateHarness;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              updateHarness = setState;
              return Scaffold(
                body: Column(
                  children: [
                    Text('Tick $buildTick'),
                    GroupedLoadStateBanner(
                      states: [s1, s2],
                      onRetry: () async {},
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );

      final firstListenable = tester
          .widget<ListenableBuilder>(
            find.descendant(
              of: find.byType(GroupedLoadStateBanner),
              matching: find.byType(ListenableBuilder),
            ),
          )
          .listenable;

      updateHarness(() => buildTick++);
      await tester.pump();

      final secondListenable = tester
          .widget<ListenableBuilder>(
            find.descendant(
              of: find.byType(GroupedLoadStateBanner),
              matching: find.byType(ListenableBuilder),
            ),
          )
          .listenable;

      expect(identical(firstListenable, secondListenable), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      s1.dispose();
      s2.dispose();
    },
  );
}
