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
  AdminActionsBus._()
    : _clientOverride = null,
      _subscribeTimeout = const Duration(seconds: 4),
      _rejoinDelay = const Duration(seconds: 2);

  static final AdminActionsBus instance = AdminActionsBus._();

  @visibleForTesting
  AdminActionsBus.forTesting({
    SupabaseClient? client,
    Duration? subscribeTimeout,
    Duration? rejoinDelay,
  }) : _clientOverride = client,
       _subscribeTimeout = subscribeTimeout ?? const Duration(seconds: 4),
       _rejoinDelay = rejoinDelay ?? const Duration(milliseconds: 50);

  static const String _topic = 'admin_actions';

  /// Synthetic event emitted when the shared channel recovers after a drop.
  static const String reconnectEvent = 'reconnected';

  final SupabaseClient? _clientOverride;
  final Duration _subscribeTimeout;
  final Duration _rejoinDelay;

  SupabaseClient get _client => _clientOverride ?? Supabase.instance.client;

  late final StreamController<AdminAction> _controller =
      StreamController<AdminAction>.broadcast(
        onListen: () {
          unawaited(
            _join().catchError((Object error, StackTrace stack) {
              reportAppError(
                error,
                source: 'Realtime subscription',
                stackTrace: stack,
              );
            }),
          );
        },
        onCancel: _leave,
      );

  RealtimeChannel? _channel;
  Completer<void>? _subscribeCompleter;
  Future<void>? _joining;
  Future<void>? _leaving;
  Timer? _rejoinTimer;
  int _senders = 0;
  bool _needsRecovery = false;
  bool _disposed = false;

  /// Every admin action, regardless of event name.
  Stream<AdminAction> get stream => _controller.stream;

  /// Admin actions filtered to a single [event] name (e.g. `'rent_updated'`).
  Stream<AdminAction> on(String event) =>
      stream.where((action) => action.event == event);

  /// Emits when the shared realtime channel recovers after a drop or error.
  Stream<void> get onReconnect => on(reconnectEvent).map((_) {});

  Future<void> _join() {
    if (_disposed) return Future.value();
    final inFlight = _joining;
    if (inFlight != null) return inFlight;
    late final Future<void> future;
    future = _doJoin().whenComplete(() {
      if (identical(_joining, future)) {
        _joining = null;
      }
    });
    _joining = future;
    return future;
  }

  Future<void> _doJoin() async {
    _rejoinTimer?.cancel();
    _rejoinTimer = null;
    while (_leaving != null) {
      await _leaving;
    }
    if (_disposed ||
        _channel != null ||
        (!_controller.hasListener && _senders == 0)) {
      return;
    }
    final completion = Completer<void>();
    _subscribeCompleter = completion;
    final channel = _client
        .channel(_topic, opts: const RealtimeChannelConfig(self: true))
        .onBroadcast(event: '*', callback: _onBroadcast);
    _channel = channel;

    try {
      channel.subscribe((status, error) {
        if (!identical(_channel, channel)) {
          if (!completion.isCompleted) {
            completion.complete();
          }
          return;
        }
        switch (status) {
          case RealtimeSubscribeStatus.subscribed:
            if (!completion.isCompleted) {
              completion.complete();
            }
            if (_needsRecovery && !_controller.isClosed) {
              _needsRecovery = false;
              _controller.add(
                const AdminAction(reconnectEvent, <String, dynamic>{
                  'user_id': '*',
                }),
              );
            }
          case RealtimeSubscribeStatus.channelError:
          case RealtimeSubscribeStatus.timedOut:
            if (_controller.hasListener) {
              _needsRecovery = true;
            }
            if (error != null) {
              reportAppError(error, source: 'Realtime subscription');
            }
            if (!completion.isCompleted) {
              completion.complete();
            }
          case RealtimeSubscribeStatus.closed:
            if (!completion.isCompleted) {
              completion.complete();
            }
            _handleChannelClosed(channel);
        }
      });
    } catch (_) {
      if (identical(_channel, channel)) {
        _channel = null;
        _subscribeCompleter = null;
      }
      rethrow;
    }
  }

  void _handleChannelClosed(RealtimeChannel channel) {
    if (!identical(_channel, channel)) return;
    _channel = null;
    _subscribeCompleter = null;
    if (_disposed || !_controller.hasListener) return;
    _needsRecovery = true;
    _scheduleRejoin();
  }

  void _scheduleRejoin() {
    if (_disposed || !_controller.hasListener) return;
    if (_rejoinTimer?.isActive ?? false) return;
    _rejoinTimer = Timer(_rejoinDelay, () {
      _rejoinTimer = null;
      if (_disposed || !_controller.hasListener) return;
      unawaited(
        _join().catchError((Object error, StackTrace stack) {
          reportAppError(error, source: 'Realtime rejoin', stackTrace: stack);
        }),
      );
    });
  }

  void _leave() {
    if (_controller.hasListener || _senders > 0) return;
    _rejoinTimer?.cancel();
    _rejoinTimer = null;
    _needsRecovery = false;
    final channel = _channel;
    _channel = null;
    _subscribeCompleter = null;
    if (channel != null) {
      late final Future<void> leaving;
      leaving = _client
          .removeChannel(channel)
          .then<void>((_) {})
          .catchError((Object error, StackTrace stack) {
            reportAppError(
              error,
              source: 'Realtime cleanup',
              stackTrace: stack,
            );
          })
          .whenComplete(() {
            if (identical(_leaving, leaving)) {
              _leaving = null;
            }
          });
      _leaving = leaving;
    }
  }

  /// Sends a broadcast message over the shared topic without tearing down
  /// subscriptions for listening clients.
  Future<void> broadcast(
    String event, [
    Map<String, dynamic> payload = const {},
  ]) async {
    if (_disposed) return;
    _senders++;
    try {
      try {
        await _join();
      } catch (e, stack) {
        reportAppError(e, source: 'Realtime broadcast', stackTrace: stack);
        return;
      }
      final completer = _subscribeCompleter;
      if (completer != null && !completer.isCompleted) {
        try {
          await completer.future.timeout(_subscribeTimeout);
        } catch (_) {}
      }
      final channel = _channel;
      if (channel != null) {
        try {
          final response = await channel.sendBroadcastMessage(
            event: event,
            payload: Map<String, dynamic>.of(payload),
          );
          if (response != ChannelResponse.ok) {
            reportAppError(
              StateError('Realtime broadcast $event returned ${response.name}'),
              source: 'Realtime broadcast',
            );
          }
        } catch (e, stack) {
          reportAppError(e, source: 'Realtime broadcast', stackTrace: stack);
        }
      } else {
        reportAppError(
          StateError('Realtime broadcast $event dropped: channel closed'),
          source: 'Realtime broadcast',
        );
      }
    } finally {
      _senders--;
      _leave();
    }
  }

  @visibleForTesting
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _rejoinTimer?.cancel();
    _rejoinTimer = null;
    _needsRecovery = false;
    final channel = _channel;
    _channel = null;
    _subscribeCompleter = null;
    if (channel != null) {
      try {
        await _client.removeChannel(channel);
      } catch (e, stack) {
        reportAppError(e, source: 'Realtime cleanup', stackTrace: stack);
      }
    }
    while (_leaving != null) {
      await _leaving;
    }
    await _controller.close();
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
