import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_ticket_detail_screen.dart';
import 'package:hostel_admin/admin/admin_tickets_screen.dart';
import 'package:hostel_admin/admin/tickets/admin_ticket_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SpyRealtimeChannel implements RealtimeChannel {
  _SpyRealtimeChannel(this.name);

  final String name;
  final Map<String, List<void Function(PostgresChangePayload)>>
  _tableCallbacks = {};
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;

  void emitTableEvent(String table, PostgresChangePayload payload) {
    for (final cb in List.of(_tableCallbacks[table] ?? const [])) {
      cb(payload);
    }
  }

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
  }) {
    if (table != null) {
      (_tableCallbacks[table] ??= []).add(callback);
    }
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RealtimeSpyClient extends SupabaseClient {
  _RealtimeSpyClient(
    super.supabaseUrl,
    super.supabaseKey, {
    required super.httpClient,
    required super.postgrestOptions,
    required super.authOptions,
    required super.realtimeClientOptions,
  });

  final List<_SpyRealtimeChannel> spyChannels = [];

  @override
  RealtimeChannel channel(
    String topic, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final spy = _SpyRealtimeChannel(topic);
    spyChannels.add(spy);
    return spy;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async => 'ok';
}

void main() {
  Future<void> waitFor(
    WidgetTester tester,
    bool Function() predicate, {
    String? reason,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (!predicate()) {
      if (stopwatch.elapsed > const Duration(seconds: 6)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(predicate(), isTrue, reason: reason);
  }

  Map<String, dynamic> sampleTicket({
    String id = 't-1',
    String displayId = 'TKT-101',
    String status = 'open',
    String priority = 'High',
    String roomNo = '',
    String category = 'Electrical',
  }) => {
    'id': id,
    'student_id': 'stu-1',
    'display_id': displayId,
    'title': 'Corridor fan switch',
    'description': 'Switch sparks when toggled.',
    'location': 'Block B Second Floor',
    'status': status,
    'priority': priority,
    'created_at': '2026-10-20T05:00:00Z',
    'updated_at': '2026-10-20T05:00:00Z',
    'categories': {'id': 'cat-1', 'name': category},
    'profiles': {
      'id': 'stu-1',
      'name': 'Asha',
      'room_no': roomNo,
      'bed_no': '1',
      'phone': '9876543210',
    },
  };

  testWidgets(
    'loads dynamic categories and On Hold status, resets filters safely without re-entrant loop',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var ticketFetches = 0;
      final queries = <Uri>[];
      final transport = MockClient((request) async {
        queries.add(request.url);
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/1',
            },
            request: request,
          );
        }
        if (table == 'categories') {
          return http.Response(
            jsonEncode([
              {'name': 'Cleaning'},
              {'name': 'Doors & Locks'},
              {'name': 'Electrical'},
              {'name': 'Food'},
              {'name': 'Furniture'},
              {'name': 'Other'},
              {'name': 'Plumbing'},
              {'name': 'Solar Heater'},
              {'name': 'Wi-Fi'},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        ticketFetches++;
        return http.Response(
          jsonEncode([sampleTicket()]),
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
      });

      try {
        await tester.pumpWidget(const MaterialApp(home: AdminTicketsScreen()));
        await waitFor(
          tester,
          () => find.text('Corridor fan switch').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        // Dynamic category from public.categories is loaded in category dropdown.
        await tester.tap(find.text('All Categories'));
        await tester.pumpAndSettle();
        expect(find.text('Solar Heater').last, findsOneWidget);
        await tester.tap(find.text('Solar Heater').last);
        await tester.pumpAndSettle();

        // Status dropdown includes 'On Hold'.
        await tester.tap(find.text('All Active'));
        await tester.pumpAndSettle();
        expect(find.text('On Hold').last, findsOneWidget);
        await tester.tap(find.text('On Hold').last);
        await tester.pumpAndSettle();

        // Search debounce updates query once.
        await tester.enterText(find.byType(TextField), 'fan');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        final resetBtn = find.widgetWithText(TextButton, 'Reset filters');
        expect(resetBtn, findsOneWidget);
        expect(tester.getSize(resetBtn).height, greaterThanOrEqualTo(48));

        final fetchesBeforeReset = ticketFetches;
        await tester.tap(resetBtn);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(ticketFetches, fetchesBeforeReset + 1);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        expect(find.text('All Active'), findsOneWidget);
        expect(find.text('All Categories'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'quick status update offers Assigned and Rejected, skips case-insensitive equivalent, avoids refresh on failure, and keeps distinct card action semantics',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semantics = tester.ensureSemantics();
      var failPatch = true;
      var patchCalls = 0;
      var ticketFetches = 0;
      final activities = <Map<String, dynamic>>[];
      var serverStatus = 'open';

      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/1',
            },
            request: request,
          );
        }
        if (table == 'categories') {
          return http.Response(
            jsonEncode([
              {'name': 'Electrical'},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.method == 'PATCH' && table == 'tickets') {
          patchCalls++;
          if (failPatch) throw http.ClientException('offline');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          serverStatus = body['status']?.toString() ?? serverStatus;
          return http.Response(
            jsonEncode({'id': 't-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.method == 'POST' && table == 'ticket_activity') {
          activities.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({'id': 'act-1'}),
            201,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        ticketFetches++;
        return http.Response(
          jsonEncode([sampleTicket(status: serverStatus)]),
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
        await Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'test-session-token',
            'token_type': 'bearer',
            'user': {'id': 'admin-1'},
          }),
        );
      });

      try {
        await tester.pumpWidget(const MaterialApp(home: AdminTicketsScreen()));
        await waitFor(
          tester,
          () => find.text('Corridor fan switch').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.text('No room assigned'), findsOneWidget);

        // Distinct 48x48 Refresh & Call semantics without outer BouncingButton collision.
        final refreshFinder = find.bySemanticsLabel('Refresh tickets');
        expect(refreshFinder, findsOneWidget);
        expect(tester.getSize(refreshFinder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(refreshFinder).height, greaterThanOrEqualTo(48));

        final callFinder = find.byTooltip('Call Asha');
        expect(callFinder, findsOneWidget);
        expect(tester.getSize(callFinder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(callFinder).height, greaterThanOrEqualTo(48));

        // Open status menu: verify Assigned & Rejected exist; tapping 'Open' (case-insensitive eq) is no-op.
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Assigned'), findsOneWidget);
        expect(find.text('Rejected'), findsOneWidget);
        await tester.tap(find.text('Open').last);
        await tester.pumpAndSettle();
        expect(patchCalls, 0);

        // Failing status update must NOT trigger _fetchTickets() in finally.
        final fetchesBeforeFail = ticketFetches;
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Assigned').last);
        await waitFor(
          tester,
          () => find.text('Refresh tickets').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(patchCalls, 1);
        expect(ticketFetches, fetchesBeforeFail);
        expect(find.text('open'), findsOneWidget);

        // Refreshing clears uncertain guard, then Rejected succeeds and reconciles.
        failPatch = false;
        await tester.tap(find.text('Refresh tickets'));
        await tester.pumpAndSettle();
        final fetchesAfterRefresh = ticketFetches;

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rejected').last);
        await waitFor(
          tester,
          () => find.text('TKT-101 updated to Rejected').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(patchCalls, 2);
        expect(activities, hasLength(1));
        expect(activities.single['new_value'], 'Rejected');
        expect(ticketFetches, greaterThan(fetchesAfterRefresh));
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'throttles profiles realtime bursts and resyncs on reconnect subscribe',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var ticketFetches = 0;
      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/1',
            },
            request: request,
          );
        }
        if (table == 'categories') {
          return http.Response(
            jsonEncode([
              {'name': 'Electrical'},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        ticketFetches++;
        return http.Response(
          jsonEncode([sampleTicket()]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });

      late final _RealtimeSpyClient spyClient;
      await tester.runAsync(() async {
        spyClient = _RealtimeSpyClient(
          'https://example.supabase.co',
          'test-key',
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
      });

      try {
        await tester.pumpWidget(
          MaterialApp(home: AdminTicketsScreen(client: spyClient)),
        );
        await waitFor(
          tester,
          () => find.text('Corridor fan switch').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final channel = spyClient.spyChannels.single;
        final fetchesAtStart = ticketFetches;

        // Initial subscribe should NOT trigger an extra refresh.
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 500));
        expect(ticketFetches, fetchesAtStart);

        // Rapid burst of 5 profile updates throttles into at most 2 refreshes
        // (1 leading + 1 trailing after cooldown), never 5.
        final eventTimestamp = DateTime.utc(2026, 10, 27, 12);
        for (var i = 0; i < 5; i++) {
          channel.emitTableEvent(
            'profiles',
            PostgresChangePayload(
              schema: 'public',
              table: 'profiles',
              commitTimestamp: eventTimestamp,
              eventType: PostgresChangeEvent.update,
              newRecord: {'id': 'stu-1', 'name': 'Asha $i'},
              oldRecord: const {'id': 'stu-1'},
              errors: null,
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(ticketFetches - fetchesAtStart, lessThanOrEqualTo(1));

        // After throttle window passes, trailing refresh runs cleanly.
        await tester.pump(const Duration(seconds: 6));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(ticketFetches - fetchesAtStart, lessThanOrEqualTo(2));

        // Reconnect after drop triggers resync.
        final fetchesBeforeDrop = ticketFetches;
        channel.emitStatus(RealtimeSubscribeStatus.closed);
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(ticketFetches, greaterThan(fetchesBeforeDrop));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await spyClient.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'detail navigation refreshes on pop without home reset and wide grid handles enlarged text cleanly',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var listFetches = 0;
      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/1',
            },
            request: request,
          );
        }
        if (table == 'categories') {
          return http.Response(
            jsonEncode([
              {'name': 'Electrical'},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (table == 'ticket_activity') {
          return http.Response(
            jsonEncode(<Object>[]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.queryParameters.containsKey('id')) {
          return http.Response(
            jsonEncode(sampleTicket(status: 'In Progress')),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        listFetches++;
        return http.Response(
          jsonEncode([
            sampleTicket(
              status: 'In Progress',
              category: 'Doors & Locks',
              roomNo: 'F102',
            ),
          ]),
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
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: const AdminTicketsScreen(),
          ),
        );
        await waitFor(
          tester,
          () => find.text('Corridor fan switch').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final statusText = tester.widget<Text>(
          find.descendant(
            of: find.byType(AdminTicketCard),
            matching: find.text('In Progress'),
          ),
        );
        expect(statusText.maxLines, 1);
        expect(statusText.overflow, TextOverflow.ellipsis);

        final fetchesBeforeDetail = listFetches;
        await tester.tap(find.text('Corridor fan switch'));
        await waitFor(
          tester,
          () => find.byType(AdminTicketDetailScreen).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        await waitFor(tester, () => listFetches > fetchesBeforeDetail);
        expect(find.byType(AdminTicketsScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );
}
