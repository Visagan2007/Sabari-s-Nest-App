import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRealtimeChannel implements RealtimeChannel {
  _FakeRealtimeChannel({
    required this.name,
    required this.opts,
    required this.onSend,
  });

  final String name;
  final RealtimeChannelConfig opts;
  final Future<ChannelResponse> Function(
    _FakeRealtimeChannel channel,
    String event,
    Map<String, dynamic> payload,
  )
  onSend;

  final List<void Function(Map<String, dynamic>)> _broadcastCallbacks = [];
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool unsubscribed = false;

  void emitStatus(RealtimeSubscribeStatus status, [Object? error]) {
    _subscribeCb?.call(status, error);
  }

  void emitBroadcast(Map<String, dynamic> envelope) {
    for (final cb in List.of(_broadcastCallbacks)) {
      cb(envelope);
    }
  }

  @override
  RealtimeChannel onBroadcast({
    required String event,
    required void Function(Map<String, dynamic> payload) callback,
  }) {
    _broadcastCallbacks.add(callback);
    return this;
  }

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) {
    _subscribeCb = callback;
    return this;
  }

  @override
  Future<ChannelResponse> sendBroadcastMessage({
    required String event,
    required Map<String, dynamic> payload,
  }) async {
    // Mimic realtime_client-2.13.2/lib/src/realtime_channel.dart:792
    // which mutates `payload` in place and throws on `const {}`.
    payload['type'] = 'broadcast';
    payload['event'] = event;
    return onSend(this, event, payload);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSupabaseClient implements SupabaseClient {
  final List<_FakeRealtimeChannel> createdChannels = [];
  final List<_FakeRealtimeChannel> removedChannels = [];
  ChannelResponse nextBroadcastResponse = ChannelResponse.ok;
  bool autoSubscribe = true;

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    late final _FakeRealtimeChannel fake;
    fake = _FakeRealtimeChannel(
      name: name,
      opts: opts,
      onSend: (channel, event, payload) async {
        final response = nextBroadcastResponse;
        if (response == ChannelResponse.ok && channel.opts.self) {
          channel.emitBroadcast(<String, dynamic>{
            'event': event,
            'payload': Map<String, dynamic>.of(payload),
          });
        }
        return response;
      },
    );
    createdChannels.add(fake);
    if (autoSubscribe) {
      scheduleMicrotask(
        () => fake.emitStatus(RealtimeSubscribeStatus.subscribed),
      );
    }
    return fake;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final fake = channel as _FakeRealtimeChannel;
    fake.unsubscribed = true;
    removedChannels.add(fake);
    fake.emitStatus(RealtimeSubscribeStatus.closed);
    return 'ok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('broadcasts normalize nested payloads and preserve direct fields', () {
    final direct = parseAdminAction({
      'event': 'rent_updated',
      'user_id': 'fixture',
    });
    final nested = parseAdminAction({
      'event': 'rent_updated',
      'payload': {'user_id': 'fixture'},
    });
    expect(direct?.targets('fixture'), isTrue);
    expect(nested?.targets('fixture'), isTrue);
    expect(nested?.targets('other'), isFalse);
    expect(
      parseAdminAction({'event': 'refresh', 'user_id': '*'})?.targets('any'),
      isTrue,
    );
  });

  test('invalid events and payload types cannot crash realtime listeners', () {
    expect(parseAdminAction({'event': 42}), isNull);
    expect(parseAdminAction({'event': ''}), isNull);
    final action = parseAdminAction({
      'event': 'refresh',
      'payload': {42: 'invalid', 'user_id': 'fixture'},
    });
    expect(action?.targets('fixture'), isTrue);
    expect(() => action!.data['user_id'] = 'other', throwsUnsupportedError);
  });

  group('AdminActionsBus lifecycle and resilience', () {
    test(
      'broadcast clones default const {} payload and delivers self broadcasts',
      () async {
        final client = _FakeSupabaseClient();
        final bus = AdminActionsBus.forTesting(client: client);
        addTearDown(bus.dispose);

        final received = <AdminAction>[];
        final sub = bus.on('room_updated').listen(received.add);
        await Future<void>.delayed(Duration.zero);

        await bus.broadcast('room_updated');
        await Future<void>.delayed(Duration.zero);

        expect(client.createdChannels, hasLength(1));
        expect(client.createdChannels.single.opts.self, isTrue);
        expect(received, hasLength(1));
        expect(received.single.event, 'room_updated');
        await sub.cancel();
      },
    );

    test('concurrent _join calls coalesce onto a single channel', () async {
      final client = _FakeSupabaseClient()..autoSubscribe = false;
      final bus = AdminActionsBus.forTesting(
        client: client,
        subscribeTimeout: const Duration(milliseconds: 100),
      );
      addTearDown(bus.dispose);

      final sub = bus.stream.listen((_) {});
      final b1 = bus.broadcast('rent_updated', {'user_id': 'u1'});
      final b2 = bus.broadcast('room_updated');
      expect(client.createdChannels, hasLength(1));

      client.createdChannels.single.emitStatus(
        RealtimeSubscribeStatus.subscribed,
      );
      await Future.wait([b1, b2]);
      expect(client.createdChannels, hasLength(1));
      await sub.cancel();
    });

    test(
      'closed status clears dead channel, schedules rejoin, and emits recovery',
      () async {
        final client = _FakeSupabaseClient();
        final bus = AdminActionsBus.forTesting(
          client: client,
          rejoinDelay: Duration.zero,
        );
        addTearDown(bus.dispose);

        final events = <AdminAction>[];
        var reconnectCount = 0;
        final reconnected = Completer<void>();
        final sub1 = bus.stream.listen(events.add);
        final sub2 = bus.onReconnect.listen((_) {
          reconnectCount++;
          if (!reconnected.isCompleted) reconnected.complete();
        });

        await Future<void>.delayed(Duration.zero);
        expect(client.createdChannels, hasLength(1));
        expect(reconnectCount, 0);
        expect(events, isEmpty);

        // Simulate unexpected server/socket channel close.
        client.createdChannels.first.emitStatus(RealtimeSubscribeStatus.closed);

        await reconnected.future.timeout(const Duration(seconds: 5));
        expect(client.createdChannels, hasLength(2));
        expect(reconnectCount, 1);
        expect(
          events.map((e) => e.event),
          contains(AdminActionsBus.reconnectEvent),
        );

        // Intentional unsubscribe must NOT trigger a rejoin.
        await sub1.cancel();
        await sub2.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(client.createdChannels, hasLength(2));
        expect(client.removedChannels, hasLength(1));
      },
    );

    test(
      'channelError/timedOut recovery emits reconnect notification',
      () async {
        final client = _FakeSupabaseClient();
        final previousTelemetry = appErrorTelemetry;
        final diagnostics = <AppErrorDiagnostic>[];
        appErrorTelemetry = diagnostics.add;
        addTearDown(() => appErrorTelemetry = previousTelemetry);

        final bus = AdminActionsBus.forTesting(client: client);
        addTearDown(bus.dispose);

        var reconnects = 0;
        final sub = bus.onReconnect.listen((_) => reconnects++);
        await Future<void>.delayed(Duration.zero);
        expect(reconnects, 0);

        client.createdChannels.single.emitStatus(
          RealtimeSubscribeStatus.channelError,
          StateError('socket dropped'),
        );
        expect(
          diagnostics.any((d) => d.source == 'Realtime subscription'),
          isTrue,
        );

        client.createdChannels.single.emitStatus(
          RealtimeSubscribeStatus.subscribed,
        );
        await Future<void>.delayed(Duration.zero);
        expect(reconnects, 1);
        await sub.cancel();
      },
    );

    test(
      'non-ok ChannelResponse from sendBroadcastMessage reports telemetry',
      () async {
        final client = _FakeSupabaseClient()
          ..nextBroadcastResponse = ChannelResponse.error;
        final previousTelemetry = appErrorTelemetry;
        final diagnostics = <AppErrorDiagnostic>[];
        appErrorTelemetry = diagnostics.add;
        addTearDown(() => appErrorTelemetry = previousTelemetry);

        final bus = AdminActionsBus.forTesting(client: client);
        addTearDown(bus.dispose);

        await bus.broadcast('rent_updated', {'user_id': '*'});
        expect(
          diagnostics.any((d) => d.source == 'Realtime broadcast'),
          isTrue,
        );
      },
    );
  });
}
