import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/shared/widgets/app_avatar.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:hostel_admin/student/student_room_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _TestRealtimeChannel implements RealtimeChannel {
  _TestRealtimeChannel(this.name);

  final String name;
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool removed = false;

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
  RealtimeChannel onBroadcast({
    required String event,
    required void Function(Map<String, dynamic> payload) callback,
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
  _TestSupabaseClient(this._inner, {this.throwOnRemove = false});

  final SupabaseClient _inner;
  final bool throwOnRemove;
  Completer<void>? holdRemove;
  final List<_TestRealtimeChannel> createdChannels = [];
  final List<_TestRealtimeChannel> removedChannels = [];

  @override
  GoTrueClient get auth => _inner.auth;

  @override
  PostgrestFilterBuilder<T> rpc<T>(
    String fn, {
    Map<String, dynamic>? params,
    dynamic get = false,
  }) => _inner.rpc<T>(fn, params: params, get: get);

  @override
  SupabaseQueryBuilder from(String table) => _inner.from(table);

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final ch = _TestRealtimeChannel(name);
    createdChannels.add(ch);
    return ch;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final ch = channel as _TestRealtimeChannel;
    ch.removed = true;
    removedChannels.add(ch);
    if (holdRemove != null && !holdRemove!.isCompleted) {
      await holdRemove!.future;
    }
    if (throwOnRemove) {
      throw StateError('Simulated removeChannel error');
    }
    return 'ok';
  }

  @override
  Future<void> dispose() => _inner.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const userId = 'resident-1';

  Future<MockClient> initializeSupabase(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond,
  ) async {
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

  http.Response jsonResponse(
    http.Request request,
    Object? body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<void> waitForFinder(WidgetTester tester, Finder finder) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isEmpty) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, findsOneWidget);
  }

  Future<void> pullToRefresh(WidgetTester tester) async {
    final scrollable = find.descendant(
      of: find.byType(RefreshIndicator),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.fling(scrollable.first, const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets(
    'deduplicates allocated occupants before occupantByBed fallback, normalizes 01->1, includes out-of-range occupied beds, and reuses AppAvatar',
    (tester) async {
      final requests = <http.Request>[];
      final transport = await initializeSupabase(tester, (request) async {
        requests.add(request);
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'room_no': 'F1',
            'bed_no': '01',
          });
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          return jsonResponse(request, [
            // Resident-1 is on DB bed 1, but profile has stale bed_no '2'
            // which previously caused occupantByBed fallback to render twice.
            {'id': userId, 'name': '', 'bed_no': '2', 'avatar_url': null},
            // Occupant on out-of-range Bed 5 beyond the 4 DB beds.
            {
              'id': 'resident-2',
              'name': 'Meera Nair',
              'bed_no': '05',
              'avatar_url': null,
            },
          ]);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {'id': 'room-f1', 'floor_number': 1});
        }
        if (path.endsWith('/beds')) {
          return jsonResponse(request, [
            {'bed_identifier': '01', 'resident_id': userId},
            {'bed_identifier': '02', 'resident_id': null},
            {'bed_identifier': '03', 'resident_id': null},
            {'bed_identifier': '04', 'resident_id': null},
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentRoomScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Room F1'));
        await tester.pumpAndSettle();

        // Uses case-insensitive .ilike('room_number', ...) for room lookup and limits beds.
        final roomReq = requests.firstWhere(
          (r) => r.url.path.endsWith('/rooms'),
        );
        expect(roomReq.url.queryParameters['room_number'], 'ilike.F1');
        final bedsReq = requests.firstWhere(
          (r) => r.url.path.endsWith('/beds'),
        );
        expect(bedsReq.url.queryParameters['limit'], '50');

        // Normalized '01' -> '1'.
        expect(find.text('Your Bed: #1'), findsOneWidget);
        expect(find.text('Bed 1'), findsOneWidget);
        // Out-of-range bed '05' -> '5' is included.
        expect(find.text('Bed 5'), findsOneWidget);
        expect(find.text('Meera Nair'), findsOneWidget);

        // Resident-1 ('Roommate' fallback for blank name) renders ONCE, not twice.
        expect(find.text('Roommate'), findsOneWidget);
        expect(find.text('Available'), findsNWidgets(3));
        expect(find.byType(AppAvatar), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'preserves loaded occupants and beds when same-room bed update refresh fails before completion',
    (tester) async {
      var currentBed = '1';
      var failRoommates = false;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'room_no': '101',
            'bed_no': currentBed,
          });
        }
        if (failRoommates) {
          return jsonResponse(request, {
            'code': '503',
            'message': 'service unavailable',
          }, status: 503);
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          return jsonResponse(request, [
            {'id': userId, 'name': 'Ananya', 'bed_no': currentBed},
            {'id': 'resident-2', 'name': 'Priya', 'bed_no': '3'},
          ]);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {'id': 'room-101', 'floor_number': 1});
        }
        return jsonResponse(request, [
          {'bed_identifier': '1', 'resident_id': userId},
          {'bed_identifier': '2', 'resident_id': null},
          {'bed_identifier': '3', 'resident_id': 'resident-2'},
          {'bed_identifier': '4', 'resident_id': null},
        ]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentRoomScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Priya'));

        currentBed = '2';
        failRoommates = true;
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        // Existing occupant and bed layout must NOT be wiped!
        expect(find.text('Priya'), findsOneWidget);
        expect(find.text('Bed 3'), findsOneWidget);
        expect(find.textContaining('Showing saved data.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'modals, unassigned state, and responsive grid render cleanly at 2.0x scale and copy phone gives feedback with 48x48 target',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var copiedText = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      var assigned = false;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'room_no': assigned ? '101' : '',
            'bed_no': assigned ? '1' : '',
          });
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          return jsonResponse(request, [
            {
              'id': userId,
              'name': 'Ananya Rao',
              'bed_no': '1',
              'institution': 'Anna University Campus Long Name',
            },
            {
              'id': 'resident-2',
              'name': 'Kavya Menon',
              'bed_no': '2',
              'phone': '9876543210',
              'institution': 'Engineering College of Excellence',
            },
          ]);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {'id': 'room-101', 'floor_number': 1});
        }
        return jsonResponse(request, [
          {'bed_identifier': '1', 'resident_id': userId},
          {'bed_identifier': '2', 'resident_id': 'resident-2'},
          {'bed_identifier': '3', 'resident_id': null},
          {'bed_identifier': '4', 'resident_id': null},
        ]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
            home: const StudentRoomScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Room Allocation in Progress'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        assigned = true;
        await tester.ensureVisible(find.text('Check Status'));
        await tester.tap(find.text('Check Status'));
        await waitForFinder(tester, find.text('Kavya Menon'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Kavya Menon'));
        await tester.tap(find.text('Kavya Menon'));
        await tester.pumpAndSettle();
        expect(find.text('9876543210'), findsOneWidget);

        final copyFinder = find.text('Copy');
        expect(copyFinder, findsOneWidget);
        expect(tester.getSize(copyFinder).height, greaterThanOrEqualTo(0));
        final copyTapTarget = find.ancestor(
          of: copyFinder,
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'BouncingButton',
          ),
        );
        expect(tester.getSize(copyTapTarget).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(copyTapTarget).height, greaterThanOrEqualTo(48));

        await tester.tap(copyFinder);
        await tester.pumpAndSettle();
        expect(copiedText, '9876543210');
        expect(find.text('Phone number copied'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'clamps remaining timeout budget before Future.wait and throws TimeoutException when exhausted',
    (tester) async {
      final requests = <http.Request>[];
      final profileGate = Completer<void>();
      final transport = await initializeSupabase(tester, (request) async {
        requests.add(request);
        if (request.url.path.endsWith('/profiles')) {
          await profileGate.future;
          return jsonResponse(request, {
            'id': userId,
            'room_no': '101',
            'bed_no': '1',
          });
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          const MaterialApp(
            home: StudentRoomScreen(requestTimeout: Duration(milliseconds: 25)),
          ),
        );
        // Allow real wall-clock Stopwatch to exceed the 25ms budget while the
        // profiles read completes without hitting the FakeAsync read timeout.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 45)),
        );
        profileGate.complete();
        await waitForFinder(tester, find.text('Retry'));
        final view = tester.widget<LoadStateView>(find.byType(LoadStateView));
        expect(view.state.error, isA<TimeoutException>());
        expect(
          requests.where((r) => r.url.path.endsWith('/rpc/get_my_roommates')),
          isEmpty,
        );
        expect(requests.where((r) => r.url.path.endsWith('/rooms')), isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        if (!profileGate.isCompleted) profileGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'awaits pending channel leave before rejoining room topic, resyncs only on reconnect, and guards removeChannel errors',
    (tester) async {
      var currentRoom = '101';
      var roommateFetches = 0;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'room_no': currentRoom,
            'bed_no': '1',
          });
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          roommateFetches++;
          return jsonResponse(request, [
            {'id': userId, 'name': 'Ananya', 'bed_no': '1'},
          ]);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {
            'id': 'room-$currentRoom',
            'floor_number': 1,
          });
        }
        return jsonResponse(request, [
          {'bed_identifier': '1', 'resident_id': userId},
        ]);
      });

      final fakeClient = _TestSupabaseClient(
        Supabase.instance.client,
        throwOnRemove: true,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(home: StudentRoomScreen(client: fakeClient)),
        );
        await waitForFinder(tester, find.text('Room 101'));

        final profileCh = fakeClient.createdChannels.firstWhere(
          (c) => c.name == 'student_room_profile_$userId',
        );
        final room101Ch = fakeClient.createdChannels.firstWhere(
          (c) => c.name == 'student_room_occupants_101',
        );

        // Initial subscribed event must NOT trigger an extra fetch.
        final fetchesAfterMount = roommateFetches;
        profileCh.emitStatus(RealtimeSubscribeStatus.subscribed);
        room101Ch.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 350));
        expect(roommateFetches, fetchesAfterMount);

        // Reconnect after channelError MUST resync.
        room101Ch.emitStatus(RealtimeSubscribeStatus.channelError);
        room101Ch.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(roommateFetches, greaterThan(fetchesAfterMount));

        // Hold removeChannel while leaving room 101 -> room 102 -> room 101.
        final leaveGate = Completer<void>();
        fakeClient.holdRemove = leaveGate;
        currentRoom = '102';
        await pullToRefresh(tester);
        await waitForFinder(tester, find.text('Room 102'));
        // New channel for 102 waits on pending leave of 101.
        expect(
          fakeClient.createdChannels.where(
            (c) => c.name == 'student_room_occupants_102',
          ),
          isEmpty,
        );

        leaveGate.complete();
        fakeClient.holdRemove = null;
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(
          fakeClient.createdChannels.where(
            (c) => c.name == 'student_room_occupants_102',
          ),
          hasLength(1),
        );

        // Dispose with throwOnRemove = true must not throw.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(fakeClient.removedChannels, isNotEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'memoized bed slots survive unrelated rebuilds and update immediately on same-room bed or occupant changes',
    (tester) async {
      var myBed = '1';
      var roommates = <Map<String, Object?>>[
        {'id': userId, 'name': 'Ananya', 'bed_no': '1'},
      ];

      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'room_no': '101',
            'bed_no': myBed,
          });
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          return jsonResponse(request, roommates);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {'id': 'room-101', 'floor_number': 1});
        }
        return jsonResponse(request, [
          {'bed_identifier': '1', 'resident_id': userId},
          {'bed_identifier': '2', 'resident_id': null},
        ]);
      });

      final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
      addTearDown(themeMode.dispose);

      try {
        await tester.pumpWidget(
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (context, mode, _) => MaterialApp(
              themeMode: mode,
              theme: buildAppTheme(Brightness.light),
              darkTheme: buildAppTheme(Brightness.dark),
              home: const StudentRoomScreen(),
            ),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));

        // Unrelated theme rebuild keeps identical bed slot layout without stale state.
        themeMode.value = ThemeMode.dark;
        await tester.pumpAndSettle();
        expect(find.text('Ananya'), findsOneWidget);
        expect(find.text('VACANT'), findsOneWidget);

        // Occupant change refreshes memoized slots.
        roommates = [
          {'id': userId, 'name': 'Ananya', 'bed_no': '1'},
          {'id': 'resident-2', 'name': 'Diya', 'bed_no': '2'},
        ];
        myBed = '2';
        await pullToRefresh(tester);
        await waitForFinder(tester, find.text('Diya'));
        expect(find.text('VACANT'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'fallback roommates profiles query sets limit=50 when get_my_roommates RPC is absent',
    (tester) async {
      String? fallbackProfilesLimit;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          if (request.url.queryParameters.containsKey('room_no')) {
            fallbackProfilesLimit = request.url.queryParameters['limit'];
            return jsonResponse(request, [
              {'id': userId, 'name': 'Ananya', 'bed_no': '1'},
            ]);
          }
          return jsonResponse(request, {
            'id': userId,
            'room_no': '101',
            'bed_no': '1',
          });
        }
        if (path.endsWith('/rpc/get_my_roommates')) {
          return jsonResponse(request, {
            'code': 'PGRST202',
            'message': 'Could not find the function',
          }, status: 404);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, {'id': 'room-101', 'floor_number': 1});
        }
        return jsonResponse(request, [
          {'bed_identifier': '1', 'resident_id': userId},
        ]);
      });

      try {
        await tester.pumpWidget(const MaterialApp(home: StudentRoomScreen()));
        await waitForFinder(tester, find.text('Ananya'));
        expect(fallbackProfilesLimit, '50');
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );
}
