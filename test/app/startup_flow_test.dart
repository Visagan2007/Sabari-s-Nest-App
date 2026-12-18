import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/app/theme_preferences.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/main.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RecordingThemePreferences extends ThemePreferences {
  _RecordingThemePreferences(this.saved);

  final List<ThemeMode> saved;

  @override
  Future<void> save(ThemeMode mode) async {
    saved.add(mode);
  }
}

class _TrackedClient extends http.BaseClient {
  _TrackedClient(this.onClose);

  final VoidCallback onClose;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(const Stream.empty(), 200);

  @override
  void close() {
    onClose();
    super.close();
  }
}

Future<MockClient> _initSupabase(
  WidgetTester tester, {
  FutureOr<http.Response?> Function(http.Request request)? onRequest,
}) async {
  final transport = MockClient((request) async {
    if (onRequest != null) {
      final custom = await onRequest(request);
      if (custom != null) return custom;
    }
    if (request.url.path.endsWith('/logout')) {
      return http.Response('', 204, request: request);
    }
    if (request.url.path.endsWith('/profiles')) {
      return http.Response(
        jsonEncode({
          'id': 'resident-1',
          'role': 'student',
          'name': 'Resident',
          'room_no': '101',
          'bed_no': '1',
          'avatar_url': null,
          'is_approved': true,
        }),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    if (request.url.path.endsWith('/get_my_payment_summary')) {
      return http.Response(
        jsonEncode({
          'invoices': <Object>[],
          'profile': {'name': 'Resident'},
        }),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    return http.Response(
      jsonEncode(<Object>[]),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  });

  await tester.runAsync(() async {
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      httpClient: AccountWriteGuard.instance.wrap(
        Uri.parse('https://example.supabase.co'),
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
  });
  return transport;
}

Future<void> _closeSupabase(WidgetTester tester, MockClient transport) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await Supabase.instance.dispose();
    transport.close();
  });
}

Future<void> _waitForFinder(WidgetTester tester, Finder finder) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 20));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsOneWidget);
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
      appErrorTelemetry = null;
      TestWidgetsFlutterBinding.instance.platformDispatcher
          .clearPlatformBrightnessTestValue();
    });
  });

  testWidgets(
    'HostelAdminApp initializes services, reacts to theme mode & platform brightness without visitChildren',
    (tester) async {
      final transport = await _initSupabase(tester);
      final savedModes = <ThemeMode>[];
      final prefs = _RecordingThemePreferences(savedModes);
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: const Stream.empty(),
      );
      addTearDown(connectivity.dispose);

      final previousMode = appThemeMode.value;
      final previousDark = isBlackAndWhiteTheme.value;
      appThemeMode.value = ThemeMode.light;
      isBlackAndWhiteTheme.value = false;
      addTearDown(() {
        appThemeMode.value = previousMode;
        isBlackAndWhiteTheme.value = previousDark;
      });

      final initGate = Completer<void>();
      var readyCallbacks = 0;

      try {
        await tester.pumpWidget(
          HostelAdminApp(
            initializeServices: () => initGate.future,
            onServicesReady: () => readyCallbacks++,
            themePreferences: prefs,
            connectivity: connectivity,
          ),
        );
        expect(find.text("Sabari's Nest"), findsOneWidget);
        expect(readyCallbacks, 0);

        initGate.complete();
        await _waitForFinder(tester, find.byType(LoginScreen));
        expect(readyCallbacks, 1);

        // Theme mode changes update MaterialApp.themeMode and save preferences.
        appThemeMode.value = ThemeMode.dark;
        await tester.pump();
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          ThemeMode.dark,
        );
        expect(isBlackAndWhiteTheme.value, isTrue);
        expect(savedModes, [ThemeMode.dark]);

        // Brightness change while not in system mode leaves dark state intact.
        tester.platformDispatcher.platformBrightnessTestValue =
            Brightness.light;
        await tester.pump();
        expect(isBlackAndWhiteTheme.value, isTrue);

        // Switching to system mode tracks platform brightness dynamically.
        appThemeMode.value = ThemeMode.system;
        await tester.pump();
        expect(isBlackAndWhiteTheme.value, isFalse);

        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        await tester.pump();
        expect(isBlackAndWhiteTheme.value, isTrue);

        tester.platformDispatcher.platformBrightnessTestValue =
            Brightness.light;
        await tester.pump();
        expect(isBlackAndWhiteTheme.value, isFalse);

        expect(tester.takeException(), isNull);
      } finally {
        if (!initGate.isCompleted) initGate.complete();
        await _closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'HostelAdminApp session recovery coalesces duplicate Sign in again taps and ignores expired callback when signed out',
    (tester) async {
      final logoutGate = Completer<void>();
      var logoutCalls = 0;
      final transport = await _initSupabase(
        tester,
        onRequest: (request) async {
          if (request.url.path.endsWith('/logout')) {
            logoutCalls++;
            await logoutGate.future;
            return http.Response('', 204, request: request);
          }
          return null;
        },
      );
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: const Stream.empty(),
      );
      addTearDown(connectivity.dispose);

      try {
        await tester.pumpWidget(
          HostelAdminApp(
            initializeServices: () async {},
            onServicesReady: () {},
            themePreferences: _RecordingThemePreferences([]),
            connectivity: connectivity,
          ),
        );
        await _waitForFinder(tester, find.byType(LoginScreen));

        // While signed out, onSessionExpired does not trigger recovery.
        final loginActions = AppSessionActions.maybeOf(
          tester.element(find.byType(LoginScreen)),
        )!;
        loginActions.onSessionExpired!.call();
        await tester.pump();
        expect(find.text('Session expired'), findsNothing);

        // Seed signed-in session and trigger session recovery.
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-token',
              'token_type': 'bearer',
              'user': {'id': 'resident-1'},
            }),
          ),
        );
        await _waitForFinder(tester, find.text('Room 101 • Bed 1'));

        final actions = AppSessionActions.maybeOf(
          tester.element(find.text('Room 101 • Bed 1')),
        )!;
        actions.onSessionExpired!.call();
        await tester.pump();
        expect(find.text('Session expired'), findsOneWidget);

        // Coalesce concurrent Sign in again invocations onto one signOut call.
        final firstRecovery = actions.onSignInAgain();
        final secondRecovery = actions.onSignInAgain();
        await _waitForFinder(tester, find.byType(LoginScreen));
        expect(logoutCalls, 1);

        logoutGate.complete();
        await Future.wait([firstRecovery, secondRecovery]);
        await tester.pump();
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        if (!logoutGate.isCompleted) logoutGate.complete();
        await _closeSupabase(tester, transport);
      }
    },
  );

  test('initializeAccountServices rejects empty anon key and closes superseded transports cleanly', () async {
    final closed = <String>[];

    await expectLater(
      initializeAccountServices(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: '',
        isSupabaseInitialized: () => false,
        disposeSupabase: () async {},
        wrapTransport: (_) => _TrackedClient(() => closed.add('unused')),
      ),
      throwsStateError,
    );
    expect(closed, isEmpty);

    var initialized = false;
    String? capturedUrl;
    LocalStorage? capturedStorage;
    await initializeAccountServices(
      supabaseUrl: 'https://example.supabase.co/',
      supabaseAnonKey: 'valid-anon-key',
      isSupabaseInitialized: () => initialized,
      disposeSupabase: () async => initialized = false,
      wrapTransport: (_) => _TrackedClient(() => closed.add('first')),
      initializeSupabase:
          ({
            required String url,
            required String publishableKey,
            required http.Client httpClient,
            required LocalStorage? localStorage,
          }) async {
            initialized = true;
            capturedUrl = url;
            capturedStorage = localStorage;
          },
    );
    expect(capturedUrl, 'https://example.supabase.co/');
    expect(capturedStorage, isNotNull);
    expect(closed, isEmpty);

    await initializeAccountServices(
      supabaseUrl: 'https://example.supabase.co',
      supabaseAnonKey: 'valid-anon-key',
      isSupabaseInitialized: () => initialized,
      disposeSupabase: () async => initialized = false,
      wrapTransport: (_) => _TrackedClient(() => closed.add('second')),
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
    expect(closed, ['first']);
  });
}
