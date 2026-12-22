import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart'
    deferred as admin_features;
import 'package:hostel_admin/auth/auth_fluid_background.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/auth/password_recovery_sheet.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/auth/signup_screen.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/app/animated_startup_splash.dart';
import 'package:hostel_admin/app/theme_preferences.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/services/hostel_outbox_processor.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/student/student_dashboard.dart'
    deferred as student_features;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _profile(
  String userId,
  String role, {
  bool approved = true,
}) => {
  'id': userId,
  'role': role,
  'name': 'Fixture $userId',
  'room_no': '101',
  'bed_no': 'A',
  'avatar_url': null,
  'is_approved': approved,
};

Map<String, dynamic> _session(
  String userId, {
  String? sessionId,
  bool expired = false,
  Duration? expiresIn,
}) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value)));
  final ttl = expiresIn ?? Duration(hours: expired ? -1 : 1);
  final expiry = DateTime.now().add(ttl);
  final token = sessionId == null
      ? 'test-session-token'
      : '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': expiry.millisecondsSinceEpoch ~/ 1000})}.AA';
  return {
    'access_token': token,
    'refresh_token': 'test-refresh-token',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {'id': userId, 'email': '$userId@example.com'},
  };
}

Finder _screen(String name) => switch (name) {
  'AdminDashboardScreen' => find.byType(admin_features.AdminDashboardScreen),
  'StudentDashboardScreen' => find.byType(
    student_features.StudentDashboardScreen,
  ),
  _ => find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == name,
  ),
};

Widget _harness({VoidCallback? onSessionExpired}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: onSessionExpired == null
        ? child!
        : AppSessionActions(
            onSignInAgain: () async {},
            onSessionExpired: onSessionExpired,
            child: child!,
          ),
  ),
  home: const AuthGate(),
);

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 10)) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(
    finder,
    findsOneWidget,
    reason:
        'Rendered fixture text: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
  );
}

Future<MockClient> _initialize(
  WidgetTester tester, {
  required Map<String, Map<String, dynamic>> profiles,
  String? initialUser,
  String? initialSessionId,
  bool initialSessionExpired = false,
  List<http.Request>? requests,
  Future<void>? routingProfileGate,
  Future<void>? tokenGate,
  Future<void>? logoutGate,
  int logoutStatus = 204,
  String? passwordUser,
  FutureOr<http.Response?> Function(http.Request request)? onRequest,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final transport = MockClient((request) async {
    requests?.add(request);
    if (onRequest != null) {
      final custom = await onRequest(request);
      if (custom != null) return custom;
    }
    if (request.method == 'HEAD') {
      return http.Response(
        '',
        200,
        headers: {'content-type': 'application/json', 'content-range': '*/0'},
        request: request,
      );
    }
    if (request.url.path.endsWith('/logout')) {
      await logoutGate;
      return http.Response('', logoutStatus, request: request);
    }
    Object body = <Object>[];
    if (request.url.path.endsWith('/token')) {
      await tokenGate;
      body = _session(
        passwordUser ?? profiles.keys.single,
        sessionId: passwordUser == null ? initialSessionId : 'new-session',
      );
    } else if (request.url.path.endsWith('/get_my_payment_summary')) {
      body = {
        'invoices': [
          {'id': 'test-invoice', 'amount_due': 100, 'amount_paid': 0},
        ],
        'profile': {'name': 'Resident'},
      };
    } else if (request.url.path.endsWith('/profiles')) {
      final userId = request.url.queryParameters['id']?.replaceFirst('eq.', '');
      if (userId == initialUser &&
          request.url.queryParameters['select']?.split(',').contains('role') ==
              true) {
        await routingProfileGate;
      }
      body = profiles[userId] ?? <String, dynamic>{};
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  });
  await tester.runAsync(() async {
    const projectUrl = 'https://example.supabase.co';
    await Supabase.initialize(
      url: projectUrl,
      publishableKey: 'sb_publishable_test',
      httpClient: AccountWriteGuard.instance.wrap(
        Uri.parse(projectUrl),
        inner: transport,
      ),
      postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('Realtime disabled in test'),
        disconnectOnEmptyChannelsAfter: Duration.zero,
      ),
    );
    if (initialUser != null) {
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode(
          _session(
            initialUser,
            sessionId: initialSessionId,
            expired: initialSessionExpired,
          ),
        ),
      );
    }
  });
  return transport;
}

