import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/auth/auth_fluid_background.dart';
import 'package:hostel_admin/auth/login_screen.dart';
import 'package:hostel_admin/auth/pending_approval_screen.dart';
import 'package:hostel_admin/auth/signup_screen.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/utils/input_validation.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FailingAssetBundle extends CachingAssetBundle {
  _FailingAssetBundle({required this.failKeys});

  final Set<String> failKeys;

  @override
  Future<ByteData> load(String key) async {
    if (failKeys.contains(key)) {
      throw FlutterError('Simulated missing asset: $key');
    }
    return rootBundle.load(key);
  }
}

class _FakeRealtimeChannel implements RealtimeChannel {
  _FakeRealtimeChannel({
    required this.name,
    required this.opts,
    required this.onSend,
  });

  final String name;
  final RealtimeChannelConfig opts;
  final Future<ChannelResponse> Function(
    _FakeRealtimeChannel channel,
    String event,
    Map<String, dynamic> payload,
  )
  onSend;

  final List<void Function(Map<String, dynamic>)> _broadcastCallbacks = [];
  final List<void Function(PostgresChangePayload)> _postgresCallbacks = [];
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool unsubscribed = false;

  void emitStatus(RealtimeSubscribeStatus status, [Object? error]) {
    _subscribeCb?.call(status, error);
  }

  void emitBroadcast(Map<String, dynamic> envelope) {
    for (final cb in List.of(_broadcastCallbacks)) {
      cb(envelope);
    }
  }

  void emitPostgresChange(PostgresChangePayload payload) {
    for (final cb in List.of(_postgresCallbacks)) {
      cb(payload);
    }
  }

  @override
  RealtimeChannel onBroadcast({
    required String event,
    required void Function(Map<String, dynamic> payload) callback,
  }) {
    _broadcastCallbacks.add(callback);
    return this;
  }

  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload payload) callback,
  }) {
    _postgresCallbacks.add(callback);
    return this;
  }

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) {
    _subscribeCb = callback;
    return this;
  }

  @override
  Future<ChannelResponse> sendBroadcastMessage({
    required String event,
    required Map<String, dynamic> payload,
  }) async {
    payload['type'] = 'broadcast';
    payload['event'] = event;
    return onSend(this, event, payload);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSupabaseClient implements SupabaseClient {
  final List<_FakeRealtimeChannel> createdChannels = [];
  final List<_FakeRealtimeChannel> removedChannels = [];
  bool autoSubscribe = false;

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    late final _FakeRealtimeChannel fake;
    fake = _FakeRealtimeChannel(
      name: name,
      opts: opts,
      onSend: (channel, event, payload) async {
        if (channel.opts.self) {
          channel.emitBroadcast(<String, dynamic>{
            'event': event,
            'payload': Map<String, dynamic>.of(payload),
          });
        }
        return ChannelResponse.ok;
      },
    );
    createdChannels.add(fake);
    if (autoSubscribe) {
      scheduleMicrotask(
        () => fake.emitStatus(RealtimeSubscribeStatus.subscribed),
      );
    }
    return fake;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final fake = channel as _FakeRealtimeChannel;
    fake.unsubscribed = true;
    removedChannels.add(fake);
    fake.emitStatus(RealtimeSubscribeStatus.closed);
    return 'ok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<MockClient> _initSupabase(
  WidgetTester tester, {
  FutureOr<http.Response> Function(http.Request request)? handler,
}) async {
  SharedPreferences.setMockInitialValues({});
  final transport = MockClient((request) async {
    if (handler != null) return handler(request);
    return http.Response(
      jsonEncode({
        'user': {'id': 'resident-1', 'email': 'resident@example.com'},
      }),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  });
  await tester.runAsync(
    () => Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'sb_publishable_test',
      httpClient: transport,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
      realtimeClientOptions: RealtimeClientOptions(
        transport: (_, _) => throw StateError('Realtime disabled in test'),
        disconnectOnEmptyChannelsAfter: Duration.zero,
      ),
    ),
  );
  return transport;
}

Future<void> _closeSupabase(WidgetTester tester, MockClient transport) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await Supabase.instance.dispose();
    transport.close();
  });
}

