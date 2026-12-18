import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/features/tickets/ticket_activity_panel.dart';
import 'package:hostel_admin/features/tickets/ticket_activity_repository.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, Object?> _event(String id, {String value = 'Assigned'}) => {
  'id': id,
  'actor_id': 'resident',
  'action': 'status_changed',
  'old_value': 'Open',
  'new_value': value,
  'created_at': '2026-10-27T12:34:00Z',
};

http.Response _response(
  http.Request request,
  Object body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

Future<SupabaseClient> _client(MockClient transport) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-public-key',
    httpClient: transport,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  await _session(client, 'resident');
  return client;
}

Future<void> _session(SupabaseClient client, String userId) =>
    client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'test-session-token',
        'token_type': 'bearer',
        'user': {'id': userId},
      }),
    );

Future<void> _waitUntil(WidgetTester tester, bool Function() condition) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > const Duration(seconds: 5)) break;
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'history is ticket-scoped, bounded and uses actual event timestamps',
    () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        return _response(request, List.generate(31, (n) => _event('event-$n')));
      });
      final client = await _client(transport);
      try {
        final page = await TicketActivityRepository(client).fetch('ticket-1');
        expect(page.events, hasLength(30));
        expect(page.hasEarlier, isTrue);
        final query = requests.single.url.queryParameters;
        expect(query['ticket_id'], 'eq.ticket-1');
        expect(query['limit'], '31');
        expect(
          query['order']!
              .split(',')
              .map((part) => part.split('.').take(2).join('.')),
          ['created_at.desc', 'id.desc'],
        );
        expect(query['select'], isNot(contains('profiles')));
        expect(page.events.first.createdAt, DateTime.utc(2026, 10, 27, 12, 34));
        expect(page.events.first.title, 'Status changed');
        expect(page.events.first.detail, 'Open → Assigned');
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );

  test(
    'an account switch rejects the previous account history response',
    () async {
      final pending = Completer<http.Response>();
      final requestReceived = Completer<http.Request>();
      final transport = MockClient((value) {
        if (!requestReceived.isCompleted) {
          requestReceived.complete(value);
        }
        return pending.future;
      });
      final client = await _client(transport);
      try {
        final read = TicketActivityRepository(client).fetch('ticket-1');
        final rejected = expectLater(
          read,
          throwsA(isA<AppSessionExpiredException>()),
        );
        final captured = await requestReceived.future.timeout(
          const Duration(seconds: 5),
        );
        await _session(client, 'another-resident');
        pending.complete(_response(captured, [_event('previous-account')]));
        await rejected;
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );

  testWidgets(
    'activity failure stays local and retry shows only recorded history',
    (tester) async {
      var fail = true;
      final transport = MockClient((request) async {
        return fail
            ? _response(request, {
                'code': '42501',
                'message': 'Database-internal failure text',
              }, status: 403)
            : _response(request, [_event('recorded-update')]);
      });
      late SupabaseClient client;
      await tester.runAsync(() async => client = await _client(transport));
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const Text('Ticket description stays available'),
                    TicketActivityPanel(ticketId: 'ticket-1', client: client),
                  ],
                ),
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.text('Retry activity').evaluate().isNotEmpty,
        );
        expect(find.text('Ticket description stays available'), findsOneWidget);
        expect(find.textContaining('Database-internal'), findsNothing);
        fail = false;
        await tester.tap(find.text('Retry activity'));
        await _waitUntil(
          tester,
          () => find.text('Status changed').evaluate().isNotEmpty,
        );
        expect(find.text('Open → Assigned'), findsOneWidget);
        expect(find.text('Ticket submitted'), findsNothing);
        final timestamp = DateFormat('d MMM y, h:mm a')
            .format(DateTime.utc(2026, 10, 27, 12, 34).toLocal());
        expect(find.text('$timestamp · By you'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets('switching tickets does not show the old in-flight history', (
    tester,
  ) async {
    final first = Completer<http.Response>();
    http.Request? firstRequest;
    final transport = MockClient((request) async {
      if (request.url.queryParameters['ticket_id'] == 'eq.old-ticket') {
        firstRequest = request;
        return first.future;
      }
      return _response(request, [_event('new-history', value: 'Resolved')]);
    });
    late SupabaseClient client;
    await tester.runAsync(() async => client = await _client(transport));
    final ticket = ValueNotifier('old-ticket');
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder<String>(
                valueListenable: ticket,
                builder: (context, ticketId, _) =>
                    TicketActivityPanel(ticketId: ticketId, client: client),
              ),
            ),
          ),
        ),
      );
      await _waitUntil(tester, () => firstRequest != null);
      ticket.value = 'new-ticket';
      await tester.pump();
      first.complete(_response(firstRequest!, [_event('old-history')]));
      await _waitUntil(
        tester,
        () => find.text('Open → Resolved').evaluate().isNotEmpty,
      );
      expect(find.text('Open → Assigned'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ticket.dispose();
      await tester.runAsync(() async {
        await client.dispose();
        transport.close();
      });
    }
  });

  testWidgets(
    'rapid ticketId switch supersedes hung read immediately without double begin()',
    (tester) async {
      final hungFirst = Completer<http.Response>();
      final gateSecond = Completer<http.Response>();
      http.Request? firstRequest;
      http.Request? secondRequest;
      final transport = MockClient((request) async {
        final ticketId = request.url.queryParameters['ticket_id'];
        if (ticketId == 'eq.ticket-initial') {
          return _response(request, [_event('initial', value: 'Submitted')]);
        }
        if (ticketId == 'eq.ticket-hung') {
          firstRequest = request;
          return hungFirst.future;
        }
        secondRequest = request;
        return gateSecond.future;
      });
      late SupabaseClient client;
      await tester.runAsync(() async => client = await _client(transport));
      final ticket = ValueNotifier('ticket-initial');

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ValueListenableBuilder<String>(
                  valueListenable: ticket,
                  builder: (context, ticketId, _) =>
                      TicketActivityPanel(ticketId: ticketId, client: client),
                ),
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.text('Open → Submitted').evaluate().isNotEmpty,
        );

        final loadState = tester
            .widget<LoadStateBanner>(find.byType(LoadStateBanner))
            .state;
        var loadingStarts = 0;
        loadState.addListener(() {
          if (loadState.isLoading &&
              !loadState.hasLoaded &&
              loadState.error == null) {
            loadingStarts++;
          }
        });

        // Switch to ticket-hung -> reset()+load must call begin() only once.
        ticket.value = 'ticket-hung';
        await _waitUntil(tester, () => firstRequest != null);
        expect(loadingStarts, 1);

        // Immediately switch to ticket-fast while ticket-hung is still hung.
        ticket.value = 'ticket-fast';
        await _waitUntil(tester, () => secondRequest != null);
        expect(hungFirst.isCompleted, isFalse);
        expect(loadingStarts, 2);

        gateSecond.complete(
          _response(secondRequest!, [_event('fast-history', value: 'Closed')]),
        );
        await _waitUntil(
          tester,
          () => find.text('Open → Closed').evaluate().isNotEmpty,
        );
        expect(hungFirst.isCompleted, isFalse);
        expect(loadingStarts, 2);
        expect(tester.takeException(), isNull);
      } finally {
        if (!hungFirst.isCompleted && firstRequest != null) {
          hungFirst.complete(_response(firstRequest!, <Object>[]));
        }
        if (!gateSecond.isCompleted && secondRequest != null) {
          gateSecond.complete(_response(secondRequest!, <Object>[]));
        }
        await tester.pumpWidget(const SizedBox.shrink());
        ticket.dispose();
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets('timeline connector mirrors with PositionedDirectional in RTL', (
    tester,
  ) async {
    final transport = MockClient(
      (request) async => _response(request, [
        _event('e1', value: 'Assigned'),
        _event('e2', value: 'Resolved'),
      ]),
    );
    late SupabaseClient client;
    await tester.runAsync(() async => client = await _client(transport));

    try {
      for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: SingleChildScrollView(
                  child: TicketActivityPanel(
                    ticketId: 'ticket-dir',
                    client: client,
                  ),
                ),
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.text('Open → Resolved').evaluate().isNotEmpty,
        );

        final positioned = tester.widget<PositionedDirectional>(
          find.byType(PositionedDirectional),
        );
        expect(positioned.start, 11.5);

        final panelRect = tester.getRect(find.byType(TicketActivityPanel));
        final lineFinder = find.descendant(
          of: find.byType(PositionedDirectional),
          matching: find.byType(ColoredBox),
        );
        final lineRect = tester.getRect(lineFinder);
        if (direction == TextDirection.rtl) {
          expect(lineRect.center.dx, greaterThan(panelRect.center.dx));
        } else {
          expect(lineRect.center.dx, lessThan(panelRect.center.dx));
        }
        expect(tester.takeException(), isNull);
      }
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await client.dispose();
        transport.close();
      });
    }
  });
}
