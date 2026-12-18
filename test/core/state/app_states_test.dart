import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/app/auth_session_state.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Safe failure classification', () {
    test('transport errors only say offline when no interface is known', () {
      final error = http.ClientException('private service URL');
      expect(AppFailure.from(error).kind, FailureKind.connection);
      expect(AppFailure.from(error, offline: true).kind, FailureKind.offline);
      expect(
        AppFailure.from(TimeoutException('private details')).kind,
        FailureKind.timeout,
      );
    });

    test('access denial is not relabelled as offline', () {
      const error = PostgrestException(message: 'secret', code: '42501');
      expect(
        AppFailure.from(error, offline: true).kind,
        FailureKind.permission,
      );
      expect(AppFailure.from(error).canRetry, isFalse);
    });

    test('SDK session expiry and JWT failures require sign-in', () {
      for (final error in [
        const AppSessionExpiredException(),
        AuthSessionMissingException(),
        const AuthException('secret', code: 'session_expired'),
        const AuthException('secret', code: 'session_missing'),
        const PostgrestException(message: 'secret', code: 'PGRST301'),
        const StorageException('secret', statusCode: '401'),
      ]) {
        expect(AppFailure.from(error).requiresSignIn, isTrue);
      }
    });

    test('invalid sign-in credentials remain a correctable form error', () {
      final failure = AppFailure.from(
        const AuthException(
          'private details',
          code: 'invalid_credentials',
          statusCode: '400',
        ),
      );
      expect(failure.kind, FailureKind.validation);
      expect(failure.requiresSignIn, isFalse);
      expect(failure.message, contains('email and password'));
    });

    test(
      'permission rejection gives settings guidance without raw messages',
      () {
        final failure = AppFailure.from(
          PlatformException(
            code: 'photo_access_denied',
            message: 'private native details',
          ),
        );
        expect(failure.kind, FailureKind.devicePermission);
        expect(failure.message, contains('Settings'));
        expect(failure.message, isNot(contains('private')));
      },
    );

    test('server and conflicts have different next steps', () {
      expect(
        AppFailure.from(
          const PostgrestException(message: 'secret', code: '429'),
        ).title,
        'Please wait before retrying',
      );
      expect(
        AppFailure.from(
          const PostgrestException(message: 'secret', code: '503'),
        ).kind,
        FailureKind.server,
      );
      expect(
        AppFailure.from(
          const PostgrestException(message: 'secret', code: '23505'),
        ).kind,
        FailureKind.conflict,
      );
      expect(
        AppFailure.from(StateError('secret'), fallback: 'Safe text').message,
        'Safe text',
      );
    });
  });

  testWidgets('slow read becomes ready and ages without polling', (
    tester,
  ) async {
    final state = LoadStateController();
    addTearDown(state.dispose);
    state.begin();
    expect(state.isSlow, isFalse);
    await tester.pump(const Duration(seconds: 4));
    expect(state.isSlow, isTrue);
    state.succeed();
    expect(state.phase, LoadPhase.ready);
    expect(state.isSlow, isFalse);
    expect(state.isStale, isFalse);
    await tester.pump(const Duration(minutes: 5));
    expect(state.isStale, isTrue);
  });

  testWidgets('refresh failure retains the successful empty snapshot', (
    tester,
  ) async {
    final state = LoadStateController()..succeed(empty: true);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LoadStateView(
              state: state,
              onRetry: () async {},
              empty: const Text('No tickets yet'),
              child: const Text('Ticket list'),
            ),
          ),
        ),
      );
      state.begin();
      await tester.pump();
      expect(find.text('No tickets yet'), findsOneWidget);
      expect(find.text('Refreshing…'), findsNothing);
      state.fail(TimeoutException('secret'));
      await tester.pump();
      expect(find.text('No tickets yet'), findsOneWidget);
      expect(find.textContaining('Showing saved data'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('restored data is labeled while the network read is pending', (
    tester,
  ) async {
    final state = LoadStateController()..begin();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: LoadStateView(
            state: state,
            onRetry: () async {},
            child: const Text('Saved room'),
          ),
        ),
      );
      state.seedCached();
      await tester.pump();
      expect(state.isRefreshing, isTrue);
      expect(find.text('Saved room'), findsOneWidget);
      expect(find.text('Showing saved data.'), findsOneWidget);

      state.fail(const AppPermissionDeniedException());
      state.seedCached();
      await tester.pump();
      expect(state.hasCachedSnapshot, isFalse);
      expect(find.text('Saved room'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('revoked permissions hide cached protected content', (
    tester,
  ) async {
    final state = LoadStateController()..succeed();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LoadStateView(
              state: state,
              onRetry: () async {},
              showCachedBanner: false,
              child: const Text('Protected data'),
            ),
          ),
        ),
      );
      expect(find.text('Protected data'), findsOneWidget);
      state.fail(const AppPermissionDeniedException());
      await tester.pump();
      expect(find.text('Protected data'), findsNothing);
      expect(find.text('Access denied'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('repeated background refreshes keep cached content in place', (
    tester,
  ) async {
    final state = LoadStateController()..succeed();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LoadStateView(
              state: state,
              onRetry: () async {},
              child: const Center(child: Text('Saved payment balance')),
            ),
          ),
        ),
      );
      final position = tester.getTopLeft(find.text('Saved payment balance'));
      for (var attempt = 0; attempt < 3; attempt++) {
        state.begin();
        await tester.pump(const Duration(seconds: 4));
        expect(state.isSlow, isTrue);
        expect(find.text('Saved payment balance'), findsOneWidget);
        expect(tester.getTopLeft(find.text('Saved payment balance')), position);
        expect(
          find.textContaining(RegExp('refreshing', caseSensitive: false)),
          findsNothing,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        state.succeed();
        await tester.pump();
        expect(tester.getTopLeft(find.text('Saved payment balance')), position);
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('nested cached reads share one app-wide offline notice', (
    tester,
  ) async {
    var offline = true;
    final connection = AppConnectivity(
      check: () async => [
        offline ? ConnectivityResult.none : ConnectivityResult.wifi,
      ],
      changes: const Stream.empty(),
    );
    final profile = LoadStateController()..succeed();
    final payments = LoadStateController()..succeed();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: ConnectivityStatusHost(
            connectivity: connection,
            child: Scaffold(
              body: LoadStateView(
                state: profile,
                onRetry: () async {},
                showCachedBanner: false,
                child: LoadStateView(
                  state: payments,
                  onRetry: () async {},
                  child: const Text('Saved payment balance'),
                ),
              ),
            ),
          ),
        ),
      );
      await connection.recheck();
      await tester.pump();
      profile.fail(http.ClientException('private details'));
      payments.fail(http.ClientException('private details'));
      await tester.pump();
      expect(find.textContaining('No internet. Connect to'), findsOneWidget);
      expect(find.byIcon(Icons.wifi_off), findsOneWidget);
      expect(find.textContaining('Showing saved data'), findsNothing);
      expect(find.text('Saved payment balance'), findsOneWidget);

      offline = false;
      await connection.recheck();
      await tester.pump();
      expect(find.textContaining('No internet. Connect to'), findsNothing);
      expect(find.textContaining('Showing saved data'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(payments.error, isNotNull);
      expect(find.text('Saved payment balance'), findsOneWidget);
      payments.succeed();
      await tester.pump();
      expect(find.textContaining('Showing saved data'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      profile.dispose();
      payments.dispose();
      connection.dispose();
    }
  });

  testWidgets('hidden cached banners retain initial slow loading and retry', (
    tester,
  ) async {
    final state = LoadStateController()..begin();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LoadStateView(
              state: state,
              onRetry: () async {},
              showCachedBanner: false,
              child: const Text('Payment balance'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.textContaining('taking longer than expected'),
        findsOneWidget,
      );
      expect(find.text('Payment balance'), findsNothing);
      state.fail(TimeoutException('private details'));
      await tester.pump();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('private details'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('a new account/query resets the cached snapshot', (tester) async {
    final state = LoadStateController()..succeed(empty: true);
    addTearDown(state.dispose);
    state.reset();
    expect(state.hasLoaded, isFalse);
    expect(state.wasEmpty, isFalse);
    expect(state.lastUpdated, isNull);
  });

  testWidgets('fail cancels stale timer and clears empty flag on auth loss', (
    tester,
  ) async {
    final state = LoadStateController(staleAfter: const Duration(minutes: 5))
      ..succeed(empty: true);
    addTearDown(state.dispose);
    var notifications = 0;
    state.addListener(() => notifications++);

    state.fail(TimeoutException('transient'));
    expect(notifications, 1);
    expect(state.isStale, isTrue);

    // The stale timer must already be cancelled so it does not fire later.
    await tester.pump(const Duration(minutes: 5));
    expect(notifications, 1);

    state.succeed(empty: true);
    notifications = 0;
    state.fail(const AppPermissionDeniedException());
    expect(notifications, 1);
    expect(state.hasLoaded, isFalse);
    expect(state.hasCachedSnapshot, isFalse);
    expect(state.wasEmpty, isFalse);
    expect(state.lastUpdated, isNull);
    expect(state.isStale, isFalse);

    await tester.pump(const Duration(minutes: 5));
    expect(notifications, 1);
  });

  testWidgets('retry button guards overlapping requests', (tester) async {
    final retry = Completer<void>();
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppFailureView(
            error: TimeoutException('secret'),
            onRetry: () {
              attempts++;
              return retry.future;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(attempts, 1);
    retry.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('session failure supplies the sign-in action', (tester) async {
    var recoveries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AppSessionActions(
          onSignInAgain: () async {
            recoveries++;
          },
          child: const Scaffold(
            body: AppFailureView(error: AppSessionExpiredException()),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sign in again'));
    await tester.pump();
    expect(recoveries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uncertain writes advise refresh instead of blind retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showActionFailure(context, TimeoutException('secret')),
              child: const Text('Submit'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Submit'));
    await tester.pump();
    expect(find.textContaining('Could not confirm the result'), findsOneWidget);
    expect(find.textContaining('refresh before trying again'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failure and stale views fit narrow large-text RTL layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = LoadStateController()..succeed();
    state.fail(TimeoutException('secret'));
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(2.5),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: LoadStateView(
                  state: state,
                  onRetry: () async {},
                  child: const Text('Saved data'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  group('Connectivity observations', () {
    test(
      'an observation failure clears a previously known offline state',
      () async {
        var failCheck = false;
        final changes = StreamController<List<ConnectivityResult>>(sync: true);
        final connection = AppConnectivity(
          check: () async {
            if (failCheck) throw StateError('secret');
            return [ConnectivityResult.none];
          },
          changes: changes.stream,
        )..start();
        await connection.recheck();
        expect(connection.isOffline, isTrue);
        failCheck = true;
        await connection.recheck();
        expect(connection.availability, NetworkAvailability.unknown);
        changes.add([ConnectivityResult.none]);
        changes.addError(StateError('observation unavailable'));
        expect(connection.availability, NetworkAvailability.unknown);
        connection.dispose();
        await changes.close();
      },
    );

    test('empty observation and plugin failure do not mean offline', () async {
      final connection = AppConnectivity(
        check: () async => [],
        changes: const Stream.empty(),
      );
      await connection.recheck();
      expect(connection.availability, NetworkAvailability.unknown);
      connection.dispose();
      final failed = AppConnectivity(
        check: () async => throw StateError('secret'),
        changes: const Stream.empty(),
      );
      await failed.recheck();
      expect(failed.availability, NetworkAvailability.unknown);
      failed.dispose();
    });

    test('newer interface change beats a late startup check', () async {
      final check = Completer<List<ConnectivityResult>>();
      final changes = StreamController<List<ConnectivityResult>>(sync: true);
      final connection = AppConnectivity(
        check: () => check.future,
        changes: changes.stream,
      )..start();
      changes.add([ConnectivityResult.wifi]);
      check.complete([ConnectivityResult.none]);
      await connection.recheck();
      expect(connection.availability, NetworkAvailability.available);
      changes.add([ConnectivityResult.none]);
      expect(connection.isOffline, isTrue);
      connection.dispose();
      await changes.close();
    });

    test('parallel checks share one platform request', () async {
      var calls = 0;
      final check = Completer<List<ConnectivityResult>>();
      final connection = AppConnectivity(
        check: () {
          calls++;
          return check.future;
        },
        changes: const Stream.empty(),
      );
      final first = connection.recheck();
      final second = connection.recheck();
      expect(calls, 1);
      check.complete([ConnectivityResult.mobile]);
      await Future.wait([first, second]);
      expect(connection.isOffline, isFalse);
      connection.dispose();
    });

    test('recheck clears _inFlight before notifying listeners and runs one queued follow-up', () async {
      var calls = 0;
      final firstCheck = Completer<List<ConnectivityResult>>();
      final secondCheck = Completer<List<ConnectivityResult>>();
      final thirdCheck = Completer<List<ConnectivityResult>>();
      final connection = AppConnectivity(
        check: () {
          calls++;
          if (calls == 1) return firstCheck.future;
          if (calls == 2) return secondCheck.future;
          return thirdCheck.future;
        },
        changes: const Stream.empty(),
      );

      Future<void>? listenerRecheck;
      connection.addListener(() {
        if (calls == 1 && listenerRecheck == null) {
          // A listener reacting to the first result must get a fresh check,
          // not the stale completing _inFlight future.
          listenerRecheck = connection.recheck();
        }
      });

      final first = connection.recheck();
      final queuedA = connection.recheck(force: true);
      final queuedB = connection.recheck(force: true);
      expect(calls, 1);

      firstCheck.complete([ConnectivityResult.none]);
      secondCheck.complete([ConnectivityResult.wifi]);
      await Future.wait([first, queuedA, queuedB]);
      expect(calls, 2);
      expect(connection.availability, NetworkAvailability.available);
      expect(listenerRecheck, isNotNull);
      expect(identical(listenerRecheck, first), isFalse);

      // Verify a second queued follow-up without listener interference runs
      // exactly one follow-up call after multiple overlapping forced rechecks.
      final fourthCheck = Completer<List<ConnectivityResult>>();
      final fifthCheck = Completer<List<ConnectivityResult>>();
      var seqCalls = 0;
      final seq = AppConnectivity(
        check: () {
          seqCalls++;
          return seqCalls == 1 ? fourthCheck.future : fifthCheck.future;
        },
        changes: const Stream.empty(),
      );
      final a = seq.recheck();
      final b = seq.recheck(force: true);
      final c = seq.recheck(force: true);
      expect(seqCalls, 1);
      fourthCheck.complete([ConnectivityResult.none]);
      fifthCheck.complete([ConnectivityResult.wifi]);
      await Future.wait([a, b, c]);
      expect(seqCalls, 2);
      expect(seq.availability, NetworkAvailability.available);
      seq.dispose();
      connection.dispose();
    });

    testWidgets(
      'ConnectivityStatusHost safely handles pre-disposed, swapped, and resumed connectivity',
      (tester) async {
        final disposed = AppConnectivity(
          check: () async => [ConnectivityResult.wifi],
          changes: const Stream.empty(),
        )..dispose();
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: disposed,
              child: const Text('Child'),
            ),
          ),
        );
        expect(find.text('Child'), findsOneWidget);

        var resumeCalls = 0;
        final firstGate = Completer<List<ConnectivityResult>>();
        final active = AppConnectivity(
          check: () {
            resumeCalls++;
            return resumeCalls == 1
                ? firstGate.future
                : Future.value([ConnectivityResult.wifi]);
          },
          changes: const Stream.empty(),
        );
        addTearDown(active.dispose);
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: active,
              child: const Text('Child'),
            ),
          ),
        );
        expect(resumeCalls, 1);

        // Resuming while initial check is in flight queues one forced follow-up.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        firstGate.complete([ConnectivityResult.none]);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(resumeCalls, 2);
        expect(active.availability, NetworkAvailability.available);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('Auth session events', () {
    Session session(String id) => Session.fromJson({
      'access_token': 'test-token',
      'token_type': 'bearer',
      'user': {'id': id},
    })!;

    test('temporary refresh failure retains the session', () async {
      final changes = StreamController<AuthState>(sync: true);
      final original = session('resident-1');
      final state = AuthSessionState(
        changes: changes.stream,
        initialSession: original,
      );
      changes.addError(AuthRetryableFetchException(message: 'secret'));
      expect(state.session, same(original));
      expect(state.expired, isFalse);
      changes.add(AuthState(AuthChangeEvent.tokenRefreshed, original));
      expect(state.session, same(original));
      expect(state.expired, isFalse);
      expect(state.event, AuthChangeEvent.tokenRefreshed);
      state.dispose();
      await changes.close();
    });

    test('involuntary expiry differs from explicit sign out', () async {
      final changes = StreamController<AuthState>(sync: true);
      final state = AuthSessionState(
        changes: changes.stream,
        initialSession: session('resident-1'),
      );
      changes.add(
        const AuthState(
          AuthChangeEvent.signedOut,
          null,
          signOutReason: SignOutReason.sessionExpired,
        ),
      );
      expect(state.session, isNull);
      expect(state.expired, isTrue);
      changes.add(
        const AuthState(
          AuthChangeEvent.signedOut,
          null,
          signOutReason: SignOutReason.userInitiated,
        ),
      );
      expect(state.expired, isFalse);
      state.dispose();
      await changes.close();
    });

    test('expired-token stream error requires recovery', () async {
      final changes = StreamController<AuthState>(sync: true);
      final state = AuthSessionState(
        changes: changes.stream,
        initialSession: session('resident-1'),
      );
      changes.addError(const AuthException('secret', code: 'session_expired'));
      expect(state.expired, isTrue);
      state.dispose();
      await changes.close();
    });
  });
}
