import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/app_error_handler.dart';

/// A broadcast event received on the shared `admin_actions` realtime topic.
@immutable
class AdminAction {
  const AdminAction(this.event, this.data);

  final String event;
  final Map<String, dynamic> data;

  /// Target user of the action. `'*'` means every resident.
  String? get targetUserId => data['user_id']?.toString();

  /// True when the action is addressed to [userId] or to everyone.
  bool targets(String userId) => targetUserId == userId || targetUserId == '*';
}

/// Normalizes external realtime envelopes without trusting payload key types.
AdminAction? parseAdminAction(Map<String, dynamic> envelope) {
  final event = envelope['event'];
  if (event is! String || event.isEmpty) return null;
  final nested = envelope['payload'];
  final data = <String, dynamic>{
    ...envelope,
    if (nested is Map)
      for (final entry in nested.entries)
        if (entry.key is String) entry.key as String: entry.value,
  };
  return AdminAction(event, Map<String, dynamic>.unmodifiable(data));
}

/// Process-wide owner of the single `admin_actions` realtime channel.
///
/// Phoenix (which Supabase Realtime is built on) allows exactly one join per
/// topic per socket. When several screens each called
/// `supabase.channel('admin_actions')`, every new join superseded the previous
/// one, and any screen calling `removeChannel` sent a `phx_leave` that tore the
/// topic down for *all* listeners — silently killing the dashboard's
/// `user_deleted` / `rent_updated` handlers.
///
/// This bus joins the topic once, fans events out through a broadcast stream,
/// and leaves only when the last listener cancels.
class AdminActionsBus {
  AdminActionsBus._();

  static final AdminActionsBus instance = AdminActionsBus._();

  static const String _topic = 'admin_actions';

  late final StreamController<AdminAction> _controller =
      StreamController<AdminAction>.broadcast(
        onListen: () {
          unawaited(
            _join().catchError((Object error) {
              reportAppError(error, source: 'Realtime subscription');
            }),
          );
        },
        onCancel: _leave,
      );

  RealtimeChannel? _channel;
  Completer<void>? _subscribeCompleter;
  int _senders = 0;
  Future<void>? _leaving;

  /// Every admin action, regardless of event name.
  Stream<AdminAction> get stream => _controller.stream;

  /// Admin actions filtered to a single [event] name (e.g. `'rent_updated'`).
  Stream<AdminAction> on(String event) =>
      stream.where((action) => action.event == event);

  Future<void> _join() async {
    await _leaving;
    if (_channel != null || (!_controller.hasListener && _senders == 0)) return;
    final completion = Completer<void>();
    _subscribeCompleter = completion;
    _channel = Supabase.instance.client
        .channel(_topic)
        .onBroadcast(event: '*', callback: _onBroadcast);

    _channel!.subscribe((status, error) {
      if (status == RealtimeSubscribeStatus.subscribed) {
        if (!completion.isCompleted) {
          completion.complete();
        }
      } else if (status == RealtimeSubscribeStatus.channelError ||
          status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        if (!completion.isCompleted) {
          completion.complete();
        }
      }
    });
  }

  void _leave() {
    if (_controller.hasListener || _senders > 0) return;
    final channel = _channel;
    _channel = null;
    _subscribeCompleter = null;
    if (channel != null) {
      _leaving = Supabase.instance.client
          .removeChannel(channel)
          .then<void>((_) {})
          .catchError((Object error) {
            reportAppError(error, source: 'Realtime cleanup');
          });
    }
  }

  /// Sends a broadcast message over the shared topic without tearing down
  /// subscriptions for listening clients.
  Future<void> broadcast(
    String event, [
    Map<String, dynamic> payload = const {},
  ]) async {
    _senders++;
    try {
      await _join();
      final completer = _subscribeCompleter;
      if (completer != null && !completer.isCompleted) {
        try {
          await completer.future.timeout(const Duration(seconds: 4));
        } catch (_) {}
      }
      final channel = _channel;
      if (channel != null) {
        try {
          await channel.sendBroadcastMessage(event: event, payload: payload);
        } catch (e) {
          reportAppError(e, source: 'Realtime broadcast');
        }
      }
    } finally {
      _senders--;
      _leave();
    }
  }

  void _onBroadcast(Map<String, dynamic> envelope) {
    if (_controller.isClosed) return;

    // Dart senders (`sendBroadcastMessage`) put custom fields at the top level
    // of the envelope; JS / database (`realtime.send`) senders nest them under
    // `payload`. Normalise both shapes so listeners can read `user_id` directly.
    final action = parseAdminAction(envelope);
    if (action != null) _controller.add(action);
  }
}
