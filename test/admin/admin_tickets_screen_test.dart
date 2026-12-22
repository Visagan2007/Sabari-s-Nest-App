import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_ticket_detail_screen.dart';
import 'package:hostel_admin/admin/admin_tickets_screen.dart';
import 'package:hostel_admin/admin/tickets/admin_ticket_card.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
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

  testWidgets(
    'persists initial unfiltered snapshot and restores read-only offline snapshot with disabled quick status updates',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String jwtFor(String userId, String sessionId) {
        String encode(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value)));
        return '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 2000000000})}.AA';
      }

      var failNetwork = false;
      final api = _TicketsOfflineRustApi();
      final storage = _TicketsMemoryStorage();
      final offlineService = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/admin_tickets_offline.db',
      );
      addTearDown(offlineService.resetForTesting);

      final transport = MockClient((request) async {
        if (failNetwork) {
          throw http.ClientException('Offline', request.url);
        }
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
        return http.Response(
          jsonEncode([sampleTicket(roomNo: 'F102')]),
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
            'access_token': jwtFor('admin-1', 'sess-admin-1'),
            'token_type': 'bearer',
            'user': {'id': 'admin-1'},
          }),
        );
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: AdminTicketsScreen(offlineSyncService: offlineService),
          ),
        );
        await waitFor(
          tester,
          () => find.text('Corridor fan switch').evaluate().isNotEmpty,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );

        final scope = StudentReadCache.scopeFor(
          Supabase.instance.client.auth.currentSession,
        )!;
        expect(api.records[scope]?['admin_tickets_snapshot'], hasLength(1));

        // Cold-start offline restores cached snapshot with banner and disables quick updates.
        failNetwork = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: AdminTicketsScreen(offlineSyncService: offlineService),
          ),
        );
        await waitFor(
          tester,
          () => find
              .text(
                'Showing saved offline snapshot. Refresh when online before making changes.',
              )
              .evaluate()
              .isNotEmpty,
        );
        expect(find.text('Corridor fan switch'), findsOneWidget);
        final card = tester.widget<AdminTicketCard>(
          find.byType(AdminTicketCard),
        );
        expect(card.canQuickUpdate, isFalse);

        // Local filtering/search continues working offline without failing the cached view.
        await tester.enterText(find.byType(TextField).first, 'fan');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('Corridor fan switch'), findsOneWidget);
        expect(
          find.text(
            'Showing saved offline snapshot. Refresh when online before making changes.',
          ),
          findsOneWidget,
        );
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
    'wide SliverGrid resolves O(1) findChildIndexCallback indices across reorders',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var tickets = [
        sampleTicket(id: 't-1', displayId: 'TKT-101'),
        sampleTicket(id: 't-2', displayId: 'TKT-102'),
        sampleTicket(id: 't-3', displayId: 'TKT-103'),
      ];

      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/3',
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
        return http.Response(
          jsonEncode(tickets),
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
            theme: buildAppTheme(Brightness.light),
            home: const AdminTicketsScreen(),
          ),
        );
        await waitFor(tester, () => find.text('TKT-101').evaluate().isNotEmpty);
        await tester.pumpAndSettle();

        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
        final delegate = grid.delegate as SliverChildBuilderDelegate;
        expect(delegate.findChildIndexCallback!(const ValueKey('t-1')), 0);
        expect(delegate.findChildIndexCallback!(const ValueKey('t-2')), 1);
        expect(delegate.findChildIndexCallback!(const ValueKey('t-3')), 2);
        expect(
          delegate.findChildIndexCallback!(const ValueKey('missing')),
          isNull,
        );
        expect(
          delegate.findChildIndexCallback!(const Key('non-value')),
          isNull,
        );

        tickets = [
          sampleTicket(id: 't-3', displayId: 'TKT-103'),
          sampleTicket(id: 't-1', displayId: 'TKT-101'),
        ];
        await tester.tap(find.byTooltip('Refresh tickets'));
        await waitFor(tester, () => find.text('TKT-102').evaluate().isEmpty);
        await tester.pumpAndSettle();

        final reorderedGrid = tester.widget<SliverGrid>(
          find.byType(SliverGrid),
        );
        final reorderedDelegate =
            reorderedGrid.delegate as SliverChildBuilderDelegate;
        expect(
          reorderedDelegate.findChildIndexCallback!(const ValueKey('t-3')),
          0,
        );
        expect(
          reorderedDelegate.findChildIndexCallback!(const ValueKey('t-1')),
          1,
        );
        expect(
          reorderedDelegate.findChildIndexCallback!(const ValueKey('t-2')),
          isNull,
        );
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

class _TicketsMemoryStorage extends FlutterSecureStorage {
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
}

class _TicketsOfflineRustApi implements HostelRustApi {
  final Map<String, Map<String, List<OfflineRecordInput>>> records = {};

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: rgbaBytes, thumbPng: rgbaBytes);

  @override
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: bytes, thumbPng: bytes);

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async =>
      const QrVerificationOutcome(valid: false, reason: 'native_unavailable');

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async => null;

  @override
  Future<DecodedBarcodeFrame?> decodeBgraFrame(
    Uint8List bgraBytes, {
    required int width,
    required int height,
    required int rowStride,
    int? cropLeft,
    int? cropTop,
    int? cropWidth,
    int? cropHeight,
  }) async => null;

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    final list = records
        .putIfAbsent(scope, () => {})
        .putIfAbsent(collection, () => []);
    for (final row in rows) {
      list.removeWhere((item) => item.id == row.id);
      list.add(row);
    }
    return rows.length;
  }

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => const [];

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    for (final item
        in records[scope]?[collection] ?? const <OfflineRecordInput>[]) {
      if (item.id == recordId) {
        return OfflineRecordHit(
          id: item.id,
          payloadJson: item.payloadJson,
          updatedAtMs: item.updatedAtMs,
        );
      }
    }
    return null;
  }

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    records[scope]?[collection]?.removeWhere((item) => item.id == recordId);
  }

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async => '[]';

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {}

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    records.remove(scope);
  }

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async => '';
}