Future<void> _close(WidgetTester tester, MockClient transport) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await Supabase.instance.dispose();
    transport.close();
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AccountWriteGuard.instance.verified = false;
    TimeService.resetForTesting();
    addTearDown(() {
      AccountWriteGuard.instance.verified = false;
      TimeService.resetForTesting();
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
    });
  });

  setUpAll(() async {
    // The VM caches a loading-unit Future in the zone of its first load. Keep
    // that shared Future outside the per-widget fake clocks, which are disposed
    // between tests. AuthGate still awaits its own prefix before construction.
    await student_features.loadLibrary().timeout(const Duration(seconds: 5));
    await admin_features.loadLibrary().timeout(const Duration(seconds: 5));
  });

  testWidgets(
    'sign-in stays usable before loading the approved resident dashboard',
    (tester) async {
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {'resident-1': _profile('resident-1', 'student')},
        requests: requests,
      );
      try {
        await tester.pumpWidget(_harness());
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(requests, isEmpty);
        await tester.enterText(
          find.byType(TextField).at(0),
          'resident-1@example.com',
        );
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final button = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(find.byType(LoginScreen), findsNothing);
        expect(AccountWriteGuard.instance.verified, isTrue);
        expect(find.byType(PendingApprovalScreen), findsNothing);
        expect(
          requests.where((request) => request.url.path.endsWith('/token')),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  for (final role in ['professional', 'admin', 'warden', 'staff']) {
    testWidgets('approved $role reaches its dashboard after the profile read', (
      tester,
    ) async {
      final transport = await _initialize(
        tester,
        profiles: {'account-1': _profile('account-1', role)},
        initialUser: 'account-1',
      );
      try {
        await tester.pumpWidget(_harness());
        final dashboard = role == 'professional'
            ? 'StudentDashboardScreen'
            : 'AdminDashboardScreen';
        await _waitFor(tester, _screen(dashboard));
        expect(find.byType(PendingApprovalScreen), findsNothing);
        expect(find.byType(LoginScreen), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    });
  }

  for (final role in ['student', 'professional']) {
    testWidgets('unapproved $role waits without mounting either dashboard', (
      tester,
    ) async {
      final transport = await _initialize(
        tester,
        profiles: {'pending-1': _profile('pending-1', role, approved: false)},
        initialUser: 'pending-1',
      );
      try {
        await tester.pumpWidget(_harness());
        await _waitFor(tester, find.byType(PendingApprovalScreen));
        expect(_screen('StudentDashboardScreen'), findsNothing);
        expect(AccountWriteGuard.instance.verified, isFalse);
        expect(_screen('AdminDashboardScreen'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    });
  }

  for (final (oldRole, newRole) in [
    ('student', 'admin'),
    ('admin', 'student'),
  ]) {
    testWidgets('can switch from $oldRole to $newRole during remote logout', (
      tester,
    ) async {
      const oldUser = 'old-account';
      const newUser = 'new-account';
      final logoutGate = Completer<void>();
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {
          oldUser: _profile(oldUser, oldRole, approved: oldRole == 'admin'),
          newUser: _profile(newUser, newRole),
        },
        initialUser: oldUser,
        initialSessionId: 'old-session',
        passwordUser: newUser,
        logoutGate: logoutGate.future,
        logoutStatus: oldRole == 'student' ? 503 : 204,
        requests: requests,
      );
      try {
        final auth = Supabase.instance.client.auth;
        final oldToken = auth.currentSession!.accessToken;
        var falseExpirations = 0;
        await tester.pumpWidget(
          _harness(onSessionExpired: () => falseExpirations++),
        );
        final pendingApproval = find.byType(PendingApprovalScreen);
        final oldScreen = oldRole == 'admin'
            ? _screen('AdminDashboardScreen')
            : pendingApproval;
        await _waitFor(tester, oldScreen);

        final logout = oldRole == 'admin'
            ? auth.signOut(scope: SignOutScope.local)
            : () async {
                final signOutBtn = find.text('Sign Out');
                await tester.ensureVisible(signOutBtn);
                await tester.pump();
                await tester.tap(signOutBtn);
              }();
        await _waitFor(tester, find.byType(LoginScreen));
        expect(oldScreen, findsNothing);
        expect(auth.currentSession, isNull);
        expect(AccountWriteGuard.instance.verified, isFalse);
        expect(logoutGate.isCompleted, isFalse);
        final logoutRequest = requests.singleWhere(
          (request) => request.url.path.endsWith('/logout'),
        );
        expect(logoutRequest.headers['authorization'], 'Bearer $oldToken');
        expect(logoutRequest.url.queryParameters['scope'], 'local');

        await tester.enterText(
          find.byType(TextField).at(0),
          '$newUser@example.com',
        );
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final submit = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        final newScreen = _screen(
          newRole == 'admin'
              ? 'AdminDashboardScreen'
              : 'StudentDashboardScreen',
        );
        await _waitFor(tester, newScreen);
        if (newRole == 'student') {
          await _waitFor(tester, find.text("SABARI'S NEST DUES"));
        }
        expect(logoutGate.isCompleted, isFalse);
        expect(auth.currentUser?.id, newUser);
        expect(AccountWriteGuard.instance.verified, isTrue);

        logoutGate.complete();
        await logout;
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(newScreen, findsOneWidget);
        expect(oldScreen, findsNothing);
        expect(find.byType(LoginScreen), findsNothing);
        expect(
          find.textContaining('Service temporarily unavailable'),
          findsNothing,
        );
        expect(auth.currentUser?.id, newUser);
        expect(falseExpirations, 0);
        expect(tester.takeException(), isNull);
      } finally {
        if (!logoutGate.isCompleted) logoutGate.complete();
        await _close(tester, transport);
      }
    });
  }

  testWidgets(
    'an old account read cannot override a new account or later sign-out',
    (tester) async {
      final oldProfile = Completer<void>();
      final oldProfileRequested = Completer<void>();
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {
          'old-account': _profile('old-account', 'admin'),
          'new-account': _profile('new-account', 'student', approved: false),
        },
        initialUser: 'old-account',
        requests: requests,
        routingProfileGate: oldProfile.future,
        onRequest: (request) {
          if (request.url.queryParameters['id'] == 'eq.old-account' &&
              !oldProfileRequested.isCompleted) {
            oldProfileRequested.complete();
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(_harness());
        await tester.runAsync(
          () => oldProfileRequested.future.timeout(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(
          requests.any(
            (request) => request.url.queryParameters['id'] == 'eq.old-account',
          ),
          isTrue,
        );
        expect(find.byType(AnimatedStartupSplash), findsOneWidget);
        expect(find.text('Opening your account…'), findsOneWidget);
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode(_session('new-account')),
          ),
        );
        await _waitFor(tester, find.byType(PendingApprovalScreen));
        expect(find.byType(AnimatedStartupSplash), findsNothing);
        expect(
          tester
              .widget<PendingApprovalScreen>(find.byType(PendingApprovalScreen))
              .profile
              .userId,
          'new-account',
        );
        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        await _waitFor(tester, find.byType(LoginScreen));
        oldProfile.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 50));
        // The discarded read still owns its feature-download timeout. Drain that
        // bounded work even though sign-out has already removed its FutureBuilder.
        await tester.pump(const Duration(seconds: 16));
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(_screen('AdminDashboardScreen'), findsNothing);
        expect(_screen('StudentDashboardScreen'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!oldProfile.isCompleted) oldProfile.complete();
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'saved resident opens while token refresh waits and closes on revocation',
    (tester) async {
      const userId = 'saved-resident';
      final tokenGate = Completer<void>();
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student', approved: false)},
        initialUser: userId,
        initialSessionId: '3380c8a7-d507-4471-8ef8-e931d0ce03d8',
        initialSessionExpired: true,
        tokenGate: tokenGate.future,
        requests: requests,
      );
      final cache = StudentReadCache.instance;
      final scope = StudentReadCache.scopeFor(
        Supabase.instance.client.auth.currentSession,
      )!;
      try {
        await cache.write(scope, 'account-route', _profile(userId, 'student'));
        await tester.pumpWidget(_harness());
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(
          requests.where((request) => request.url.path.endsWith('/token')),
          hasLength(1),
        );
        expect(
          requests.where((request) => request.url.path.endsWith('/profiles')),
          isEmpty,
        );
        expect(find.byType(LoginScreen), findsNothing);
        expect(AccountWriteGuard.instance.verified, isFalse);
        final accountStatus = find.byKey(
          const ValueKey('saved-account-status'),
        );
        expect(accountStatus, findsOneWidget);
        await tester.pump(const Duration(seconds: 11));
        await tester.pump();
        expect(
          find.descendant(of: accountStatus, matching: find.text('Retry')),
          findsOneWidget,
        );

        tokenGate.complete();
        await _waitFor(tester, find.byType(PendingApprovalScreen));
        expect(_screen('StudentDashboardScreen'), findsNothing);
        expect(AccountWriteGuard.instance.verified, isFalse);
        expect(
          await cache.read(scope, 'account-route', (json) => json),
          isNull,
        );
        expect(tester.takeException(), isNull);
      } finally {
        if (!tokenGate.isCompleted) tokenGate.complete();
        await _close(tester, transport);
      }
    },
  );

  testWidgets('a cached staff role still waits for server verification', (
    tester,
  ) async {
    const userId = 'saved-admin';
    final profileGate = Completer<void>();
    final transport = await _initialize(
      tester,
      profiles: {userId: _profile(userId, 'admin')},
      initialUser: userId,
      initialSessionId: 'ff9bcf5c-bd2f-4a44-849a-27a33f88de74',
      routingProfileGate: profileGate.future,
    );
    final cache = StudentReadCache.instance;
    final scope = StudentReadCache.scopeFor(
      Supabase.instance.client.auth.currentSession,
    )!;
    try {
      await cache.write(scope, 'account-route', _profile(userId, 'admin'));
      await tester.pumpWidget(_harness());
      await tester.pump();
      expect(find.byType(AnimatedStartupSplash), findsOneWidget);
      expect(_screen('AdminDashboardScreen'), findsNothing);
      expect(_screen('StudentDashboardScreen'), findsNothing);
      expect(AccountWriteGuard.instance.verified, isFalse);

      profileGate.complete();
      await _waitFor(tester, _screen('AdminDashboardScreen'));
      expect(AccountWriteGuard.instance.verified, isTrue);
      expect(await cache.read(scope, 'account-route', (json) => json), isNull);
      expect(tester.takeException(), isNull);
    } finally {
      if (!profileGate.isCompleted) profileGate.complete();
      await _close(tester, transport);
    }
  });

  testWidgets(
    'PendingApprovalScreen stays mounted and shows feedback when manual refresh hits temporary error',
    (tester) async {
      const userId = 'pending-refresh';
      var failProfile = false;
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student', approved: false)},
        initialUser: userId,
        onRequest: (request) {
          if (failProfile && request.url.path.endsWith('/profiles')) {
            return http.Response(
              jsonEncode({'message': 'Service unavailable'}),
              503,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(_harness());
        await _waitFor(tester, find.byType(PendingApprovalScreen));

        failProfile = true;
        final checkButton = find.text('Check Approval Status');
        await tester.ensureVisible(checkButton);
        await tester.tap(checkButton);
        await _waitFor(
          tester,
          find.textContaining('Service temporarily unavailable'),
        );

        expect(find.byType(PendingApprovalScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AppLifecycleState.resumed refreshes unapproved profile and opens dashboard when approved',
    (tester) async {
      const userId = 'pending-resume';
      final profiles = {userId: _profile(userId, 'student', approved: false)};
      final transport = await _initialize(
        tester,
        profiles: profiles,
        initialUser: userId,
      );
      try {
        await tester.pumpWidget(_harness());
        await _waitFor(tester, find.byType(PendingApprovalScreen));

        profiles[userId] = _profile(userId, 'student', approved: true);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );

        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(AccountWriteGuard.instance.verified, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    '401 profile failure retries automatically after token refresh recovers',
    (tester) async {
      const userId = 'expired-401';
      var returnUnauthorized = true;
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student')},
        initialUser: userId,
        initialSessionId: 'session-401',
        onRequest: (request) {
          if (returnUnauthorized && request.url.path.endsWith('/profiles')) {
            return http.Response(
              jsonEncode({'code': 'PGRST301', 'message': 'JWT expired'}),
              401,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      try {
        // Seed an expired session without a refresh token so getSession()
        // sends /profiles immediately (returning 401) and _tokenWasExpired is true.
        final expiredPayload = _session(
          userId,
          sessionId: 'session-401',
          expired: true,
        )..remove('refresh_token');
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode(expiredPayload),
          ),
        );

        await tester.pumpWidget(_harness());
        await _waitFor(tester, find.text('Session expired'));

        returnUnauthorized = false;
        await tester.runAsync(
          () => Supabase.instance.client.auth.refreshSession(
            'test-refresh-token',
          ),
        );

        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(AccountWriteGuard.instance.verified, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AuthGate error Sign out button is protected by bottom SafeArea',
    (tester) async {
      const userId = 'error-safearea';
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student')},
        initialUser: userId,
        onRequest: (request) {
          if (request.url.path.endsWith('/profiles')) {
            return http.Response(
              jsonEncode({'message': 'Internal error'}),
              500,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                padding: const EdgeInsets.only(top: 20, bottom: 34),
              ),
              child: child!,
            ),
            home: const AuthGate(),
          ),
        );
        await _waitFor(tester, find.text('Sign out'));

        final signOutButton = find.widgetWithText(TextButton, 'Sign out');
        expect(signOutButton, findsOneWidget);
        final safeArea = find.ancestor(
          of: signOutButton,
          matching: find.byWidgetPredicate(
            (w) => w is SafeArea && !w.top && w.bottom,
          ),
        );
        expect(safeArea, findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AccountWriteGuard.verified stays false when deferred library load fails',
    (tester) async {
      const userId = 'deferred-fail';
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student')},
        initialUser: userId,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: AuthGate(
              loadStudentLibrary: () =>
                  Future<void>.error(TimeoutException('Chunk load failed')),
            ),
          ),
        );
        await _waitFor(tester, find.text('Request timed out'));

        expect(AccountWriteGuard.instance.verified, isFalse);
        expect(_screen('StudentDashboardScreen'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'HostelAdminApp clears session recovery on fresh tokenRefreshed/signedIn and unregisters theme listener on dispose',
    (tester) async {
      const userId = 'app-recovery';
      var returnUnauthorized = true;
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student')},
        initialUser: userId,
        initialSessionId: 'recovery-session',
        onRequest: (request) {
          if (returnUnauthorized && request.url.path.endsWith('/profiles')) {
            return http.Response(
              jsonEncode({'code': 'PGRST301', 'message': 'JWT expired'}),
              401,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      final savedModes = <ThemeMode>[];
      final fakePrefs = _RecordingThemePreferences(savedModes);
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: const Stream.empty(),
      );
      addTearDown(connectivity.dispose);
      final previousMode = appThemeMode.value;
      appThemeMode.value = ThemeMode.light;
      addTearDown(() => appThemeMode.value = previousMode);

      try {
        await tester.pumpWidget(
          HostelAdminApp(
            initializeServices: () async {},
            onServicesReady: () {},
            themePreferences: fakePrefs,
            connectivity: connectivity,
          ),
        );
        await _waitFor(tester, find.text('Session expired'));

        // A fresh tokenRefreshed event recovers the session without signing out.
        returnUnauthorized = false;
        await tester.runAsync(
          () => Supabase.instance.client.auth.refreshSession(),
        );
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(AccountWriteGuard.instance.verified, isTrue);

        // Trigger session recovery again and verify a fresh signedIn event clears it.
        final actions = AppSessionActions.maybeOf(
          tester.element(_screen('StudentDashboardScreen')),
        )!;
        actions.onSessionExpired!.call();
        await tester.pump();
        expect(find.text('Session expired'), findsOneWidget);
        await tester.runAsync(
          () => Supabase.instance.client.auth.signInWithPassword(
            email: '$userId@example.com',
            password: 'valid-password',
          ),
        );
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(AccountWriteGuard.instance.verified, isTrue);

        // Theme changes save while mounted, then stop once HostelAdminApp disposes.
        appThemeMode.value = ThemeMode.dark;
        await tester.pump();
        expect(savedModes, [ThemeMode.dark]);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        appThemeMode.value = ThemeMode.light;
        expect(savedModes, [ThemeMode.dark]);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  test('initializeAccountServices guards dispose before Supabase init and closes superseded retry transports', () async {
    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    addTearDown(() => appErrorTelemetry = null);

    var disposeCalls = 0;
    var initialized = false;
    final closedClients = <String>[];

    // 1. Fails before Supabase.initialize runs (invalid URL) -> no dispose call.
    await expectLater(
      initializeAccountServices(
        supabaseUrl: 'http://insecure.example.com',
        supabaseAnonKey: 'key',
        isSupabaseInitialized: () => initialized,
        disposeSupabase: () async {
          disposeCalls++;
          initialized = false;
        },
        wrapTransport: (_) => _TrackedClient(() => closedClients.add('unused')),
      ),
      throwsStateError,
    );
    expect(disposeCalls, 0);
    expect(diagnostics, isEmpty);

    // 2. Fails inside initializeSupabase BEFORE singleton marks initialized -> no dispose, transport closed.
    await expectLater(
      initializeAccountServices(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'key',
        isSupabaseInitialized: () => initialized,
        disposeSupabase: () async {
          disposeCalls++;
          initialized = false;
        },
        wrapTransport: (_) =>
            _TrackedClient(() => closedClients.add('attempt-1')),
        initializeSupabase:
            ({
              required String url,
              required String publishableKey,
              required http.Client httpClient,
              required LocalStorage? localStorage,
            }) async {
              throw StateError('Pre-init failure');
            },
      ),
      throwsStateError,
    );
    expect(disposeCalls, 0);
    expect(closedClients, ['attempt-1']);
    expect(diagnostics, isEmpty);

    // 3. Fails AFTER singleton marks initialized -> disposes and closes transport.
    await expectLater(
      initializeAccountServices(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'key',
        isSupabaseInitialized: () => initialized,
        disposeSupabase: () async {
          disposeCalls++;
          initialized = false;
        },
        wrapTransport: (_) =>
            _TrackedClient(() => closedClients.add('attempt-2')),
        initializeSupabase:
            ({
              required String url,
              required String publishableKey,
              required http.Client httpClient,
              required LocalStorage? localStorage,
            }) async {
              initialized = true;
              throw StateError('Storage init failure');
            },
      ),
      throwsStateError,
    );
    expect(disposeCalls, 1);
    expect(initialized, isFalse);
    expect(closedClients, ['attempt-1', 'attempt-2']);

    // 4. Retry succeeds, then a subsequent re-init closes superseded transport cleanly.
    await initializeAccountServices(
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'key',
      isSupabaseInitialized: () => initialized,
      disposeSupabase: () async {
        disposeCalls++;
        initialized = false;
      },
      wrapTransport: (_) =>
          _TrackedClient(() => closedClients.add('attempt-3')),
      initializeSupabase:
          ({
            required String url,
            required String publishableKey,
            required http.Client httpClient,
            required LocalStorage? localStorage,
          }) async {
            initialized = true;
          },
    );
    expect(initialized, isTrue);
    expect(closedClients, ['attempt-1', 'attempt-2']);

    await initializeAccountServices(
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'key',
      isSupabaseInitialized: () => initialized,
      disposeSupabase: () async {
        disposeCalls++;
        initialized = false;
      },
      wrapTransport: (_) =>
          _TrackedClient(() => closedClients.add('attempt-4')),
      initializeSupabase:
          ({
            required String url,
            required String publishableKey,
            required http.Client httpClient,
            required LocalStorage? localStorage,
          }) async {
            initialized = true;
          },
    );
    expect(disposeCalls, 2);
    expect(closedClients, ['attempt-1', 'attempt-2', 'attempt-3']);
  });

  testWidgets(
    'queued _refreshUnverified still runs when in-flight read resolves unapproved without error',
    (tester) async {
      const userId = 'pending-queued-resume';
      final firstProfileGate = Completer<void>();
      final firstProfileStarted = Completer<void>();
      final profiles = {userId: _profile(userId, 'student', approved: false)};
      var profileCalls = 0;
      final transport = await _initialize(
        tester,
        profiles: profiles,
        initialUser: userId,
        onRequest: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            profileCalls++;
            if (profileCalls == 1) {
              if (!firstProfileStarted.isCompleted) {
                firstProfileStarted.complete();
              }
              final snapshot = Map<String, dynamic>.from(profiles[userId]!);
              await firstProfileGate.future;
              return http.Response(
                jsonEncode(snapshot),
                200,
                headers: {'content-type': 'application/json'},
                request: request,
              );
            }
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(_harness());
        await tester.pump();
        await tester.runAsync(
          () => firstProfileStarted.future.timeout(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(profileCalls, 1);
        expect(firstProfileGate.isCompleted, isFalse);

        // Approval flips on server and app resumes while first read is still in flight.
        profiles[userId] = _profile(userId, 'student', approved: true);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );

        // First read completes with stale is_approved: false (and _profileError == null).
        firstProfileGate.complete();
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(profileCalls, greaterThanOrEqualTo(2));
        expect(AccountWriteGuard.instance.verified, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        if (!firstProfileGate.isCompleted) firstProfileGate.complete();
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'tapping Sign Out on PendingApprovalScreen inside AuthGate returns to LoginScreen',
    (tester) async {
      const userId = 'pending-signout-tap';
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student', approved: false)},
        initialUser: userId,
      );
      try {
        await tester.pumpWidget(_harness());
        await _waitFor(tester, find.byType(PendingApprovalScreen));

        final signOutButton = find.text('Sign Out');
        await tester.ensureVisible(signOutButton);
        await tester.tap(signOutButton);

        await _waitFor(tester, find.byType(LoginScreen));
        expect(find.byType(PendingApprovalScreen), findsNothing);
        expect(AccountWriteGuard.instance.verified, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'LoginScreen Sign Up opens SignupScreen and returns cleanly after verification dialog',
    (tester) async {
      final transport = await _initialize(
        tester,
        profiles: const {},
        onRequest: (request) {
          if (request.url.path.endsWith('/signup')) {
            return http.Response(
              jsonEncode({
                'user': {'id': 'new-resident', 'email': 'new@example.com'},
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(_harness());
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);

        final signUpCta = find.widgetWithText(ElevatedButton, 'Sign Up');
        await tester.ensureVisible(signUpCta);
        await tester.tap(signUpCta);
        await tester.pumpAndSettle();
        expect(find.byType(SignupScreen), findsOneWidget);

        for (final entry in <int, String>{
          0: 'New Resident',
          1: '9876543210',
          2: 'new@example.com',
          3: 'valid-password',
        }.entries) {
          await tester.enterText(
            find.byType(TextField).at(entry.key),
            entry.value,
          );
        }
        await tester.pumpAndSettle();
        final submit = find.byType(FluidSubmitButton);
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await _waitFor(tester, find.text('Verify your email'));

        await tester.tap(find.text('OK, I will check my email'));
        await tester.pumpAndSettle();
        expect(find.byType(SignupScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AuthGate routes to ResetPasswordScreen on passwordRecovery and enters dashboard after completion',
    (tester) async {
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {'resident-1': _profile('resident-1', 'student')},
        requests: requests,
        onRequest: (request) {
          final path = request.url.path;
          if (request.method == 'POST' && path.endsWith('/verify')) {
            return http.Response(
              jsonEncode(_session('resident-1', sessionId: 'sess-rec')),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          if (request.method == 'PUT' && path.endsWith('/user')) {
            return http.Response(
              jsonEncode({
                'id': 'resident-1',
                'email': 'resident-1@example.com',
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(_harness());
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);

        await tester.runAsync(
          () => Supabase.instance.client.auth.verifyOTP(
            email: 'resident-1@example.com',
            token: '123456',
            type: OtpType.recovery,
          ),
        );
        await _waitFor(tester, find.byType(ResetPasswordScreen));
        expect(
          requests.where((r) => r.url.path.endsWith('/profiles')),
          isEmpty,
        );

        await tester.enterText(find.byType(TextFormField).at(0), 'newpass123');
        await tester.enterText(find.byType(TextFormField).at(1), 'newpass123');
        await tester.tap(find.text('Update Password'));
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        expect(
          requests.where((r) => r.url.path.endsWith('/profiles')),
          isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AuthGate configures HostelOutboxProcessor on approved activation, drains on connectivity recovery, and clears on sign-out',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      final requests = <http.Request>[];
      final transport = await _initialize(
        tester,
        profiles: {'resident-1': _profile('resident-1', 'student')},
        passwordUser: 'resident-1',
        requests: requests,
        onRequest: (request) {
          if (request.url.path.endsWith('/mess_opt_ins')) {
            return http.Response('[]', 201, request: request);
          }
          return null;
        },
      );
      final storage = _AuthGateInMemorySecureStorage();
      final bridge = _AuthGateInMemoryOutboxBridge();
      final offlineSync = OfflineSyncService(
        bridge: bridge,
        storage: storage,
        dbPathResolver: () async => '/tmp/auth_gate_outbox_test.db',
      );
      final expectedScope = jsonEncode([
        'https://example.supabase.co/auth/v1',
        'resident-1',
        'new-session',
      ]);
      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: controller.stream,
      );
      connectivity.start();

      try {
        // Queue a pending mess opt-in before sign-in activates the session.
        expect(
          await offlineSync.enqueueMutation(
            scope: expectedScope,
            opId: 'mess:2026-10-12:lunch',
            opType: HostelOutboxProcessor.opMessOptInSet,
            payload: {
              'resident_id': 'resident-1',
              'opt_in_date': '2026-10-12',
              'meal_type': 'lunch',
              'attending': true,
            },
          ),
          isTrue,
        );

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: AppConnectivityScope(
                connectivity: connectivity,
                child: child!,
              ),
            ),
            home: AuthGate(offlineSyncService: offlineSync),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);

        await tester.enterText(
          find.byType(TextField).at(0),
          'resident-1@example.com',
        );
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final button = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(
          bridge.ackedOps,
          contains('$expectedScope:mess:2026-10-12:lunch'),
        );
        expect(
          requests.where((r) => r.url.path.endsWith('/mess_opt_ins')),
          hasLength(1),
        );

        // Simulate offline -> available connectivity transition with a new queued op.
        controller.add([ConnectivityResult.none]);
        await tester.pump();
        await offlineSync.enqueueMutation(
          scope: expectedScope,
          opId: 'mess:2026-10-12:dinner',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-10-12',
            'meal_type': 'dinner',
            'attending': true,
          },
        );
        controller.add([ConnectivityResult.wifi]);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(
          bridge.ackedOps,
          contains('$expectedScope:mess:2026-10-12:dinner'),
        );
        expect(
          requests.where((r) => r.url.path.endsWith('/mess_opt_ins')),
          hasLength(2),
        );

        // Sign out clears sender and wipes scope.
        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        await _waitFor(tester, find.byType(LoginScreen));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        expect(bridge.wipedScopes, contains(expectedScope));
        expect(await offlineSync.drainActiveScope(), 0);
        expect(tester.takeException(), isNull);
      } finally {
        offlineSync.resetForTesting();
        connectivity.dispose();
        await controller.close();
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AuthGate refreshes expired JWT before draining outbox and retains mutations when refresh fails',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 3, 30),
      );
      var authClock = DateTime.now().toUtc();
      var refreshShouldFail = true;
      var refreshAttempts = 0;
      final messRequests = <http.Request>[];
      final initialSession = _session(
        'resident-1',
        sessionId: 'sess-expired-jwt',
        expiresIn: const Duration(hours: 1),
      );
      final refreshedSession = _session(
        'resident-1',
        sessionId: 'sess-expired-jwt',
        expiresIn: const Duration(hours: 2),
      );
      final transport = await _initialize(
        tester,
        profiles: {'resident-1': _profile('resident-1', 'student')},
        passwordUser: 'resident-1',
        onRequest: (request) {
          if (request.url.path.endsWith('/token')) {
            if (request.url.queryParameters['grant_type'] == 'refresh_token') {
              refreshAttempts++;
              if (refreshShouldFail) {
                return http.Response(
                  jsonEncode({'message': 'refresh temporarily unavailable'}),
                  503,
                  headers: {'content-type': 'application/json'},
                  request: request,
                );
              }
              return http.Response(
                jsonEncode(refreshedSession),
                200,
                headers: {'content-type': 'application/json'},
                request: request,
              );
            }
            return http.Response(
              jsonEncode(initialSession),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          if (request.url.path.endsWith('/mess_opt_ins') &&
              request.method != 'GET') {
            messRequests.add(request);
            return http.Response('[]', 201, request: request);
          }
          return null;
        },
      );
      final storage = _AuthGateInMemorySecureStorage();
      final bridge = _AuthGateInMemoryOutboxBridge();
      final offlineSync = OfflineSyncService(
        bridge: bridge,
        storage: storage,
        dbPathResolver: () async => '/tmp/auth_gate_expired_jwt_test.db',
      );
      final expectedScope = jsonEncode([
        'https://example.supabase.co/auth/v1',
        'resident-1',
        'sess-expired-jwt',
      ]);
      final controller = StreamController<List<ConnectivityResult>>.broadcast();
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: controller.stream,
      );
      connectivity.start();

      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: AppConnectivityScope(
                connectivity: connectivity,
                child: child!,
              ),
            ),
            home: AuthGate(
              offlineSyncService: offlineSync,
              clock: () => authClock,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginScreen), findsOneWidget);

        await tester.enterText(
          find.byType(TextField).at(0),
          'resident-1@example.com',
        );
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final button = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await _waitFor(tester, _screen('StudentDashboardScreen'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(refreshAttempts, 0);

        // Simulate going offline, queueing an op, and letting the JWT expire.
        controller.add([ConnectivityResult.none]);
        await tester.pump();
        expect(
          await offlineSync.enqueueMutation(
            scope: expectedScope,
            opId: 'mess:2026-10-12:dinner',
            opType: HostelOutboxProcessor.opMessOptInSet,
            payload: {
              'resident_id': 'resident-1',
              'opt_in_date': '2026-10-12',
              'meal_type': 'dinner',
              'attending': true,
            },
            replace: true,
          ),
          isTrue,
        );
        authClock = authClock.add(const Duration(hours: 1, minutes: 5));

        // Reconnect while refresh fails -> must NOT drain or drop outbox.
        controller.add([ConnectivityResult.wifi]);
        await tester.pump();
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(seconds: 1));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }

        expect(refreshAttempts, greaterThanOrEqualTo(1));
        expect(messRequests, isEmpty);
        expect(bridge.ackedOps, isEmpty);
        expect(
          bridge.outbox[expectedScope]?.containsKey('mess:2026-10-12:dinner'),
          isTrue,
        );

        // Once refresh recovers on next reconnect, outbox drains with the refreshed JWT.
        refreshShouldFail = false;
        controller.add([ConnectivityResult.none]);
        await tester.pump();
        await tester.pump();
        controller.add([ConnectivityResult.wifi]);
        await tester.pump();
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(seconds: 1));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          if (bridge.ackedOps.isNotEmpty) break;
        }

        expect(
          bridge.ackedOps,
          contains('$expectedScope:mess:2026-10-12:dinner'),
        );
        expect(messRequests, hasLength(1));
        expect(
          messRequests.single.headers['authorization'],
          'Bearer ${refreshedSession['access_token']}',
        );
        expect(bridge.outbox[expectedScope], isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        offlineSync.resetForTesting();
        connectivity.dispose();
        await controller.close();
        await _close(tester, transport);
      }
    },
  );

  testWidgets(
    'AuthGate skips redundant dashboard rebuilds on routine tokenRefreshed for the same session',
    (tester) async {
      const userId = 'resident-noop-refresh';
      const sessionId = 'same-session-id';
      final transport = await _initialize(
        tester,
        profiles: {userId: _profile(userId, 'student')},
        initialUser: userId,
        initialSessionId: sessionId,
      );
      try {
        await tester.pumpWidget(_harness());
        await _waitFor(tester, _screen('StudentDashboardScreen'));

        var authGateRebuilds = 0;
        var dashboardRebuilds = 0;
        final previousRebuildCallback = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
          previousRebuildCallback?.call(element, builtOnce);
          if (element.widget is AuthGate) {
            authGateRebuilds++;
          } else if (element.widget.runtimeType.toString() ==
              'StudentDashboardScreen') {
            dashboardRebuilds++;
          }
        };
        addTearDown(() => debugOnRebuildDirtyWidget = previousRebuildCallback);

        await tester.runAsync(
          () => Supabase.instance.client.auth.refreshSession(
            'test-refresh-token',
          ),
        );
        await tester.pump();

        expect(authGateRebuilds, 0);
        expect(dashboardRebuilds, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await _close(tester, transport);
      }
    },
  );
}

class _AuthGateInMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.remove(key);
}

class _AuthGateInMemoryOutboxBridge implements HostelRustApi {
  final Map<String, Map<String, Map<String, dynamic>>> outbox = {};
  final List<String> ackedOps = [];
  final List<String> wipedScopes = [];

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<dynamic> noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox.putIfAbsent(
      opId,
      () => {
        'op_id': opId,
        'op_type': opType,
        'payload_json': payloadJson,
        'created_at_ms': createdAtMs,
        'attempts': 0,
      },
    );
  }

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox[opId] = {
      'op_id': opId,
      'op_type': opType,
      'payload_json': payloadJson,
      'created_at_ms': createdAtMs,
      'attempts': 0,
    };
  }

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async {
    final scopeBox = outbox[scope] ?? const {};
    final items = scopeBox.values.toList()
      ..sort(
        (a, b) =>
            (a['created_at_ms'] as int).compareTo(b['created_at_ms'] as int),
      );
    return jsonEncode(items.take(limit).toList());
  }

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {
    ackedOps.add('$scope:$opId');
    outbox[scope]?.remove(opId);
  }

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    wipedScopes.add(scope);
    outbox.remove(scope);
  }
}

class _TrackedClient extends http.BaseClient {
  _TrackedClient(this.onClose);

  final VoidCallback onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(const Stream.empty(), 200);

  @override
  void close() => onClose();
}

class _RecordingThemePreferences extends ThemePreferences {
  _RecordingThemePreferences(this.saved);

  final List<ThemeMode> saved;

  @override
  Future<void> save(ThemeMode mode) async => saved.add(mode);
}
