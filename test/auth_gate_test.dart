import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart'
    deferred as admin_features;
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/animated_startup_splash.dart';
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

Map<String, dynamic> _session(String userId) => {
  'access_token': 'test-session-token',
  'refresh_token': 'test-refresh-token',
  'token_type': 'bearer',
  'expires_in': 3600,
  'user': {'id': userId, 'email': '$userId@example.com'},
};

Finder _screen(String name) => switch (name) {
  'AdminDashboardScreen' => find.byType(admin_features.AdminDashboardScreen),
  'StudentDashboardScreen' => find.byType(
    student_features.StudentDashboardScreen,
  ),
  _ => find.byWidgetPredicate(
    (widget) => widget.runtimeType.toString() == name,
  ),
};

Widget _harness() => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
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
  List<http.Request>? requests,
  Future<void>? oldProfileGate,
}) async {
  SharedPreferences.setMockInitialValues({});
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
      return http.Response('', 204, request: request);
    }
    Object body = <Object>[];
    if (request.url.path.endsWith('/token')) {
      body = _session(profiles.keys.single);
    } else if (request.url.path.endsWith('/profiles')) {
      final userId = request.url.queryParameters['id']?.replaceFirst('eq.', '');
      if (userId == 'old-account' &&
          request.url.queryParameters['select']?.split(',').contains('role') ==
              true) {
        await oldProfileGate;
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
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      httpClient: transport,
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
        jsonEncode(_session(initialUser)),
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
        expect(_screen('AdminDashboardScreen'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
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
        oldProfileGate: oldProfile.future,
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
}
