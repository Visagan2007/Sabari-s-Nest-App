import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart'
    deferred as admin_features;
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/app/animated_startup_splash.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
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
}) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value)));
  final expiry = DateTime.now().add(Duration(hours: expired ? -1 : 1));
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
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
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
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final transport = MockClient((request) async {
    requests?.add(request);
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
            : tester.widget<PendingApprovalScreen>(pendingApproval).onSignOut();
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
      );
      try {
        await tester.pumpWidget(_harness());
        for (var attempt = 0; attempt < 30 && requests.isEmpty; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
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
        for (var attempt = 0; attempt < 10; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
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
}
