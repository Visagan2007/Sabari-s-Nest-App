import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';

class TicketActivityEvent {
  const TicketActivityEvent({
    required this.id,
    required this.actorId,
    required this.action,
    required this.createdAt,
    this.oldValue,
    this.newValue,
  });

  factory TicketActivityEvent.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) throw const FormatException('Invalid ticket activity.');
    return TicketActivityEvent(
      id: id,
      actorId: json['actor_id']?.toString() ?? '',
      action: json['action']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      oldValue: json['old_value']?.toString(),
      newValue: json['new_value']?.toString(),
    );
  }

  final String id;
  final String actorId;
  final String action;
  final DateTime? createdAt;
  final String? oldValue;
  final String? newValue;

  String get title => switch (action) {
    'ticket_created' => 'Ticket submitted',
    'status_changed' => 'Status changed',
    'priority_changed' => 'Priority changed',
    'location_changed' => 'Location changed',
    'category_changed' || 'category_id_changed' => 'Category changed',
    _ => 'Ticket updated',
  };

  String? get detail {
    // The audit row stores the category UUID, not a human-readable category.
    if (action == 'category_id_changed') return null;
    final before = oldValue?.trim();
    final after = newValue?.trim();
    if (before != null &&
        before.isNotEmpty &&
        after != null &&
        after.isNotEmpty) {
      return '$before → $after';
    }
    return after == null || after.isEmpty ? null : after;
  }
}

class TicketActivityPage {
  const TicketActivityPage({required this.events, required this.hasEarlier});

  final List<TicketActivityEvent> events;
  final bool hasEarlier;
}

/// Reads actual event rows under the signed-in user's existing RLS policy.
class TicketActivityRepository {
  TicketActivityRepository(this.client);

  final SupabaseClient client;
  static const pageSize = 30;

  Future<TicketActivityPage> fetch(String ticketId) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) throw const AppSessionExpiredException();
    final rows = await client
        .from('ticket_activity')
        .select('id, actor_id, action, old_value, new_value, created_at')
        .eq('ticket_id', ticketId)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(pageSize + 1)
        .timeout(const Duration(seconds: 15));
    if (client.auth.currentUser?.id != userId) {
      throw const AppSessionExpiredException();
    }
    return TicketActivityPage(
      events: List.unmodifiable(
        rows.take(pageSize).map(TicketActivityEvent.fromJson),
      ),
      hasEarlier: rows.length > pageSize,
    );
  }
}
