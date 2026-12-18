import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/tickets_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> ticket(int id, {String priority = 'Medium'}) => {
  'id': '00000000-0000-4000-8000-${id.toString().padLeft(12, '0')}',
  // Deliberately identical: ID must break timestamp ties on every page.
  'created_at': '2026-10-27T12:00:00+00:00',
  'priority': priority,
  'status': 'Open',
  'title': 'Ticket $id',
};

http.Response rows(List<Map<String, dynamic>> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);

http.Client transport(Future<http.Response> Function(http.Request) handler) =>
    MockClient((request) async {
      final response = await handler(request);
      return http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    });

void main() {
  test('literal asterisks cannot become server search wildcards', () async {
    late Uri requested;
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        requested = request.url;
        return rows([]);
      }),
    );
    addTearDown(client.dispose);
    const search = 'repair.* (A), 50%_';
    await TicketsRepository(client)
        .fetchPage(const TicketFilters(search: search));
    final logic = requested.queryParameters['or']!;
    final quotedPattern = RegExp(r'title\.imatch\.("(?:\\.|[^"])*")')
        .firstMatch(logic)!
        .group(1)!;
    final pattern = RegExp(
      jsonDecode(quotedPattern) as String,
      caseSensitive: false,
    );
    expect(pattern.hasMatch('Please REPAIR.* (A), 50%_ today'), isTrue);
    expect(pattern.hasMatch('repair anything A, 50 percent'), isFalse);
    expect(
      requested.queryParameters['search_resident.or'],
      contains('name.imatch.'),
    );
    expect(logic, isNot(contains('title.ilike.')));
  });

  test('bounded pages use ID tie-breaker and exclude detail text', () async {
    final requests = <Uri>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        requests.add(request.url);
        return rows(
          requests.length == 1
              ? [ticket(5), ticket(4), ticket(3)]
              : [ticket(3), ticket(2)],
        );
      }),
    );
    addTearDown(client.dispose);
    final repository = TicketsRepository(client, pageSize: 2);
    final first = await repository.fetchPage(const TicketFilters());
    final second = await repository.fetchPage(
      const TicketFilters(),
      after: first.next,
    );

    expect(first.items.map((t) => t['id']), [ticket(5)['id'], ticket(4)['id']]);
    expect(second.items.map((t) => t['id']), [
      ticket(3)['id'],
      ticket(2)['id'],
    ]);
    expect(second.next, isNull);
    expect(requests.first.queryParameters['limit'], '3');
    expect(
      requests.first.queryParameters['order'],
      'created_at.desc.nullslast,id.desc.nullslast',
    );
    expect(
      requests.first.queryParameters['select'],
      isNot(contains('description')),
    );
    expect(
      requests.last.queryParameters['or'],
      contains('id.lt."${ticket(4)['id']}"'),
    );
    expect(requests.last.queryParameters['or'], contains('created_at.eq.'));
  });

  test('oldest pages advance forwards through timestamp and ID ties', () async {
    late Uri requested;
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        requested = request.url;
        return rows([]);
      }),
    );
    addTearDown(client.dispose);
    await TicketsRepository(client).fetchPage(
      const TicketFilters(sort: 'oldest'),
      after: TicketCursor.fromTicket(ticket(2)),
    );
    expect(
      requested.queryParameters['order'],
      'created_at.asc.nullslast,id.asc.nullslast',
    );
    expect(
      requested.queryParameters['or'],
      contains('id.gt."${ticket(2)['id']}"'),
    );
  });

  test(
    'priority pages preserve semantic order across bucket boundaries',
    () async {
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport((request) async {
          final logic = request.url.queryParameters['or'] ?? '';
          if (logic.contains('priority.ilike.urgent')) {
            return rows([ticket(9, priority: 'Urgent')]);
          }
          if (logic.contains('priority.ilike.high')) {
            return rows(
              logic.contains('created_at.eq.')
                  ? []
                  : [ticket(8, priority: 'High')],
            );
          }
          if (logic.contains('priority.ilike.medium')) {
            final available = logic.contains('created_at.eq.')
                ? [ticket(5)]
                : [ticket(7), ticket(6), ticket(5)];
            final limit = int.parse(request.url.queryParameters['limit']!);
            return rows(available.take(limit).toList());
          }
          return rows([]);
        }),
      );
      addTearDown(client.dispose);
      final repository = TicketsRepository(client, pageSize: 2);
      const filters = TicketFilters(sort: 'priority');
      final first = await repository.fetchPage(filters);
      final second = await repository.fetchPage(filters, after: first.next);
      final third = await repository.fetchPage(filters, after: second.next);

      expect(first.items.map((t) => t['priority']), ['Urgent', 'High']);
      expect(second.items.map((t) => t['id']), [
        ticket(7)['id'],
        ticket(6)['id'],
      ]);
      expect(third.items.map((t) => t['id']), [ticket(5)['id']]);
      expect(third.next, isNull);
    },
  );

  test(
    'search safely quotes grammar and matches resident fields server-side',
    () async {
      late Uri requested;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport((request) async {
          requested = request.url;
          return rows([]);
        }),
      );
      addTearDown(client.dispose);
      const search = 'A, B ("100%")';
      await TicketsRepository(client).fetchPage(
        const TicketFilters(
          search: search,
          category: 'Electrical',
          status: 'Open',
        ),
      );
      final pattern = TicketsRepository.literalContains(search);
      expect(requested.queryParameters['or'], contains('title.ilike.$pattern'));
      expect(
        requested.queryParameters['or'],
        contains('search_resident.not.is.null'),
      );
      expect(
        requested.queryParameters['search_resident.or'],
        contains('room_no.ilike.$pattern'),
      );
      expect(requested.queryParameters['select'], contains('categories!inner'));
      expect(
        requested.queryParameters['categories.name'],
        'ilike.%Electrical%',
      );
      expect(pattern, contains(r'\"'));
      expect(pattern, contains(r'\\%'));
    },
  );

  test('legacy null priorities remain reachable in the final bucket', () async {
    final requests = <Uri>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        requests.add(request.url);
        final logic = request.url.queryParameters['or'] ?? '';
        if (!logic.contains('priority.is.null')) return rows([]);
        return rows([
          {...ticket(8), 'priority': null},
          {...ticket(7), 'priority': null},
        ]);
      }),
    );
    addTearDown(client.dispose);
    final page = await TicketsRepository(
      client,
      pageSize: 1,
    ).fetchPage(const TicketFilters(sort: 'priority'));
    expect(page.items.single['id'], ticket(8)['id']);
    expect(page.next!.priorityBucket, 4);
    expect(requests.last.queryParameters['or'], contains('priority.is.null'));
    expect(
      requests.last.queryParameters['or'],
      contains('and(priority.not.ilike.urgent'),
    );
  });

  test(
    'counts are independent exact HEAD queries with no page limit',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport((request) async {
          requests.add(request);
          final logic = request.url.queryParameters['or'] ?? '';
          final count = logic.contains('priority')
              ? 49
              : logic.contains('assigned')
              ? 67
              : 123;
          return http.Response(
            '',
            200,
            headers: {'content-range': '0-0/$count'},
          );
        }),
      );
      addTearDown(client.dispose);
      final stats = await TicketsRepository(client, pageSize: 2).fetchStats();
      expect([stats.open, stats.inProgress, stats.urgent], [123, 67, 49]);
      expect(requests, hasLength(3));
      expect(requests.every((r) => r.method == 'HEAD'), isTrue);
      expect(
        requests.every((r) => !r.url.queryParameters.containsKey('limit')),
        isTrue,
      );
      expect(
        requests.every((r) => r.headers['Prefer'] == 'count=exact'),
        isTrue,
      );
    },
  );

  test('fetchPage and fetchStats exclude rejected tickets', () async {
    final requests = <Uri>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        requests.add(request.url);
        if (request.method == 'HEAD') {
          return http.Response('', 200, headers: {'content-range': '0-0/1'});
        }
        return rows([]);
      }),
    );
    addTearDown(client.dispose);
    final repo = TicketsRepository(client);
    await repo.fetchPage(const TicketFilters());
    await repo.fetchStats();

    expect(
      requests.first.queryParameters['status'],
      contains('not.ilike.rejected'),
    );
    expect(
      requests.last.queryParameters['status'],
      contains('not.ilike.rejected'),
    );
  });

  test(
    'Urgent status with priority sort stops after urgent and high buckets',
    () async {
      final queriedBuckets = <String>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport((request) async {
          queriedBuckets.add(request.url.queryParameters['or'] ?? '');
          return rows([]);
        }),
      );
      addTearDown(client.dispose);
      final page = await TicketsRepository(
        client,
        pageSize: 5,
      ).fetchPage(const TicketFilters(status: 'Urgent', sort: 'priority'));
      expect(page.items, isEmpty);
      expect(queriedBuckets, hasLength(2));
      expect(queriedBuckets[0], contains('priority.ilike.urgent'));
      expect(queriedBuckets[1], contains('priority.ilike.high'));
    },
  );

  test('priority paging advances directly to probe bucket without re-querying drained buckets', () async {
    final page2OrClauses = <String>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        final logic = request.url.queryParameters['or'] ?? '';
        if (logic.contains('priority.ilike.urgent')) {
          return rows([ticket(10, priority: 'Urgent')]);
        }
        if (logic.contains('priority.ilike.high')) {
          return rows([]);
        }
        if (logic.contains('priority.ilike.medium')) {
          if (page2OrClauses.isNotEmpty) {
            page2OrClauses.add(logic);
          }
          return rows([ticket(9, priority: 'Medium')]);
        }
        return rows([]);
      }),
    );
    addTearDown(client.dispose);
    final repo = TicketsRepository(client, pageSize: 1);
    final first = await repo.fetchPage(const TicketFilters(sort: 'priority'));
    expect(first.items.single['id'], ticket(10)['id']);
    expect(first.next!.priorityBucket, 2);
    expect(first.next!.atBucketStart, isTrue);

    page2OrClauses.add('tracking');
    final second = await repo.fetchPage(
      const TicketFilters(sort: 'priority'),
      after: first.next,
    );
    expect(second.items.single['id'], ticket(9)['id']);
    expect(page2OrClauses.where((c) => c != 'tracking'), hasLength(1));
    expect(page2OrClauses.last, isNot(contains('created_at.eq.')));
  });

  test('category filters escape LIKE wildcards and use imatch for literal asterisks', () async {
    final queries = <Uri>[];
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        queries.add(request.url);
        return rows([]);
      }),
    );
    addTearDown(client.dispose);
    final repo = TicketsRepository(client);
    await repo.fetchPage(const TicketFilters(category: '50%_cat'));
    await repo.fetchPage(const TicketFilters(category: 'Wi*Fi'));

    expect(
      queries.first.queryParameters['categories.name'],
      r'ilike.%50\%\_cat%',
    );
    expect(
      queries.last.queryParameters['categories.name'],
      startsWith('imatch.'),
    );
  });

  test('TicketCursor trims priority and rejects missing paging identity', () {
    final cursor = TicketCursor.fromTicket(
      ticket(1, priority: '  Urgent  '),
      byPriority: true,
    );
    expect(cursor.priorityBucket, 0);
    expect(
      () => TicketCursor.fromTicket({'id': '', 'created_at': 'bad'}),
      throwsFormatException,
    );
    expect(
      () => TicketCursor.fromTicket({
        'id': '00000000-0000-4000-8000-000000000001',
        'created_at': 'not-a-timestamp',
      }),
      throwsFormatException,
    );
    expect(
      () => TicketCursor.fromTicket({
        'id': '',
        'created_at': '2026-10-27T12:00:00Z',
      }),
      throwsFormatException,
    );
    expect(
      () => TicketCursor.fromTicket({
        'id': '   ',
        'created_at': '2026-10-27T12:00:00Z',
      }),
      throwsFormatException,
    );
    expect(
      () => TicketCursor.fromTicket({'id': null, 'created_at': null}),
      throwsFormatException,
    );
    final padded = TicketCursor.fromTicket({
      'id': '  00000000-0000-4000-8000-000000000001  ',
      'created_at': '  2026-10-27T12:00:00Z  ',
    });
    expect(padded.id, '00000000-0000-4000-8000-000000000001');
    expect(padded.createdAt, '2026-10-27T12:00:00Z');
  });

  test(
    'status filters emit Open, In Progress, Urgent, and On Hold server clauses',
    () async {
      final orClauses = <String, String>{};
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport((request) async {
          final statusParam = request.url.queryParameters['or'] ?? '';
          orClauses['last'] = statusParam;
          return rows([]);
        }),
      );
      addTearDown(client.dispose);
      final repo = TicketsRepository(client);

      for (final expected in {
        'Open': 'status.ilike.open',
        'In Progress': 'or(status.ilike."in progress",status.ilike.assigned)',
        'Urgent': 'or(priority.ilike.urgent,priority.ilike.high)',
        'On Hold': 'status.ilike."on hold"',
      }.entries) {
        await repo.fetchPage(TicketFilters(status: expected.key));
        expect(
          orClauses['last'],
          '(and(${expected.value}))',
          reason: 'status=${expected.key}',
        );
      }
    },
  );

  test('fetchPage surfaces FormatException for malformed cursor identity and fetchCategories dedupes case-insensitively', () async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      httpClient: transport((request) async {
        if (request.url.path.endsWith('/categories')) {
          return rows([
            {'name': '  '},
            {'name': 'Electrical'},
            {'name': 'electrical'},
            {'name': 'Plumbing'},
            {'name': null},
          ]);
        }
        // Full page + 1 probe triggers TicketCursor.fromTicket on items.last.
        return rows([
          {
            'id': '00000000-0000-4000-8000-000000000001',
            'created_at': 'malformed-timestamp',
          },
          ticket(2),
        ]);
      }),
    );
    addTearDown(client.dispose);
    final repo = TicketsRepository(client, pageSize: 1);

    expect(await repo.fetchCategories(), ['Electrical', 'Plumbing']);
    await expectLater(
      repo.fetchPage(const TicketFilters()),
      throwsFormatException,
    );
  });
}
