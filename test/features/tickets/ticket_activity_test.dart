import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/features/tickets/ticket_activity_panel.dart';
import 'package:hostel_admin/features/tickets/ticket_activity_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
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
  for (var n = 0; n < 40; n++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (condition()) return;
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
      http.Request? request;
      final transport = MockClient((value) {
        request = value;
        return pending.future;
      });
      final client = await _client(transport);
      try {
        final read = TicketActivityRepository(client).fetch('ticket-1');
        final rejected = expectLater(
          read,
          throwsA(isA<AppSessionExpiredException>()),
        );
        while (request == null) {
          await Future<void>.delayed(Duration.zero);
        }
        await _session(client, 'another-resident');
        pending.complete(_response(request!, [_event('previous-account')]));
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
}
