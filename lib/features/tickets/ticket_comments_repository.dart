import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';

@immutable
class TicketComment {
  const TicketComment({
    required this.id,
    required this.ticketId,
    required this.userId,
    required this.message,
    required this.isInternal,
    required this.createdAt,
    this.authorName,
    this.authorRole,
  });

  final String id;
  final String ticketId;
  final String userId;
  final String message;
  final bool isInternal;
  final DateTime createdAt;
  final String? authorName;
  final String? authorRole;

  String authorLabel({required String? currentUserId, required bool isStaff}) {
    if (currentUserId != null && userId == currentUserId) {
      return 'You';
    }
    if (isStaff) {
      final trimmedName = authorName?.trim() ?? '';
      if (trimmedName.isNotEmpty) return trimmedName;
      return isInternal ? 'Staff' : 'Resident';
    }
    return 'Hostel Staff';
  }

  factory TicketComment.fromRow(
    Map<String, dynamic> row, {
    bool isStaff = false,
  }) {
    String? authorName;
    String? authorRole;
    if (isStaff && row['profiles'] is Map) {
      final profile = Map<String, dynamic>.from(row['profiles'] as Map);
      authorName = profile['name']?.toString();
      authorRole = profile['role']?.toString();
    }
    return TicketComment(
      id: (row['id'] ?? '').toString(),
      ticketId: (row['ticket_id'] ?? '').toString(),
      userId: (row['user_id'] ?? '').toString(),
      message: (row['message'] ?? '').toString(),
      isInternal: row['is_internal'] == true,
      createdAt:
          DateTime.tryParse(row['created_at']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      authorName: authorName,
      authorRole: authorRole,
    );
  }
}

@immutable
class TicketCommentsPage {
  const TicketCommentsPage({required this.comments, required this.hasEarlier});

  final List<TicketComment> comments;
  final bool hasEarlier;
}

class TicketCommentsRepository {
  TicketCommentsRepository(this.client, {this.isStaff = false});

  static const int pageSize = 50;
  static const int maxMessageLength = 1000;
  static const Duration _timeout = Duration(seconds: 15);

  final SupabaseClient client;
  final bool isStaff;

  String get _selectColumns => isStaff
      ? 'id, ticket_id, user_id, message, is_internal, created_at, profiles:user_id(name, role)'
      : 'id, ticket_id, user_id, message, is_internal, created_at';

  Future<TicketCommentsPage> fetch(String ticketId) async {
    final trimmedTicketId = ticketId.trim();
    if (trimmedTicketId.isEmpty) {
      return const TicketCommentsPage(comments: [], hasEarlier: false);
    }

    final userId = client.auth.currentUser?.id;
    if (userId == null) throw const AppSessionExpiredException();

    var query = client
        .from('ticket_comments')
        .select(_selectColumns)
        .eq('ticket_id', trimmedTicketId);

    if (!isStaff) {
      query = query.eq('is_internal', false);
    }

    final Object raw;
    try {
      raw = await query
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(pageSize + 1)
          .timeout(_timeout);
    } on TypeError {
      throw const FormatException('Unexpected ticket comments response.');
    }

    if (client.auth.currentUser?.id != userId) {
      throw const AppSessionExpiredException();
    }

    if (raw is! List) {
      throw const FormatException('Unexpected ticket comments response.');
    }

    final parsed = <TicketComment>[];
    for (final item in raw) {
      if (item is Map) {
        parsed.add(
          TicketComment.fromRow(
            Map<String, dynamic>.from(item),
            isStaff: isStaff,
          ),
        );
      }
    }

    final hasEarlier = parsed.length > pageSize;
    final bounded = parsed.take(pageSize).toList(growable: false);
    return TicketCommentsPage(
      comments: bounded.reversed.toList(growable: false),
      hasEarlier: hasEarlier,
    );
  }

  Future<TicketComment> addComment({
    required String ticketId,
    required String message,
    bool isInternal = false,
  }) async {
    final trimmedTicketId = ticketId.trim();
    if (trimmedTicketId.isEmpty) {
      throw const FormatException('Ticket ID cannot be empty.');
    }
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty) {
      throw const FormatException('Message cannot be empty.');
    }
    if (trimmedMessage.length > maxMessageLength) {
      throw const FormatException(
        'Message cannot exceed $maxMessageLength characters.',
      );
    }

    final userId = client.auth.currentUser?.id;
    if (userId == null) throw const AppSessionExpiredException();

    final effectiveInternal = isStaff && isInternal;
    final Object raw = await client
        .from('ticket_comments')
        .insert({
          'ticket_id': trimmedTicketId,
          'user_id': userId,
          'message': trimmedMessage,
          'is_internal': effectiveInternal,
        })
        .select(_selectColumns)
        .single()
        .timeout(_timeout);

    if (client.auth.currentUser?.id != userId) {
      throw const AppSessionExpiredException();
    }

    if (raw is Map) {
      return TicketComment.fromRow(
        Map<String, dynamic>.from(raw),
        isStaff: isStaff,
      );
    }
    return TicketComment(
      id: '',
      ticketId: trimmedTicketId,
      userId: userId,
      message: trimmedMessage,
      isInternal: effectiveInternal,
      createdAt: DateTime.now().toUtc(),
    );
  }
}
