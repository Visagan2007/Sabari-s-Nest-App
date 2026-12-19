import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';

@immutable
class AppNotification {
  const AppNotification({
    required this.id,
    required this.userId,
    required this.title,
    required this.message,
    required this.isRead,
    required this.createdAt,
  });

  final String id;
  final String userId;
  final String title;
  final String message;
  final bool isRead;
  final DateTime createdAt;

  AppNotification copyWith({bool? isRead}) => AppNotification(
    id: id,
    userId: userId,
    title: title,
    message: message,
    isRead: isRead ?? this.isRead,
    createdAt: createdAt,
  );

  factory AppNotification.fromRow(Map<String, dynamic> row) {
    return AppNotification(
      id: (row['id'] ?? '').toString(),
      userId: (row['user_id'] ?? '').toString(),
      title: (row['title'] ?? '').toString(),
      message: (row['message'] ?? '').toString(),
      isRead: row['is_read'] == true,
      createdAt:
          DateTime.tryParse(row['created_at']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

class NotificationsRepository {
  NotificationsRepository(this.client);

  static const int pageSize = 40;
  static const Duration _timeout = Duration(seconds: 15);

  final SupabaseClient client;

  String _requireUserId() {
    final userId = client.auth.currentUser?.id;
    if (userId == null) throw const AppSessionExpiredException();
    return userId;
  }

  void _ensureSameUser(String expectedUserId) {
    if (client.auth.currentUser?.id != expectedUserId) {
      throw const AppSessionExpiredException();
    }
  }

  Future<List<AppNotification>> fetchRecent() async {
    final userId = _requireUserId();
    final Object? raw;
    try {
      raw = await client
          .from('notifications')
          .select('id, user_id, title, message, is_read, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(pageSize)
          .timeout(_timeout);
    } on TypeError {
      throw const FormatException('Unexpected notifications response.');
    }
    _ensureSameUser(userId);

    if (raw is! List) {
      throw const FormatException('Unexpected notifications response.');
    }

    final result = <AppNotification>[];
    for (final item in raw) {
      if (item is Map) {
        result.add(AppNotification.fromRow(Map<String, dynamic>.from(item)));
      }
    }
    return result;
  }

  Future<int> fetchUnreadCount() async {
    final userId = _requireUserId();
    final Object raw = await client
        .from('notifications')
        .select('id')
        .eq('user_id', userId)
        .eq('is_read', false)
        .limit(pageSize)
        .timeout(_timeout);
    _ensureSameUser(userId);

    if (raw is! List) return 0;
    return raw.length;
  }

  Future<void> markRead(String notificationId) async {
    final trimmedId = notificationId.trim();
    if (trimmedId.isEmpty) return;
    final userId = _requireUserId();
    await client
        .from('notifications')
        .update({'is_read': true})
        .eq('id', trimmedId)
        .eq('user_id', userId)
        .select('id')
        .timeout(_timeout);
    _ensureSameUser(userId);
  }

  Future<void> markAllRead() async {
    final userId = _requireUserId();
    await client
        .from('notifications')
        .update({'is_read': true})
        .eq('user_id', userId)
        .eq('is_read', false)
        .select('id')
        .timeout(_timeout);
    _ensureSameUser(userId);
  }
}
