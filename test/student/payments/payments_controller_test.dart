import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/student/payments/payments_controller.dart';
import 'package:hostel_admin/student/payments/payments_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _TestRealtimeChannel implements RealtimeChannel {
  _TestRealtimeChannel(this.name);

  final String name;
  final List<void Function(PostgresChangePayload)> _pgCallbacks = [];
  void Function(RealtimeSubscribeStatus status, Object? error)? _subscribeCb;
  bool removed = false;

  void emitStatus(RealtimeSubscribeStatus status, [Object? error]) {
    _subscribeCb?.call(status, error);
  }

  void emitPostgresChange(PostgresChangePayload payload) {
    for (final cb in List.of(_pgCallbacks)) {
      cb(payload);
    }
  }

  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload payload) callback,
  }) {
    _pgCallbacks.add(callback);
    return this;
  }

  @override
  RealtimeChannel onBroadcast({
    required String event,
    required void Function(Map<String, dynamic> payload) callback,
  }) => this;

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) {
    _subscribeCb = callback;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestSupabaseClient implements SupabaseClient {
  _TestSupabaseClient(this._inner, {this.throwOnRemove = false});

  final SupabaseClient _inner;
  final bool throwOnRemove;
  final List<_TestRealtimeChannel> createdChannels = [];
  final List<_TestRealtimeChannel> removedChannels = [];

  @override
  GoTrueClient get auth => _inner.auth;

  @override
  PostgrestFilterBuilder<T> rpc<T>(
    String fn, {
    Map<String, dynamic>? params,
    dynamic get = false,
  }) => _inner.rpc<T>(fn, params: params, get: get);

  @override
  SupabaseQueryBuilder from(String table) => _inner.from(table);

  @override
  RealtimeChannel channel(
    String name, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) {
    final ch = _TestRealtimeChannel(name);
    createdChannels.add(ch);
    return ch;
  }

  @override
  Future<String> removeChannel(RealtimeChannel channel) async {
    final ch = channel as _TestRealtimeChannel;
    ch.removed = true;
    removedChannels.add(ch);
    if (throwOnRemove) {
      throw StateError('Simulated removeChannel error');
    }
    return 'ok';
  }

  @override
  Future<void> dispose() => _inner.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<({_TestSupabaseClient client, MockClient transport})> _createClient(
  FutureOr<http.Response> Function(http.Request request) handler, {
  String? userId = 'resident-1',
  bool throwOnRemove = false,
}) async {
  final transport = MockClient((request) async => handler(request));
  final raw = SupabaseClient(
    'https://example.supabase.co',
    'test-public-key',
    httpClient: transport,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  if (userId != null) {
    await raw.auth.setInitialSession(
      jsonEncode({
        'access_token': 'token-$userId',
        'token_type': 'bearer',
        'user': {'id': userId},
      }),
    );
  }
  return (
    client: _TestSupabaseClient(raw, throwOnRemove: throwOnRemove),
    transport: transport,
  );
}

http.Response _jsonResponse(
  http.Request request,
  Object body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

void main() {
  group('PaymentsController', () {
    test('healthy mount does not double-fetch when realtime joins', () async {
      var requests = 0;
      final env = await _createClient((request) {
        requests++;
        return _jsonResponse(request, {
          'profile': {'name': 'Resident'},
          'invoices': [
            {'id': 'inv-1', 'amount_due': 500},
          ],
        });
      });
      final bus = AdminActionsBus.forTesting(client: env.client);
      final controller = PaymentsController(client: env.client, bus: bus);
      try {
        controller.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(requests, 1);
        expect(controller.data?.totalDue, 500);

        final channel = env.client.createdChannels.singleWhere(
          (c) => c.name.startsWith('student_payments_'),
        );
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        // _resyncOnJoin starts false, so healthy subscribe must NOT re-fetch.
        expect(requests, 1);
      } finally {
        controller.dispose();
        await bus.dispose();
        await env.client.dispose();
        env.transport.close();
      }
    });

    test('resyncs after channel error or initial load failure', () async {
      var failFirst = true;
      var requests = 0;
      final env = await _createClient((request) {
        requests++;
        if (failFirst) {
          return _jsonResponse(request, {
            'code': '503',
            'message': 'unavailable',
          }, status: 503);
        }
        return _jsonResponse(request, {
          'profile': {'name': 'Resident'},
          'invoices': [
            {'id': 'inv-1', 'amount_due': 750},
          ],
        });
      });
      final bus = AdminActionsBus.forTesting(client: env.client);
      final controller = PaymentsController(client: env.client, bus: bus);
      try {
        controller.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(requests, 1);
        expect(controller.loadState.error, isNotNull);

        failFirst = false;
        // Initial load error enables resync on join.
        final channel = env.client.createdChannels.singleWhere(
          (c) => c.name.startsWith('student_payments_'),
        );
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(requests, 2);
        expect(controller.data?.totalDue, 750);

        // Subsequent disconnect -> reconnect also resyncs.
        channel.emitStatus(RealtimeSubscribeStatus.channelError);
        channel.emitStatus(RealtimeSubscribeStatus.subscribed);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(requests, 3);
      } finally {
        controller.dispose();
        await bus.dispose();
        await env.client.dispose();
        env.transport.close();
      }
    });

    test('refresh(force: true) invalidates cached repository data and recovers after signed-out start', () async {
      var requests = 0;
      var amountDue = 100;
      final env = await _createClient((request) {
        requests++;
        return _jsonResponse(request, {
          'profile': {'name': 'Resident'},
          'invoices': [
            {'id': 'inv-1', 'amount_due': amountDue},
          ],
        });
      }, userId: null);
      final bus = AdminActionsBus.forTesting(client: env.client);
      final controller = PaymentsController(client: env.client, bus: bus);
      try {
        controller.start();
        expect(controller.loadState.error, isA<AppSessionExpiredException>());
        expect(requests, 0);

        // Sign in and recover via refresh().
        await env.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'token-resident-1',
            'token_type': 'bearer',
            'user': {'id': 'resident-1'},
          }),
        );
        // Seed repository cache as if Home fetched earlier.
        await PaymentsRepository(env.client).fetch('resident-1');
        expect(requests, 1);

        amountDue = 350;
        await controller.refresh(force: true);
        expect(requests, 2);
        expect(controller.data?.totalDue, 350);
        expect(env.client.createdChannels, isNotEmpty);
      } finally {
        controller.dispose();
        await bus.dispose();
        await env.client.dispose();
        env.transport.close();
      }
    });

    test('setForeground(true) schedules a single refresh and setActive no-op preserves debounce', () async {
      var requests = 0;
      final env = await _createClient((request) {
        requests++;
        return _jsonResponse(request, {
          'profile': {'name': 'Resident'},
          'invoices': const <Object>[],
        });
      });
      final bus = AdminActionsBus.forTesting(client: env.client);
      final controller = PaymentsController(client: env.client, bus: bus);
      try {
        controller.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(requests, 1);

        controller.setForeground(false);
        controller.setForeground(true);
        // Repeated setActive(true) must not cancel or break the timer.
        controller.setActive(true);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(requests, 2);
      } finally {
        controller.dispose();
        await bus.dispose();
        await env.client.dispose();
        env.transport.close();
      }
    });

    test(
      'overlapping controllers get distinct channel names and safe dispose',
      () async {
        final env = await _createClient(
          (request) => _jsonResponse(request, {
            'profile': {'name': 'Resident'},
            'invoices': const <Object>[],
          }),
          throwOnRemove: true,
        );
        final bus = AdminActionsBus.forTesting(client: env.client);
        final first = PaymentsController(client: env.client, bus: bus);
        final second = PaymentsController(client: env.client, bus: bus);
        try {
          first.start();
          second.start();
          await Future<void>.delayed(const Duration(milliseconds: 20));

          final paymentChannels = env.client.createdChannels
              .where((c) => c.name.startsWith('student_payments_'))
              .toList();
          expect(paymentChannels, hasLength(2));
          expect(paymentChannels[0].name, isNot(paymentChannels[1].name));

          // Disposal catches async removeChannel rejections without throwing.
          first.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(
            env.client.removedChannels.where(
              (c) => c.name.startsWith('student_payments_'),
            ),
            hasLength(1),
          );
        } finally {
          second.dispose();
          await bus.dispose();
          await env.client.dispose();
          env.transport.close();
        }
      },
    );

    test('mid-flight session switch schedules new user fetch across late success and late 503 failure', () async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      var fetchCount = 0;
      var failFirst = false;

      final env = await _createClient((request) async {
        fetchCount++;
        if (fetchCount == 1) {
          await firstGate.future;
          if (failFirst) {
            return _jsonResponse(request, {
              'code': '503',
              'message': 'unavailable',
            }, status: 503);
          }
          return _jsonResponse(request, {
            'profile': {'name': 'Resident One'},
            'invoices': [
              {'id': 'inv-1', 'amount_due': 100},
            ],
          });
        }
        if (fetchCount == 2) {
          return _jsonResponse(request, {
            'profile': {'name': 'Resident Two'},
            'invoices': [
              {'id': 'inv-2', 'amount_due': 200},
            ],
          });
        }
        if (fetchCount == 3) {
          await secondGate.future;
          if (failFirst) {
            return _jsonResponse(request, {
              'code': '503',
              'message': 'unavailable',
            }, status: 503);
          }
        }
        return _jsonResponse(request, {
          'profile': {'name': 'Resident Three'},
          'invoices': [
            {'id': 'inv-3', 'amount_due': 300},
          ],
        });
      }, userId: 'resident-1');
      final bus = AdminActionsBus.forTesting(client: env.client);
      final controller = PaymentsController(client: env.client, bus: bus);
      try {
        // 1) Switch resident-1 -> resident-2 while resident-1 is in flight and resolves late.
        controller.start();
        await Future<void>.delayed(Duration.zero);
        await env.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'token-resident-2',
            'token_type': 'bearer',
            'user': {'id': 'resident-2'},
          }),
        );
        final refresh2 = controller.refresh();
        firstGate.complete();
        await refresh2;

        expect(controller.loadState.hasLoaded, isTrue);
        expect(controller.loadState.error, isNull);
        expect(controller.data?.totalDue, 200);

        // 2) Switch resident-2 -> resident-3 while resident-2's forced refresh fails 503 late.
        failFirst = true;
        final inFlight2 = controller.refresh(force: true);
        await Future<void>.delayed(Duration.zero);
        await env.client.auth.setInitialSession(
          jsonEncode({
            'access_token': 'token-resident-3',
            'token_type': 'bearer',
            'user': {'id': 'resident-3'},
          }),
        );
        final refresh3 = controller.refresh();
        secondGate.complete();
        await Future.wait([inFlight2, refresh3]);

        expect(controller.loadState.hasLoaded, isTrue);
        expect(controller.loadState.error, isNull);
        expect(controller.data?.totalDue, 300);
      } finally {
        if (!firstGate.isCompleted) firstGate.complete();
        if (!secondGate.isCompleted) secondGate.complete();
        controller.dispose();
        await bus.dispose();
        await env.client.dispose();
        env.transport.close();
      }
    });

    test(
      'mid-flight sign-out error does not overwrite AppSessionExpiredException',
      () async {
        final fetchGate = Completer<void>();
        final env = await _createClient((request) async {
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            await fetchGate.future;
            return _jsonResponse(request, {
              'code': '503',
              'message': 'unavailable',
            }, status: 503);
          }
          return _jsonResponse(request, <String, Object?>{});
        }, userId: 'resident-1');
        final bus = AdminActionsBus.forTesting(client: env.client);
        final controller = PaymentsController(client: env.client, bus: bus);
        try {
          controller.start();
          await Future<void>.delayed(Duration.zero);
          await env.client.auth.signOut(scope: SignOutScope.local);
          await controller.refresh();
          expect(controller.loadState.error, isA<AppSessionExpiredException>());

          fetchGate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(controller.loadState.error, isA<AppSessionExpiredException>());
          expect(controller.data, isNull);
        } finally {
          if (!fetchGate.isCompleted) fetchGate.complete();
          controller.dispose();
          await bus.dispose();
          await env.client.dispose();
          env.transport.close();
        }
      },
    );
  });
}
