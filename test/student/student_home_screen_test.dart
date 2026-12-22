import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/student/student_home_screen.dart';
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
    WidgetTester tester, {
    required Future<http.Response> Function(http.Request) handler,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(handler);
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

  Future<void> waitForFinder(
    WidgetTester tester,
    Finder finder, {
    bool visible = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isNotEmpty != visible) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, visible ? findsOneWidget : findsNothing);
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets(
    'normalizes blank room/bed strings, applies normalizedBedNumber, and formats Money + billingLabel',
    (tester) async {
      final initial = AccountProfile.fromJson({
        'id': userId,
        'role': 'student',
        'name': 'Ananya Rao',
        'room_no': '   ',
        'bed_no': '   ',
        'is_approved': true,
      }, userId: userId);

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            return jsonResponse(request, {
              'profile': {
                'name': 'Ananya Rao',
                'room_no': '101',
                'bed_no': 'Bed 02',
              },
              'invoices': [
                {
                  'id': 'inv-oct',
                  'amount_due': 6250,
                  'amount_paid': 0,
                  'status': 'pending',
                  'month_year': 'October 2026',
                  'due_date': '2026-10-10',
                },
                {
                  'id': 'inv-sep',
                  'amount_due': 6250,
                  'amount_paid': 0,
                  'status': 'overdue',
                  'month_year': 'September 2026',
                  'due_date': '2026-09-10',
                },
              ],
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StudentHomeScreen(
                initialProfile: initial,
                onNavigateTab: (_) {},
              ),
            ),
          ),
        );
        expect(find.text('Room not assigned yet'), findsOneWidget);

        // Trigger a fresh refresh so server room/bed ('101' / 'Bed 02') loads.
        final scrollable = find.descendant(
          of: find.byType(RefreshIndicator),
          matching: find.byType(SingleChildScrollView),
        );
        await tester.fling(scrollable.first, const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await waitForFinder(tester, find.text('Room 101 • Bed 2'));

        expect(find.text('September 2026 +1 more Rent'), findsOneWidget);
        expect(find.text('₹12,500'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets('scopes realtime channel topic to user id', (tester) async {
    final transport = await initializeSupabase(
      tester,
      handler: (request) async {
        if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
          return jsonResponse(request, {
            'profile': {'name': 'Ananya', 'room_no': '101', 'bed_no': 'A'},
            'invoices': <Object>[],
          });
        }
        return jsonResponse(request, <Object>[]);
      },
    );
    final fakeClient = _TestSupabaseClient(Supabase.instance.client);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StudentHomeScreen(client: fakeClient, onNavigateTab: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        fakeClient.createdChannels.map((c) => c.name),
        contains('student_home:mess:$userId'),
      );
      expect(tester.takeException(), isNull);
    } finally {
      await closeSupabase(tester, transport);
    }
  });

  testWidgets('uses unified 9:30 PM curfew copy and >=48x48 SOS call button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final nowUtc = DateTime.utc(2026, 10, 15, 10, 0); // 15:30 IST
    TimeService.configureForTesting(clock: () => nowUtc);
    addTearDown(TimeService.resetForTesting);

    final transport = await initializeSupabase(
      tester,
      handler: (request) async {
        if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
          return jsonResponse(request, {
            'profile': {'name': 'Ananya', 'room_no': '101', 'bed_no': 'A'},
            'invoices': <Object>[],
          });
        }
        return jsonResponse(request, <Object>[]);
      },
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: StudentHomeScreen(onNavigateTab: (_) {})),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Curfew: 9:30 PM'), findsOneWidget);
      expect(find.textContaining('8:30 PM'), findsNothing);

      await tester.ensureVisible(find.text('Campus Support Desk'));
      await tester.tap(find.text('Campus Support Desk'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Gate curfew is 9:30 PM. Transit delay? Call warden desk immediately.',
        ),
        findsOneWidget,
      );

      final callFinder = find.text('Call').first;
      final callButtonFinder = find.ancestor(
        of: callFinder,
        matching: find.bySemanticsLabel(RegExp('Call .*')),
      );
      expect(callButtonFinder, findsWidgets);
      final size = tester.getSize(callButtonFinder.first);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    } finally {
      semantics.dispose();
      await closeSupabase(tester, transport);
    }
  });

  testWidgets(
    'meal chips wrap cleanly at 2.0x text scale on 360px viewport and auto-refresh on midnight rollover',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 18:28 UTC == 23:58 IST (2 minutes before midnight rollover).
      var currentUtc = DateTime.utc(2026, 10, 15, 18, 28);
      TimeService.configureForTesting(clock: () => currentUtc);
      addTearDown(TimeService.resetForTesting);

      final queriedMealDates = <String>[];
      final queriedMealLimits = <String?>[];
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/mess_opt_ins')) {
            queriedMealDates.add(
              request.url.queryParameters['opt_in_date'] ?? '',
            );
            queriedMealLimits.add(request.url.queryParameters['limit']);
            return jsonResponse(request, [
              {'meal_type': 'breakfast'},
            ]);
          }
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            return jsonResponse(request, {
              'profile': {'name': 'Ananya', 'room_no': '101', 'bed_no': 'A'},
              'invoices': <Object>[],
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(body: StudentHomeScreen(onNavigateTab: (_) {})),
          ),
        );
        await waitForFinder(tester, find.text('Going'));
        expect(tester.takeException(), isNull);
        expect(queriedMealDates, ['eq.2026-10-15']);
        expect(queriedMealLimits, ['10']);

        // Verify chips use Wrap (not constrained into a single cramped Row).
        expect(
          find.ancestor(
            of: find.text('Breakfast'),
            matching: find.byType(Wrap),
          ),
          findsWidgets,
        );

        // Advance across midnight IST.
        currentUtc = currentUtc.add(const Duration(minutes: 3));
        await tester.pump(const Duration(minutes: 3));
        final rolloverStopwatch = Stopwatch()..start();
        while (queriedMealDates.length < 2 &&
            rolloverStopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 20));
        }

        expect(queriedMealDates, ['eq.2026-10-15', 'eq.2026-10-16']);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'tracks _resyncOnJoin across channelError/timedOut/closed and safely handles removeChannel errors',
    (tester) async {
      var mealFetches = 0;
      var rentFetches = 0;
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/mess_opt_ins')) {
            mealFetches++;
            return jsonResponse(request, <Object>[]);
          }
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            rentFetches++;
            return jsonResponse(request, {
              'profile': {'name': 'Ananya', 'room_no': '101', 'bed_no': 'A'},
              'invoices': <Object>[],
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      final fakeClient = _TestSupabaseClient(
        Supabase.instance.client,
        throwOnRemove: true,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StudentHomeScreen(
                client: fakeClient,
                onNavigateTab: (_) {},
              ),
            ),
          ),
        );
        await waitForFinder(tester, find.text('Room 101 • Bed 1'));

        final channel = fakeClient.createdChannels.singleWhere(
          (c) => c.name == 'student_home:mess:$userId',
        );
        final initialMeals = mealFetches;
        final initialRents = rentFetches;

        // First healthy join should NOT issue a duplicate fetch.
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 350));
        expect(mealFetches, initialMeals);
        expect(rentFetches, initialRents);

        // Drop states mark _resyncOnJoin = true, then subscribed reconciles.
        for (final drop in [
          RealtimeSubscribeStatus.channelError,
          RealtimeSubscribeStatus.timedOut,
          RealtimeSubscribeStatus.closed,
        ]) {
          final beforeMeals = mealFetches;
          final beforeRents = rentFetches;
          channel.emitStatus(drop);
          channel.emitStatus(RealtimeSubscribeStatus.subscribed);
          await tester.pump(const Duration(milliseconds: 350));
          final reconnectStopwatch = Stopwatch()..start();
          while (mealFetches == beforeMeals &&
              reconnectStopwatch.elapsed < const Duration(seconds: 5)) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(mealFetches, greaterThan(beforeMeals));
          expect(rentFetches, greaterThan(beforeRents));
        }

        // Disposal calls removeChannel safely even when it throws.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(fakeClient.removedChannels, contains(channel));
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'aborted in-flight home loads transition cleanly on sign-out, session switch, and midnight rollover',
    (tester) async {
      // 1) Mid-flight sign-out transitions out of loading to AppFailureView.
      final signOutRentGate = Completer<void>();
      final signOutMealGate = Completer<void>();
      final signOutTransport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            await signOutRentGate.future;
            return jsonResponse(request, {
              'profile': {'name': 'Ananya', 'room_no': '101', 'bed_no': 'A'},
              'invoices': <Object>[],
            });
          }
          if (request.url.path.endsWith('/mess_opt_ins')) {
            await signOutMealGate.future;
            return jsonResponse(request, <Object>[]);
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: StudentHomeScreen(onNavigateTab: (_) {})),
          ),
        );
        await tester.pump();
        expect(find.text('Loading rent summary…'), findsOneWidget);

        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        signOutRentGate.complete();
        signOutMealGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(find.text('Loading rent summary…'), findsNothing);
        expect(find.text('Session expired'), findsOneWidget);
      } finally {
        if (!signOutRentGate.isCompleted) signOutRentGate.complete();
        if (!signOutMealGate.isCompleted) signOutMealGate.complete();
        await closeSupabase(tester, signOutTransport);
      }

      // 2) Mid-flight session switch (resident-1 -> resident-2) and midnight rollover
      // discard stale responses and load the current user/day without getting stuck.
      var currentUtc = DateTime.utc(2026, 10, 15, 18, 29); // 23:59 IST
      TimeService.configureForTesting(clock: () => currentUtc);
      addTearDown(TimeService.resetForTesting);

      final firstRentGate = Completer<void>();
      final firstMealGate = Completer<void>();
      var rentCalls = 0;
      var mealCalls = 0;
      final queriedMealDates = <String>[];

      final switchTransport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            rentCalls++;
            if (rentCalls == 1) {
              await firstRentGate.future;
              return jsonResponse(request, {
                'profile': {
                  'name': 'Old User',
                  'room_no': '101',
                  'bed_no': '1',
                },
                'invoices': [
                  {'id': 'old', 'amount_due': 9999, 'status': 'pending'},
                ],
              });
            }
            return jsonResponse(request, {
              'profile': {'name': 'New User', 'room_no': '202', 'bed_no': '2'},
              'invoices': [
                {'id': 'new', 'amount_due': 4500, 'status': 'pending'},
              ],
            });
          }
          if (request.url.path.endsWith('/mess_opt_ins')) {
            mealCalls++;
            queriedMealDates.add(
              request.url.queryParameters['opt_in_date'] ?? '',
            );
            if (mealCalls == 1) {
              await firstMealGate.future;
              return jsonResponse(request, [
                {'meal_type': 'dinner'},
              ]);
            }
            return jsonResponse(request, [
              {'meal_type': 'breakfast'},
            ]);
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: StudentHomeScreen(onNavigateTab: (_) {})),
          ),
        );
        await tester.pump();

        // Switch session to resident-2 AND roll past midnight before resident-1 resolves.
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token-2',
              'token_type': 'bearer',
              'user': {'id': 'resident-2'},
            }),
          ),
        );
        currentUtc = currentUtc.add(const Duration(minutes: 2));
        await tester.pump(const Duration(minutes: 2));

        firstRentGate.complete();
        firstMealGate.complete();
        await waitForFinder(tester, find.text('Room 202 • Bed 2'));
        await waitForFinder(tester, find.text('₹4,500'));

        expect(find.text('₹9,999'), findsNothing);
        expect(find.text('Loading meal choices…'), findsNothing);
        expect(queriedMealDates.last, 'eq.2026-10-16');
        expect(tester.takeException(), isNull);
      } finally {
        if (!firstRentGate.isCompleted) firstRentGate.complete();
        if (!firstMealGate.isCompleted) firstMealGate.complete();
        await closeSupabase(tester, switchTransport);
      }
    },
  );
}