AccountProfile _pendingProfile({String userId = 'resident-1'}) =>
    AccountProfile.fromJson({
      'id': userId,
      'name': 'Test Resident',
      'role': 'student',
      'is_approved': false,
    }, userId: userId);

void main() {
  group('input_validation', () {
    test('email validation trims, checks shape, and enforces 254-char cap', () {
      expect(isValidEmailAddress('  resident@example.com  '), isTrue);
      expect(isValidEmailAddress('invalid'), isFalse);
      expect(isValidEmailAddress('user@domain'), isFalse);
      expect(isValidEmailAddress('user name@example.com'), isFalse);

      // Pattern validates basic local@domain.tld structure; consecutive dots
      // are left to the auth backend's stricter RFC parser.
      expect(isValidEmailAddress('a..b@example.com'), isTrue);

      final maxDomain = 'x' * (254 - 'a@'.length - '.com'.length);
      expect(isValidEmailAddress('a@$maxDomain.com'), isTrue);
      expect(isValidEmailAddress('a@${maxDomain}z.com'), isFalse);
    });

    test('mobile validation requires exactly 10 digits after trimming', () {
      expect(isValidMobileNumber(' 9876543210 '), isTrue);
      expect(isValidMobileNumber('987654321'), isFalse);
      expect(isValidMobileNumber('98765432101'), isFalse);
      expect(isValidMobileNumber('98765abc10'), isFalse);
    });
  });

  testWidgets(
    'FluidBackground isolates mesh in RepaintBoundary without ImageFiltered blur and stops on muted/accessible flags',
    (tester) async {
      Widget buildTree({
        required bool tickerEnabled,
        required bool accessibleNavigation,
        required bool disableAnimations,
      }) => MaterialApp(
        theme: buildAppTheme(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            accessibleNavigation: accessibleNavigation,
            disableAnimations: disableAnimations,
          ),
          child: TickerMode(enabled: tickerEnabled, child: child!),
        ),
        home: const FluidBackground(
          animateInTests: true,
          child: SizedBox.expand(),
        ),
      );

      await tester.pumpWidget(
        buildTree(
          tickerEnabled: true,
          accessibleNavigation: false,
          disableAnimations: false,
        ),
      );
      expect(tester.binding.hasScheduledFrame, isTrue);

      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(FluidBackground),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(customPaint.isComplex, isTrue);
      expect(customPaint.willChange, isTrue);
      expect(
        find.ancestor(
          of: find.byWidget(customPaint),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(FluidBackground),
          matching: find.byType(ImageFiltered),
        ),
        findsNothing,
      );

      await tester.pumpWidget(
        buildTree(
          tickerEnabled: false,
          accessibleNavigation: false,
          disableAnimations: false,
        ),
      );
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        buildTree(
          tickerEnabled: true,
          accessibleNavigation: false,
          disableAnimations: false,
        ),
      );
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.pumpWidget(
        buildTree(
          tickerEnabled: true,
          accessibleNavigation: true,
          disableAnimations: false,
        ),
      );
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets('FluidTextField focus animation disposes cleanly without leaks', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FluidTextField(
            label: 'Name',
            hint: 'Enter name',
            icon: Icons.person,
            controller: controller,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'LoginScreen stops pulse ticker when TickerMode disabled or accessibleNavigation enabled',
    (tester) async {
      final transport = await _initSupabase(tester);
      try {
        Widget buildLogin({
          required bool tickerEnabled,
          required bool accessibleNavigation,
        }) => MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(accessibleNavigation: accessibleNavigation),
            child: TickerMode(enabled: tickerEnabled, child: child!),
          ),
          home: const LoginScreen(animateInTests: true),
        );

        await tester.pumpWidget(
          buildLogin(tickerEnabled: true, accessibleNavigation: false),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(tester.binding.hasScheduledFrame, isTrue);

        await tester.pumpWidget(
          buildLogin(tickerEnabled: false, accessibleNavigation: false),
        );
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(
          buildLogin(tickerEnabled: true, accessibleNavigation: false),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(tester.binding.hasScheduledFrame, isTrue);

        await tester.pumpWidget(
          buildLogin(tickerEnabled: true, accessibleNavigation: true),
        );
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);
      } finally {
        await _closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'LoginScreen wraps AutofillGroup, finishes autofill on success, guards isLoading before validation, wires role toggle, and handles logo errorBuilder',
    (tester) async {
      final authGate = Completer<void>();
      var tokenCalls = 0;
      final transport = await _initSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/token')) {
            tokenCalls++;
            await authGate.future;
            return http.Response(
              jsonEncode({
                'access_token': 'token',
                'refresh_token': 'refresh',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': {'id': 'resident-1', 'email': 'resident@example.com'},
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return http.Response('{}', 200, request: request);
        },
      );

      final textInputCalls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          textInputCalls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.textInput,
          null,
        ),
      );

      try {
        await tester.pumpWidget(
          DefaultAssetBundle(
            bundle: _FailingAssetBundle(
              failKeys: const {'assets/images/logo.png'},
            ),
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: const LoginScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(find.byType(AutofillGroup), findsOneWidget);
        final logoImage = tester.widget<Image>(find.byType(Image));
        expect(logoImage.image, isA<ResizeImage>());
        expect(
          (logoImage.image as ResizeImage).width,
          greaterThanOrEqualTo(58),
        );
        expect(find.byIcon(Icons.home_work_rounded), findsOneWidget);

        // Toggle role to Staff & Warden and back via Resident Sign Up quick switch.
        await tester.tap(find.text('Staff & Warden'));
        await tester.pumpAndSettle();
        expect(find.text('Staff & Warden Accounts'), findsOneWidget);
        expect(find.text('warden@example.com'), findsOneWidget);
        await tester.ensureVisible(find.text('Resident Sign Up'));
        await tester.tap(find.text('Resident Sign Up'));
        await tester.pumpAndSettle();
        expect(find.text("New to Sabari's Nest?"), findsOneWidget);

        // Enter valid credentials and start sign-in.
        await tester.enterText(
          find.byType(TextField).at(0),
          'resident@example.com',
        );
        await tester.enterText(find.byType(TextField).at(1), 'valid-password');
        final submit = find.widgetWithText(ElevatedButton, 'Sign In securely');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pump();
        expect(tokenCalls, 1);

        // While loading, form inputs and submit button are disabled and
        // extra taps/keyboard submit actions are ignored without triggering
        // empty-field validation.
        expect(
          tester.widget<TextField>(find.byType(TextField).at(0)).enabled,
          isFalse,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField).at(1)).enabled,
          isFalse,
        );
        final loadingButton = find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(ElevatedButton),
        );
        expect(tester.widget<ElevatedButton>(loadingButton).onPressed, isNull);
        tester
            .widget<TextField>(find.byType(TextField).at(0))
            .controller!
            .clear();
        await tester.tap(loadingButton, warnIfMissed: false);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(
          find.text('Please fill in both email and password'),
          findsNothing,
        );
        expect(tokenCalls, 1);

        authGate.complete();
        await tester.pumpAndSettle();
        expect(
          textInputCalls.any(
            (call) => call.method == 'TextInput.finishAutofillContext',
          ),
          isTrue,
        );
      } finally {
        if (!authGate.isCompleted) authGate.complete();
        await _closeSupabase(tester, transport);
      }
    },
  );

  group('PendingApprovalScreen lifecycle & realtime', () {
    testWidgets(
      'handles PostgresChangeEvent update/delete, AdminActionsBus user_deleted, and subscribe re-check',
      (tester) async {
        final fakeClient = _FakeSupabaseClient();
        final bus = AdminActionsBus.forTesting(client: fakeClient);
        addTearDown(bus.dispose);

        var refreshes = 0;
        var signOuts = 0;

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: PendingApprovalScreen(
              profile: _pendingProfile(userId: 'res-1'),
              client: fakeClient,
              adminActionsBus: bus,
              onRefresh: () async => refreshes++,
              onSignOut: () async => signOuts++,
            ),
          ),
        );
        await tester.pump();

        expect(fakeClient.createdChannels.length, greaterThanOrEqualTo(2));
        final profileChannel = fakeClient.createdChannels.firstWhere(
          (c) => c.name == 'resident_approval_res-1',
        );
        final busChannel = fakeClient.createdChannels.firstWhere(
          (c) => c.name == 'admin_actions',
        );

        // Initial subscribe re-checks approval status.
        profileChannel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump();
        expect(refreshes, 1);

        // Reconnect subscribe re-checks approval status.
        profileChannel.emitStatus(RealtimeSubscribeStatus.closed);
        profileChannel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump();
        expect(refreshes, 2);

        // Non-approved resident update does not trigger refresh.
        final eventTimestamp = DateTime.utc(2026, 10, 27, 12);
        profileChannel.emitPostgresChange(
          PostgresChangePayload(
            schema: 'public',
            table: 'profiles',
            commitTimestamp: eventTimestamp,
            eventType: PostgresChangeEvent.update,
            newRecord: {'id': 'res-1', 'role': 'student', 'is_approved': false},
            oldRecord: const {},
            errors: null,
          ),
        );
        await tester.pump();
        expect(refreshes, 2);

        // Approved update triggers refresh.
        profileChannel.emitPostgresChange(
          PostgresChangePayload(
            schema: 'public',
            table: 'profiles',
            commitTimestamp: eventTimestamp,
            eventType: PostgresChangeEvent.update,
            newRecord: {'id': 'res-1', 'role': 'student', 'is_approved': true},
            oldRecord: const {},
            errors: null,
          ),
        );
        await tester.pump();
        expect(refreshes, 3);

        // Promotion to staff role triggers refresh even without is_approved=true.
        profileChannel.emitPostgresChange(
          PostgresChangePayload(
            schema: 'public',
            table: 'profiles',
            commitTimestamp: eventTimestamp,
            eventType: PostgresChangeEvent.update,
            newRecord: {'id': 'res-1', 'role': 'admin', 'is_approved': false},
            oldRecord: const {},
            errors: null,
          ),
        );
        await tester.pump();
        expect(refreshes, 4);

        // Broadcast for a different user is ignored.
        busChannel.emitBroadcast({
          'event': 'user_deleted',
          'user_id': 'other-user',
        });
        await tester.pump();
        expect(signOuts, 0);

        // Broadcast targeting this user signs out.
        busChannel.emitBroadcast({'event': 'user_deleted', 'user_id': 'res-1'});
        await tester.pump();
        expect(signOuts, 1);

        // Postgres delete event signs out.
        profileChannel.emitPostgresChange(
          PostgresChangePayload(
            schema: 'public',
            table: 'profiles',
            commitTimestamp: eventTimestamp,
            eventType: PostgresChangeEvent.delete,
            newRecord: const {},
            oldRecord: const {'id': 'res-1'},
            errors: null,
          ),
        );
        await tester.pump();
        expect(signOuts, 2);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(profileChannel.unsubscribed, isTrue);
      },
    );

    testWidgets(
      'guards Sign Out with _isSigningOut, disables both buttons, catches errors via showAppFailure, and stops pulse ticker cleanly',
      (tester) async {
        final fakeClient = _FakeSupabaseClient();
        final bus = AdminActionsBus.forTesting(client: fakeClient);
        addTearDown(bus.dispose);

        final signOutGate = Completer<void>();
        var signOutCalls = 0;

        Widget buildPending({
          required bool tickerEnabled,
          required bool accessibleNavigation,
        }) => MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(accessibleNavigation: accessibleNavigation),
            child: TickerMode(enabled: tickerEnabled, child: child!),
          ),
          home: PendingApprovalScreen(
            profile: _pendingProfile(userId: 'res-2'),
            client: fakeClient,
            adminActionsBus: bus,
            onRefresh: () async {},
            onSignOut: () {
              signOutCalls++;
              return signOutGate.future;
            },
          ),
        );

        await tester.pumpWidget(
          buildPending(tickerEnabled: true, accessibleNavigation: false),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(tester.binding.hasScheduledFrame, isTrue);

        await tester.pumpWidget(
          buildPending(tickerEnabled: false, accessibleNavigation: false),
        );
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);

        await tester.pumpWidget(
          buildPending(tickerEnabled: true, accessibleNavigation: false),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(tester.binding.hasScheduledFrame, isTrue);

        await tester.pumpWidget(
          buildPending(tickerEnabled: true, accessibleNavigation: true),
        );
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);

        final signOutBtn = find.widgetWithText(BouncingButton, 'Sign Out');
        final checkBtn = find.widgetWithText(
          BouncingButton,
          'Check Approval Status',
        );
        await tester.ensureVisible(signOutBtn);
        await tester.tap(signOutBtn);
        await tester.pump();

        expect(signOutCalls, 1);
        expect(find.text('Signing out...'), findsOneWidget);
        expect(tester.widget<BouncingButton>(checkBtn).onTap, isNull);
        expect(
          tester
              .widget<BouncingButton>(
                find.widgetWithText(BouncingButton, 'Signing out...'),
              )
              .onTap,
          isNull,
        );

        signOutGate.completeError(StateError('signout error'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Something went wrong'), findsOneWidget);
        expect(find.text('Sign Out'), findsOneWidget);
        expect(tester.widget<BouncingButton>(checkBtn).onTap, isNotNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'SignupScreen pops back to LoginScreen via maybePop after dialog, enforces barrierDismissible: false, wraps AutofillGroup, and handles logo errorBuilder',
    (tester) async {
      final transport = await _initSupabase(tester);
      final textInputCalls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          textInputCalls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.textInput,
          null,
        ),
      );

      try {
        await tester.pumpWidget(
          DefaultAssetBundle(
            bundle: _FailingAssetBundle(
              failKeys: const {'assets/images/logo.png'},
            ),
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: const LoginScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        final signUpCta = find.widgetWithText(ElevatedButton, 'Sign Up');
        await tester.ensureVisible(signUpCta);
        await tester.tap(signUpCta);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();

        expect(find.byType(SignupScreen), findsOneWidget);
        expect(find.byType(AutofillGroup), findsOneWidget);
        final logoImage = tester.widget<Image>(find.byType(Image));
        expect(logoImage.image, isA<ResizeImage>());
        expect(
          (logoImage.image as ResizeImage).width,
          greaterThanOrEqualTo(46),
        );
        expect(find.byIcon(Icons.home_work_rounded), findsOneWidget);

        for (final entry in <int, String>{
          0: 'Resident',
          1: '9876543210',
          2: 'resident@example.com',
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
        final stopwatch = Stopwatch()..start();
        while (find.byType(AlertDialog).evaluate().isEmpty) {
          if (stopwatch.elapsed > const Duration(seconds: 5)) {
            fail('Timed out waiting for signup AlertDialog');
          }
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          textInputCalls.any(
            (call) => call.method == 'TextInput.finishAutofillContext',
          ),
          isTrue,
        );

        // Tapping outside scrim must NOT dismiss because barrierDismissible is false.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        // Even if the dialog is popped via system Back (without tapping OK),
        // SignupScreen calls Navigator.maybePop and returns to LoginScreen.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(SignupScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'LoginScreen and PendingApprovalScreen pause pulse tickers when backgrounded and resume on foreground',
    (tester) async {
      addTearDown(() {
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      final transport = await _initSupabase(tester);
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: const LoginScreen(animateInTests: true),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.binding.hasScheduledFrame, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isFalse);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isTrue);

        final fakeClient = _FakeSupabaseClient();
        final bus = AdminActionsBus.forTesting(client: fakeClient);
        addTearDown(bus.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: PendingApprovalScreen(
              profile: _pendingProfile(userId: 'res-lifecycle'),
              client: fakeClient,
              adminActionsBus: bus,
              onRefresh: () async {},
              onSignOut: () async {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.binding.hasScheduledFrame, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isFalse);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isTrue);
      } finally {
        await _closeSupabase(tester, transport);
      }
    },
  );
}
