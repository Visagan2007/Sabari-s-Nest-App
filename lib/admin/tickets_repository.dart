import 'package:supabase_flutter/supabase_flutter.dart';

/// List queries stay bounded as maintenance history grows. Details are fetched
/// by the existing detail screen, and dashboard counters use independent counts.
class TicketsRepository {
  TicketsRepository(this._client, {this.pageSize = 40})
    : assert(pageSize > 0 && pageSize <= 100);

  final SupabaseClient _client;
  final int pageSize;
  static const _priorities = ['urgent', 'high', 'medium', 'low'];
  static const _columns =
      'id, display_id, title, location, status, priority, created_at, updated_at, '
      'profiles:student_id(id, name, room_no, bed_no, phone, avatar_url)';

  Future<TicketPage> fetchPage(TicketFilters filters, {TicketCursor? after}) =>
      _fetchPage(filters, after: after).timeout(const Duration(seconds: 15));

  Future<TicketPage> _fetchPage(
    TicketFilters filters, {
    TicketCursor? after,
  }) async {
    final rows = <Map<String, dynamic>>[];
    final byPriority = filters.sort == 'priority';
    var bucket = byPriority ? after?.priorityBucket ?? 0 : 0;
    final lastBucket = byPriority ? _priorities.length : 0;

    while (bucket <= lastBucket && rows.length <= pageSize) {
      final category = filters.category == 'All'
          ? 'categories(id, name)'
          : 'categories!inner(id, name)';
      final searchJoin = filters.search.isEmpty
          ? ''
          : ',search_resident:student_id()';
      var query = _client
          .from('tickets')
          .select('$_columns,$category$searchJoin')
          .not('status', 'ilike', 'resolved')
          .not('status', 'ilike', 'closed');
      if (filters.category != 'All') {
        query = query.ilike('categories.name', '%${filters.category}%');
      }

      final clauses = <String>[];
      switch (filters.status) {
        case 'Open':
          clauses.add('status.ilike.open');
        case 'In Progress':
          clauses.add('or(status.ilike."in progress",status.ilike.assigned)');
        case 'Urgent':
          clauses.add('or(priority.ilike.urgent,priority.ilike.high)');
        case 'On Hold':
          clauses.add('status.ilike."on hold"');
      }
      if (filters.search.isNotEmpty) {
        // PostgREST aliases every '*' in ILIKE patterns to '%'. A regex with
        // escaped metacharacters preserves literal asterisks in user input.
        final literalAsterisk = filters.search.contains('*');
        final searchOperator = literalAsterisk ? 'imatch' : 'ilike';
        final pattern = literalAsterisk
            ? _literal(RegExp.escape(filters.search))
            : literalContains(filters.search);
        // An empty alias lets the top-level OR match resident fields without
        // discarding the full resident object used to render the card.
        query = query.or(
          'name.$searchOperator.$pattern,room_no.$searchOperator.$pattern',
          referencedTable: 'search_resident',
        );
        clauses.add(
          'or(display_id.$searchOperator.$pattern,title.$searchOperator.$pattern,'
          'description.$searchOperator.$pattern,location.$searchOperator.$pattern,'
          'search_resident.not.is.null)',
        );
      }
      if (byPriority) {
        if (bucket < _priorities.length) {
          clauses.add('priority.ilike.${_priorities[bucket]}');
        } else {
          // Current schema forbids null priorities, but older restored data
          // must remain reachable too: SQL NOT ILIKE alone excludes NULL.
          clauses.add(
            'or(priority.is.null,and('
            '${_priorities.map((p) => 'priority.not.ilike.$p').join(',')}))',
          );
        }
      }
      if (after != null && (!byPriority || bucket == after.priorityBucket)) {
        final comparison = filters.sort == 'oldest' ? 'gt' : 'lt';
        final date = _literal(after.createdAt);
        final id = _literal(after.id);
        clauses.add(
          'or(created_at.$comparison.$date,'
          'and(created_at.eq.$date,id.$comparison.$id))',
        );
      }
      if (clauses.isNotEmpty) query = query.or('and(${clauses.join(',')})');
      final remaining = pageSize + 1 - rows.length;
      final result = await query
          .order('created_at', ascending: filters.sort == 'oldest')
          .order('id', ascending: filters.sort == 'oldest')
          .limit(remaining);
      rows.addAll(result);
      if (result.length >= remaining || !byPriority) break;
      bucket++;
    }

    final hasMore = rows.length > pageSize;
    final items = rows.take(pageSize).toList(growable: false);
    return TicketPage(
      items: items,
      next: hasMore && items.isNotEmpty
          ? TicketCursor.fromTicket(items.last, byPriority: byPriority)
          : null,
    );
  }

  Future<TicketStats> fetchStats() async {
    final counts = await Future.wait<int>([
      _client.from('tickets').count(CountOption.exact).ilike('status', 'open'),
      _client
          .from('tickets')
          .count(CountOption.exact)
          .or('status.ilike."in progress",status.ilike.assigned'),
      _client
          .from('tickets')
          .count(CountOption.exact)
          .not('status', 'ilike', 'resolved')
          .not('status', 'ilike', 'closed')
          .or('priority.ilike.urgent,priority.ilike.high'),
    ]).timeout(const Duration(seconds: 15));
    return TicketStats(counts[0], counts[1], counts[2]);
  }

  /// Values in a PostgREST logical expression must be quoted separately from
  /// its grammar. LIKE metacharacters are escaped so a search remains literal.
  static String literalContains(String value) => _literal(
    '%${value.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_').replaceAll('*', r'\*')}%',
  );

  static String _literal(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

class TicketFilters {
  const TicketFilters({
    this.status = 'All',
    this.category = 'All',
    this.search = '',
    this.sort = 'newest',
  });

  final String status;
  final String category;
  final String search;
  final String sort;
}

class TicketCursor {
  const TicketCursor(this.createdAt, this.id, {this.priorityBucket = 0});

  factory TicketCursor.fromTicket(
    Map<String, dynamic> ticket, {
    bool byPriority = false,
  }) {
    final createdAt = ticket['created_at']?.toString() ?? '';
    final id = ticket['id']?.toString() ?? '';
    if (DateTime.tryParse(createdAt) == null || id.isEmpty) {
      throw const FormatException('A ticket is missing its paging identity.');
    }
    final priority = (ticket['priority'] ?? '').toString().toLowerCase();
    final index = TicketsRepository._priorities.indexOf(priority);
    return TicketCursor(
      createdAt,
      id,
      priorityBucket: byPriority
          ? (index < 0 ? TicketsRepository._priorities.length : index)
          : 0,
    );
  }

  final String createdAt;
  final String id;
  final int priorityBucket;
}

class TicketPage {
  const TicketPage({required this.items, required this.next});
  final List<Map<String, dynamic>> items;
  final TicketCursor? next;
}

class TicketStats {
  const TicketStats(this.open, this.inProgress, this.urgent);
  final int open;
  final int inProgress;
  final int urgent;
}
