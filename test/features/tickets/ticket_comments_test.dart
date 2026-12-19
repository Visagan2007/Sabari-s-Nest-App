import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/features/tickets/ticket_comments_panel.dart';
import 'package:hostel_admin/features/tickets/ticket_comments_repository.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, Object?> _commentRow(
  String id, {
  String ticketId = 'ticket-1',
  String userId = 'staff-1',
  String message = 'Technician assigned.',
  bool isInternal = false,
  String createdAt = '2026-10-27T12:34:00Z',
  Map<String, Object?>? profile,
}) => {
  'id': id,
  'ticket_id': ticketId,
  'user_id': userId,
  'message': message,
  'is_internal': isInternal,
  'created_at': createdAt,
  'profiles': ?profile,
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

Future<SupabaseClient> _client(
  MockClient transport, {
  String userId = 'resident-1',
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-public-key',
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

  test('resident fetch omits profiles join, filters non-internal, and maps author labels', () async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      return _response(request, [
        _commentRow(
          'c2',
          userId: 'resident-1',
          message: 'Thanks, waiting for update.',
          createdAt: '2026-10-27T12:40:00Z',
        ),
        _commentRow(
          'c1',
          userId: 'staff-1',
          message: 'Plumber is on the way.',
          createdAt: '2026-10-27T12:34:00Z',
        ),
      ]);
    });
    final client = await _client(transport, userId: 'resident-1');
    try {
      final page = await TicketCommentsRepository(
        client,
        isStaff: false,
      ).fetch('ticket-1');
      expect(page.comments, hasLength(2));
      expect(page.hasEarlier, isFalse);

      final query = requests.single.url.queryParameters;
      expect(query['ticket_id'], 'eq.ticket-1');
      expect(query['is_internal'], 'eq.false');
      expect(query['select'], isNot(contains('profiles')));

      // Returned in chronological order (oldest first for chat flow).
      expect(page.comments.first.id, 'c1');
      expect(
        page.comments.first.authorLabel(
          currentUserId: 'resident-1',
          isStaff: false,
        ),
        'Hostel Staff',
      );
      expect(page.comments.last.id, 'c2');
      expect(
        page.comments.last.authorLabel(
          currentUserId: 'resident-1',
          isStaff: false,
        ),
        'You',
      );
    } finally {
      await client.dispose();
      transport.close();
    }
  });

  test('staff fetch selects profiles join, detects pagination, and supports internal notes', () async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'POST') {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        return _response(
          request,
          _commentRow(
            'c-new',
            ticketId: payload['ticket_id'] as String,
            userId: payload['user_id'] as String,
            message: payload['message'] as String,
            isInternal: payload['is_internal'] as bool,
            profile: {'name': 'Warden Kumar', 'role': 'admin'},
          ),
          status: 201,
        );
      }
      return _response(
        request,
        List.generate(
          TicketCommentsRepository.pageSize + 1,
          (i) => _commentRow(
            'c-$i',
            userId: i == 0 ? 'resident-1' : 'staff-2',
            isInternal: i.isOdd,
            profile: i == 0
                ? {'name': 'Kavya', 'role': 'student'}
                : {'name': 'Ramesh', 'role': 'staff'},
          ),
        ),
      );
    });
    final client = await _client(transport, userId: 'staff-1');
    try {
      final repo = TicketCommentsRepository(client, isStaff: true);
      final page = await repo.fetch('ticket-1');
      expect(page.comments, hasLength(TicketCommentsRepository.pageSize));
      expect(page.hasEarlier, isTrue);

      final getQuery = requests.first.url.queryParameters;
      expect(getQuery['select'], contains('profiles'));
      expect(getQuery.containsKey('is_internal'), isFalse);

      final added = await repo.addComment(
        ticketId: 'ticket-1',
        message: '  Ordered replacement valve  ',
        isInternal: true,
      );
      expect(added.message, 'Ordered replacement valve');
      expect(added.isInternal, isTrue);
      expect(added.authorLabel(currentUserId: 'staff-1', isStaff: true), 'You');
    } finally {
      await client.dispose();
      transport.close();
    }
  });

  test('addComment guards empty, oversized, non-staff internal spoofing, and session mismatch', () async {
    final posted = <Map<String, dynamic>>[];
    late SupabaseClient client;
    final transport = MockClient((request) async {
      if (request.method == 'POST') {
        posted.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _response(request, _commentRow('c-1'), status: 201);
      }
      // Switch user mid-flight during GET fetch.
      await client.auth.signOut();
      return _response(request, <Object>[]);
    });
    client = await _client(transport, userId: 'resident-1');
    try {
      final repo = TicketCommentsRepository(client, isStaff: false);

      expect(
        () => repo.addComment(ticketId: 'ticket-1', message: '   '),
        throwsFormatException,
      );
      expect(
        () => repo.addComment(
          ticketId: 'ticket-1',
          message: 'a' * (TicketCommentsRepository.maxMessageLength + 1),
        ),
        throwsFormatException,
      );

      await repo.addComment(
        ticketId: 'ticket-1',
        message: 'Resident message',
        isInternal: true,
      );
      expect(posted.single['is_internal'], isFalse);

      await expectLater(
        repo.fetch('ticket-1'),
        throwsA(isA<AppSessionExpiredException>()),
      );
    } finally {
      await client.dispose();
      transport.close();
    }
  });

  testWidgets(
    'TicketCommentsPanel renders thread, staff internal toggle, and closed reply lock without LoadStateView',
    (tester) async {
      final comments = <Map<String, Object?>>[
        _commentRow(
          'c1',
          userId: 'resident-1',
          message: 'Water dripping in room 204',
          createdAt: '2026-10-27T10:00:00Z',
          profile: {'name': 'Aarav', 'role': 'student'},
        ),
        _commentRow(
          'c2',
          userId: 'staff-1',
          message: 'Checked valve internally',
          isInternal: true,
          createdAt: '2026-10-27T10:15:00Z',
          profile: {'name': 'Ramesh', 'role': 'staff'},
        ),
      ];
      final posted = <Map<String, dynamic>>[];

      final transport = MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          posted.add(body);
          final created = _commentRow(
            'c3',
            ticketId: body['ticket_id'] as String,
            userId: body['user_id'] as String,
            message: body['message'] as String,
            isInternal: body['is_internal'] as bool,
            createdAt: '2026-10-27T10:30:00Z',
            profile: {'name': 'Ramesh', 'role': 'staff'},
          );
          comments.add(created);
          return _response(request, created, status: 201);
        }
        return _response(request, comments.reversed.toList());
      });

      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _client(transport, userId: 'staff-1'),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TicketCommentsPanel(
                  ticketId: 'ticket-1',
                  isStaff: true,
                  canReply: true,
                  client: client,
                ),
              ),
            ),
          ),
        );

        await _waitUntil(
          tester,
          () => find.text('Water dripping in room 204').evaluate().isNotEmpty,
        );
        expect(find.byType(LoadStateView), findsNothing);
        expect(find.text('Checked valve internally'), findsOneWidget);
        expect(find.text('Internal'), findsOneWidget);
        expect(find.text('Aarav'), findsOneWidget);

        // Staff marks reply as internal and sends.
        await tester.tap(find.text('Internal note'));
        await tester.pump();
        await tester.enterText(
          find.byType(TextField),
          'Need 1/2 inch washer from store',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send comment'));
        await _waitUntil(
          tester,
          () => find
              .text('Need 1/2 inch washer from store')
              .evaluate()
              .isNotEmpty,
        );
        expect(posted.single['is_internal'], isTrue);
        expect(posted.single['message'], 'Need 1/2 inch washer from store');

        // When canReply is false, composer is replaced with closed notice.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: TicketCommentsPanel(
                  ticketId: 'ticket-1',
                  isStaff: false,
                  canReply: false,
                  client: client,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(find.textContaining('closed'), findsWidgets);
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
}
