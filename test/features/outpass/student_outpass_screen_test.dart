import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/state/tab_activity_scope.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/outpass_active_pass_view.dart';
import 'package:hostel_admin/features/outpass/student_outpass_screen.dart';
import 'package:hostel_admin/shared/widgets/app_avatar.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/shared/widgets/barcode_painter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRealtimeChannel implements RealtimeChannel {
  _FakeRealtimeChannel({required this.name, required this.opts});

  final String name;
  final RealtimeChannelConfig opts;
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool unsubscribed = false;

  void emitStatus(RealtimeSubscribeStatus status, [Object? error]) {
    _subscribeCb?.call(status, error);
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
  }) => this;

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) {
    _subscribeCb = callback;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSupabaseClient implements SupabaseClient {
  _TestSupabaseClient(this._inner);

  final SupabaseClient _inner;
  final List<_FakeRealtimeChannel> createdChannels = [];
  final List<_FakeRealtimeChannel> removedChannels = [];

  @override
  GoTrueClient get auth => _inner.auth;

  @override
  SupabaseQueryBuilder from(String table) => _inner.from(table);

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final fake = _FakeRealtimeChannel(name: name, opts: opts);
    createdChannels.add(fake);
    return fake;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final fake = channel as _FakeRealtimeChannel;
    fake.unsubscribed = true;
    removedChannels.add(fake);
    return 'ok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const residentId = 'resident-screen-1';
  const adminId = 'admin-screen-1';

  http.Response jsonResponse(
    http.Request request,
    Object body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<SupabaseClient> createClient(
    MockClient transport, {
    String userId = residentId,
  }) async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'sb_publishable_test',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'test-session-token',
        'token_type': 'bearer',
        'user': {'id': userId},
      }),
    );
    return client;
  }

  Future<MockClient> initSupabase(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond, {
    String userId = residentId,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(respond);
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
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-session-token',
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

  Future<void> disposeSupabase(
    WidgetTester tester,
    MockClient transport,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() condition) async {
    final stopwatch = Stopwatch()..start();
    while (!condition()) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump();
    expect(condition(), isTrue);
  }

  tearDown(TimeService.resetForTesting);

  testWidgets(
    'mid-load auth switch throws AppSessionExpiredException instead of sticking loading',
    (tester) async {
      final readGate = Completer<void>();
      final transport = await initSupabase(tester, (request) async {
        await readGate.future;
        return jsonResponse(request, {
          'name': 'Resident',
          'role': 'student',
          'room_no': '101',
          'bed_no': 'A',
          'avatar_url': null,
        });
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token',
              'token_type': 'bearer',
              'user': {'id': 'resident-switched'},
            }),
          ),
        );
        readGate.complete();

        await waitUntil(
          tester,
          () => find.textContaining('Session expired').evaluate().isNotEmpty,
        );
        final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
        expect(view.state.isLoading, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        if (!readGate.isCompleted) readGate.complete();
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'admin status update filters pending rows, limits active query, and reverts on 0-row conflict or UID switch',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 6, 0),
      );
      http.Request? activeAdminQuery;
      http.Request? patchRequest;
      final patchGate = Completer<void>();
      var holdPatch = false;

      final transport = await initSupabase(tester, userId: adminId, (
        request,
      ) async {
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/outpasses')) {
          patchRequest = request;
          if (holdPatch) {
            await patchGate.future;
            return jsonResponse(request, {'id': 'pass-pending-1'});
          }
          return jsonResponse(request, {
            'code': 'PGRST116',
            'details': '0 rows',
            'hint': null,
            'message': 'No matching pending pass',
          }, status: 406);
        }
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Warden Admin',
            'role': 'admin',
            'room_no': null,
            'bed_no': null,
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            activeAdminQuery = request;
            return jsonResponse(request, [
              {
                'id': 'pass-pending-1',
                'student_id': 'student-1',
                'status': 'pending',
                'destination': 'Railway Station',
                'purpose': 'Going home',
                'leave_type': 'Weekend',
                'departure_time': '2026-10-12T08:00:00Z',
                'return_time': '2026-10-13T15:00:00Z',
                'created_at': '2026-10-12T05:00:00Z',
                'profiles': {'name': 'Aarav', 'room_no': '102'},
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(tester, () => find.text('Aarav').evaluate().isNotEmpty);

        expect(activeAdminQuery, isNotNull);
        expect(activeAdminQuery!.url.queryParameters['limit'], isNotNull);
        expect(find.text('New Request'), findsNothing);

        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Approve'));
        await tester.tap(find.text('Approve'));
        await waitUntil(tester, () => patchRequest != null);
        await waitUntil(
          tester,
          () =>
              find.textContaining('Information changed.').evaluate().isNotEmpty,
        );

        expect(
          patchRequest!.url.queryParameters['status'],
          'in.("pending","Pending")',
        );
        expect(patchRequest!.url.queryParameters['select'], 'id');
        expect(find.text('Outpass approved.'), findsNothing);
        expect(find.text('Pending'), findsOneWidget);

        // Clear the first SnackBar before testing post-await UID switch during PATCH.
        ScaffoldMessenger.of(tester.element(find.byType(StudentOutpassScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        holdPatch = true;
        patchRequest = null;
        await tester.ensureVisible(find.text('Approve'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve'));
        await waitUntil(tester, () => patchRequest != null);
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token',
              'token_type': 'bearer',
              'user': {'id': 'admin-other'},
            }),
          ),
        );
        patchGate.complete();
        await waitUntil(
          tester,
          () => find.textContaining('Session expired').evaluate().isNotEmpty,
        );
        expect(find.text('Outpass approved.'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!patchGate.isCompleted) patchGate.complete();
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'realtime reconnects resync without initial double-fetch, and onSubmitted fetches immediately',
    (tester) async {
      // 10:00 IST -> 04:30 UTC
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );

      var activeOutpassGets = 0;
      var createdPass = false;
      final transport = MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/outpasses')) {
          createdPass = true;
          return jsonResponse(request, <Object>[]);
        }
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            activeOutpassGets++;
            if (createdPass) {
              return jsonResponse(request, [
                {
                  'id': 'new-pass-1',
                  'student_id': residentId,
                  'status': 'pending',
                  'destination': 'City Mall',
                  'purpose': '',
                  'leave_type': 'Day Out',
                  'departure_time': '2026-10-12T05:00:00Z',
                  'return_time': '2026-10-12T15:30:00Z',
                  'created_at': '2026-10-12T04:30:00Z',
                },
              ]);
            }
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await createClient(transport));
      final client = _TestSupabaseClient(inner);

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: StudentOutpassScreen(client: client),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('No Active Gate Pass').evaluate().isNotEmpty,
        );
        expect(activeOutpassGets, 1);
        expect(client.createdChannels, hasLength(2));

        // Initial subscribed event must NOT cause a double fetch.
        client.createdChannels[0].emitStatus(
          RealtimeSubscribeStatus.subscribed,
        );
        client.createdChannels[1].emitStatus(
          RealtimeSubscribeStatus.subscribed,
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(activeOutpassGets, 1);

        // Channel drop + reconnect triggers resync.
        client.createdChannels[0].emitStatus(
          RealtimeSubscribeStatus.channelError,
          'dropped',
        );
        client.createdChannels[0].emitStatus(
          RealtimeSubscribeStatus.subscribed,
        );
        await tester.pump(const Duration(milliseconds: 350));
        await waitUntil(tester, () => activeOutpassGets == 2);

        // Switch to New Request and submit -> immediately starts fetch on Tab 0.
        await tester.tap(find.text('New Request'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'City Mall');
        await tester.pump();
        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Submit Outpass Request'));

        // Immediately after POST finishes, activeOutpassGets increments without 300ms delay.
        await waitUntil(
          tester,
          () => find.text('DIGITAL GATE PASS').evaluate().isNotEmpty,
        );
        expect(activeOutpassGets, greaterThanOrEqualTo(3));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
      expect(client.removedChannels, hasLength(2));
    },
  );

  testWidgets(
    'ticker transitions active pass to OVERDUE at exact return_time and renders AppAvatar',
    (tester) async {
      // 10:00 IST -> 04:30 UTC
      var fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
      TimeService.configureForTesting(clock: () => fakeUtc);

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': '  Alice   Bob  ',
            'role': 'student',
            'room_no': '204',
            'bed_no': 'B',
            'avatar_url': 'http://insecure.example.com/a.png',
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            return jsonResponse(request, [
              {
                'id': 'active-pass-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'Campus',
                'purpose': 'Lab',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T04:00:00Z',
                'return_time': '2026-10-12T04:31:00Z',
                'created_at': '2026-10-12T03:00:00Z',
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('ACTIVE • OUTSIDE').evaluate().isNotEmpty,
        );
        expect(find.byType(AppAvatar), findsOneWidget);

        // Advance to exact return_time (04:31:00 UTC) and let the 1-minute ticker fire.
        fakeUtc = DateTime.utc(2026, 10, 12, 4, 31, 0);
        await tester.pump(const Duration(minutes: 1));

        expect(find.text('OVERDUE'), findsOneWidget);
        expect(find.text('Gate Pass Approved'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'deduplicates past rows for MotionSliverList and disables withdraw when op id is null',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            return jsonResponse(request, [
              {
                'id': null,
                'student_id': residentId,
                'status': 'pending',
                'destination': 'Home',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T06:00:00Z',
                'return_time': '2026-10-12T15:30:00Z',
                'created_at': '2026-10-12T04:00:00Z',
              },
            ]);
          }
          // Duplicate IDs returned from server must be deduplicated cleanly.
          return jsonResponse(request, [
            {
              'id': 'dup-1',
              'status': 'completed',
              'destination': 'Mall',
              'leave_type': 'Day Out',
              'created_at': '2026-10-10T04:00:00Z',
            },
            {
              'id': 'dup-1',
              'status': 'completed',
              'destination': 'Mall',
              'leave_type': 'Day Out',
              'created_at': '2026-10-10T04:00:00Z',
            },
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('Cancel & Withdraw Request').evaluate().isNotEmpty,
        );

        // Null-id pass must not be tappable for withdrawal.
        await tester.ensureVisible(find.text('Cancel & Withdraw Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel & Withdraw Request'));
        await tester.pumpAndSettle();
        expect(find.text('Withdraw Request?'), findsNothing);

        // Scroll back to top and switch to Past History.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Past History'));
        await tester.pumpAndSettle();
        expect(find.text('1 record'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'segmented tabs expose selected semantics, help sheet scrolls cleanly, RTL and dark 320px/2.0x have zero overflow',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final previousDark = isBlackAndWhiteTheme.value;
      isBlackAndWhiteTheme.value = false;
      addTearDown(() => isBlackAndWhiteTheme.value = previousDark);

      String? copiedPhone;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedPhone = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident Student',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            return jsonResponse(request, [
              {
                'id': 'approved-pass-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'City Center Mall',
                'purpose': 'Books',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T06:00:00Z',
                'return_time': '2026-10-12T15:30:00Z',
                'created_at': '2026-10-12T04:00:00Z',
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      final semantics = tester.ensureSemantics();
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
        previousOnError?.call(details);
      };

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
            ),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('DIGITAL GATE PASS').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final activeTabSemantics = tester
            .getSemantics(find.text('Active Pass'))
            .getSemanticsData();
        final newTabSemantics = tester
            .getSemantics(find.text('New Request'))
            .getSemanticsData();
        expect(activeTabSemantics.flagsCollection.isButton, isTrue);
        expect(activeTabSemantics.flagsCollection.isSelected, Tristate.isTrue);
        expect(
          activeTabSemantics.flagsCollection.isInMutuallyExclusiveGroup,
          isTrue,
        );
        expect(newTabSemantics.flagsCollection.isSelected, Tristate.isFalse);
        expect(
          tester.getSize(find.text('Active Pass').first).height,
          greaterThan(0),
        );

        // Open Hostel Helpline sheet at short 320x640 / 2.0x text scale.
        await tester.ensureVisible(find.text('Hostel Helpline'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hostel Helpline'));
        await tester.pumpAndSettle();

        expect(find.byType(SingleChildScrollView), findsWidgets);
        await tester.ensureVisible(find.text('+91 94422 10001'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('+91 94422 10001'));
        await tester.pump();
        expect(copiedPhone, '+91 94422 10001');
        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        FlutterError.onError = previousOnError;
        semantics.dispose();
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'clamps _selectedTab from New Request to Active Passes when client role becomes admin',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      final residentTransport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        return jsonResponse(request, <Object>[]);
      });
      final adminTransport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Warden Admin',
            'role': 'admin',
            'room_no': null,
            'bed_no': null,
            'avatar_url': null,
          });
        }
        return jsonResponse(request, <Object>[]);
      });

      late SupabaseClient residentInner;
      late SupabaseClient adminInner;
      await tester.runAsync(() async {
        residentInner = await createClient(residentTransport);
        adminInner = await createClient(adminTransport, userId: adminId);
      });
      final residentClient = _TestSupabaseClient(residentInner);
      final adminClient = _TestSupabaseClient(adminInner);

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: StudentOutpassScreen(client: residentClient),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('No Active Gate Pass').evaluate().isNotEmpty,
        );

        await tester.tap(find.text('New Request'));
        await tester.pumpAndSettle();
        expect(find.text('Select Leave Type'), findsOneWidget);

        // Switch client to admin while on Tab 1 -> clamps to Tab 0 (Admin empty active passes).
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: StudentOutpassScreen(client: adminClient),
          ),
        );
        await waitUntil(
          tester,
          () => find
              .text('No students have active gate passes.')
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Select Leave Type'), findsNothing);
        expect(find.text('New Request'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await residentInner.dispose();
          await adminInner.dispose();
          residentTransport.close();
          adminTransport.close();
        });
      }
    },
  );

  testWidgets('shows Scan Gate Pass CTA only when _isAdmin is true', (
    tester,
  ) async {
    TimeService.configureForTesting(
      clock: () => DateTime.utc(2026, 10, 12, 4, 30),
    );
    final residentTransport = MockClient((request) async {
      if (request.url.path.endsWith('/profiles')) {
        return jsonResponse(request, {
          'name': 'Resident',
          'role': 'student',
          'room_no': '101',
          'bed_no': '1',
          'avatar_url': null,
        });
      }
      return jsonResponse(request, <Object>[]);
    });
    final adminTransport = MockClient((request) async {
      if (request.url.path.endsWith('/profiles')) {
        return jsonResponse(request, {
          'name': 'Warden Admin',
          'role': 'admin',
          'room_no': null,
          'bed_no': null,
          'avatar_url': null,
        });
      }
      return jsonResponse(request, <Object>[]);
    });

    late SupabaseClient residentInner;
    late SupabaseClient adminInner;
    await tester.runAsync(() async {
      residentInner = await createClient(residentTransport);
      adminInner = await createClient(adminTransport, userId: adminId);
    });
    final residentClient = _TestSupabaseClient(residentInner);
    final adminClient = _TestSupabaseClient(adminInner);

    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: StudentOutpassScreen(client: residentClient),
        ),
      );
      await waitUntil(
        tester,
        () => find.text('No Active Gate Pass').evaluate().isNotEmpty,
      );
      expect(find.text('Scan Gate Pass'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: StudentOutpassScreen(client: adminClient),
        ),
      );
      await waitUntil(
        tester,
        () => find
            .text('No students have active gate passes.')
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();
      final cta = find.text('Scan Gate Pass');
      expect(cta, findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('scan-gate-pass-cta'))).height,
        greaterThanOrEqualTo(48),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await residentInner.dispose();
        await adminInner.dispose();
        residentTransport.close();
        adminTransport.close();
      });
    }
  });

  testWidgets(
    'activeQuery selects qr_code_data without unused signature columns and renders signed SN2 pass',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      final signedToken =
          'SN2.${base64UrlEncode(utf8.encode(jsonEncode({'v': 2, 'kind': 'outpass', 'sub': residentId, 'pass_id': 'signed-pass-1', 'kid': 'k-1', 'nbf': 1760000000, 'exp': 1760050000}))).replaceAll('=', '')}.mocksig';
      String? activeSelectParam;

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident Student',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            activeSelectParam = request.url.queryParameters['select'];
            return jsonResponse(request, [
              {
                'id': 'signed-pass-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'City Mall',
                'purpose': 'Errands',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T06:00:00Z',
                'return_time': '2026-10-12T15:30:00Z',
                'created_at': '2026-10-12T04:00:00Z',
                'qr_code_data': signedToken,
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find
              .byKey(const ValueKey('outpass-signed-qr-code'))
              .evaluate()
              .isNotEmpty,
        );

        expect(activeSelectParam, isNotNull);
        expect(activeSelectParam, contains('qr_code_data'));
        expect(activeSelectParam, isNot(contains('qr_signature')));
        expect(activeSelectParam, isNot(contains('signed_kid')));

        final view = tester.widget<OutpassActivePassView>(
          find.byType(OutpassActivePassView),
        );
        expect(view.activePass['qr_code_data'], signedToken);
        final qrPaint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('outpass-signed-qr-code')),
        );
        expect((qrPaint.painter as EncodedBarcodePainter).data, signedToken);
        expect(find.text('Tap QR to enlarge for gate scanner'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'falls back cleanly on 42703 and PGRST204 when qr_code_data column is missing',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      final activeSelects = <String>[];

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident Student',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            final selectParam = request.url.queryParameters['select'] ?? '';
            activeSelects.add(selectParam);
            if (selectParam.contains('qr_code_data')) {
              return jsonResponse(request, {
                'code': activeSelects.length == 1 ? '42703' : 'PGRST204',
                'message': 'column outpasses.qr_code_data does not exist',
              }, status: 400);
            }
            return jsonResponse(request, [
              {
                'id': 'legacy-pass-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'Main Gate',
                'purpose': 'Errands',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T06:00:00Z',
                'return_time': '2026-10-12T15:30:00Z',
                'created_at': '2026-10-12T04:00:00Z',
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('DIGITAL GATE PASS').evaluate().isNotEmpty,
        );

        expect(activeSelects, hasLength(2));
        expect(activeSelects.first, contains('qr_code_data'));
        expect(activeSelects.last, isNot(contains('qr_code_data')));
        expect(find.text('Could not load outpasses.'), findsNothing);
        expect(find.text('Main Gate'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'pauses active pass ticker when tab is inactive or app is backgrounded and refreshes when active again',
    (tester) async {
      var fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
      TimeService.configureForTesting(clock: () => fakeUtc);
      addTearDown(() {
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Resident Student',
            'role': 'student',
            'room_no': '101',
            'bed_no': '1',
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            return jsonResponse(request, [
              {
                'id': 'active-pass-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'Campus',
                'purpose': 'Lab',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T04:00:00Z',
                'return_time': '2026-10-12T04:31:00Z',
                'created_at': '2026-10-12T03:00:00Z',
              },
            ]);
          }
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        var tabActive = true;
        late StateSetter setTabActive;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: StatefulBuilder(
              builder: (context, setState) {
                setTabActive = setState;
                return TabActivityScope(
                  active: tabActive,
                  child: const StudentOutpassScreen(),
                );
              },
            ),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('ACTIVE • OUTSIDE').evaluate().isNotEmpty,
        );

        // Hide tab in LazyIndexedStack: ticker cancels and does not rebuild while hidden.
        setTabActive(() => tabActive = false);
        await tester.pump();
        fakeUtc = DateTime.utc(2026, 10, 12, 4, 31, 0);
        await tester.pump(const Duration(minutes: 2));
        expect(find.text('OVERDUE'), findsNothing);

        // Reactivate tab: rebuild reflects elapsed overdue state and restarts ticker.
        setTabActive(() => tabActive = true);
        await tester.pump();
        expect(find.text('OVERDUE'), findsOneWidget);

        // Background app: ticker stops firing until resumed.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        fakeUtc = DateTime.utc(2026, 10, 12, 4, 35, 0);
        await tester.pump(const Duration(minutes: 2));
        expect(find.text('Curfew Exceeded by 4m'), findsNothing);

        // Resume app: state refreshes immediately without waiting another minute.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('Curfew Exceeded by 4m'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'archives expired approved/pending active passes in reverse order and sorts past history descending by created_at',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 12, 0),
      );

      final transport = await initSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'name': 'Warden Admin',
            'role': 'admin',
            'room_no': null,
            'bed_no': null,
            'avatar_url': null,
          });
        }
        if (request.url.path.endsWith('/outpasses')) {
          final orParam = request.url.queryParameters['or'] ?? '';
          if (orParam.contains('pending')) {
            return jsonResponse(request, [
              {
                'id': 'exp-1',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'Expired Approved Older',
                'purpose': 'Errand',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T05:00:00Z',
                'return_time': '2026-10-12T09:00:00Z',
                'created_at': '2026-10-12T06:00:00Z',
                'profiles': {'name': 'Riya', 'room_no': '101'},
              },
              {
                'id': 'exp-2',
                'student_id': residentId,
                'status': 'pending',
                'destination': 'Expired Pending EqualTs',
                'purpose': 'Visit',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T06:00:00Z',
                'return_time': '2026-10-12T10:00:00Z',
                'created_at': '2026-10-12T06:00:00Z',
                'profiles': {'name': 'Meera', 'room_no': '102'},
              },
              {
                'id': 'still-active',
                'student_id': residentId,
                'status': 'approved',
                'destination': 'Active Future Pass',
                'purpose': 'Lab',
                'leave_type': 'Day Out',
                'departure_time': '2026-10-12T11:00:00Z',
                'return_time': '2026-10-12T18:00:00Z',
                'created_at': '2026-10-12T10:00:00Z',
                'profiles': {'name': 'Ananya', 'room_no': '103'},
              },
            ]);
          }
          return jsonResponse(request, [
            {
              'id': 'past-oldest',
              'student_id': residentId,
              'status': 'completed',
              'destination': 'Past Invalid Date',
              'purpose': 'Home',
              'leave_type': 'Home Visit',
              'departure_time': '2026-10-01T08:00:00Z',
              'return_time': '2026-10-02T18:00:00Z',
              'created_at': 'invalid-date',
              'profiles': {'name': 'Kiran', 'room_no': '104'},
            },
            {
              'id': 'past-newest',
              'student_id': residentId,
              'status': 'rejected',
              'destination': 'Past Newest',
              'purpose': 'Trip',
              'leave_type': 'Day Out',
              'departure_time': '2026-10-12T07:00:00Z',
              'return_time': '2026-10-12T08:00:00Z',
              'created_at': '2026-10-12T08:00:00Z',
              'profiles': {'name': 'Neha', 'room_no': '105'},
            },
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentOutpassScreen(),
          ),
        );
        await waitUntil(
          tester,
          () => find.text('Ananya').evaluate().isNotEmpty,
        );
        expect(find.text('1 record'), findsOneWidget);

        await tester.tap(find.text('Past History'));
        await tester.pumpAndSettle();
        expect(find.text('4 records'), findsOneWidget);

        // Verify descending order with deterministic seq tie-breaking on equal created_at:
        // Neha (08:00) -> Meera (06:00, seq 0) -> Riya (06:00, seq 1) -> Kiran (2000 fallback).
        final yNewest = tester.getTopLeft(find.text('Neha')).dy;
        final yExp2 = tester.getTopLeft(find.text('Meera')).dy;
        expect(yNewest, lessThan(yExp2));

        await tester.scrollUntilVisible(
          find.text('Riya'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final yExp2After = tester.getTopLeft(find.text('Meera')).dy;
        final yExp1 = tester.getTopLeft(find.text('Riya')).dy;
        expect(yExp2After, lessThan(yExp1));

        await tester.scrollUntilVisible(
          find.text('Kiran'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Kiran'), findsOneWidget);
        if (find.text('Riya').evaluate().isNotEmpty) {
          expect(
            tester.getTopLeft(find.text('Riya')).dy,
            lessThan(tester.getTopLeft(find.text('Kiran')).dy),
          );
        }
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );
}
