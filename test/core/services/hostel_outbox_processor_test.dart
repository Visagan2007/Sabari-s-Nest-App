import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/hostel_outbox_processor.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values.remove(key);
}

class _InMemoryOutboxBridge implements HostelRustApi {
  final Map<String, Map<String, Map<String, dynamic>>> outbox = {};
  final List<String> ackedOps = [];

  @override
  bool get isNativeAvailable => true;

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<String> ping() async => 'hostel_core:test:0.1.0';

  @override
  Future<dynamic> noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox.putIfAbsent(
      opId,
      () => {
        'op_id': opId,
        'op_type': opType,
        'payload_json': payloadJson,
        'created_at_ms': createdAtMs,
        'attempts': 0,
      },
    );
  }

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {
    final scopeBox = outbox.putIfAbsent(scope, () => {});
    scopeBox[opId] = {
      'op_id': opId,
      'op_type': opType,
      'payload_json': payloadJson,
      'created_at_ms': createdAtMs,
      'attempts': 0,
    };
  }

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async {
    final scopeBox = outbox[scope] ?? const {};
    final items = scopeBox.values.toList()
      ..sort(
        (a, b) =>
            (a['created_at_ms'] as int).compareTo(b['created_at_ms'] as int),
      );
    return jsonEncode(items.take(limit).toList());
  }

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {
    ackedOps.add('$scope:$opId');
    outbox[scope]?.remove(opId);
  }

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    outbox.remove(scope);
  }
}

Future<SupabaseClient> _createClient(
  MockClient transport, {
  String? userId = 'resident-1',
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'sb_publishable_test',
    httpClient: transport,
    postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    realtimeClientOptions: RealtimeClientOptions(
      transport: (_, _) => throw StateError('Realtime disabled in test'),
      disconnectOnEmptyChannelsAfter: Duration.zero,
    ),
  );
  if (userId != null) {
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'test-session-token',
        'token_type': 'bearer',
        'user': {'id': userId},
      }),
    );
  }
  return client;
}

PendingSyncMutation _mutation({
  required String opId,
  required String opType,
  required Object? payload,
  String? rawPayload,
}) => PendingSyncMutation(
  opId: opId,
  opType: opType,
  payloadJson: rawPayload ?? jsonEncode(payload),
  createdAtMs: 1760000000000,
  attempts: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('HostelOutboxProcessor - opMessOptInSet', () {
    test('replays upsert when attending == true and before cutoff', () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        return http.Response('[]', 201, request: request);
      });
      final client = await _createClient(transport, userId: 'resident-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(
        client: client,
        // 15:59 IST on Oct 12 (dinner cutoff is 16:00 IST)
        now: () => DateTime.utc(2026, 10, 12, 15, 59),
      );

      final result = await processor.processMutation(
        _mutation(
          opId: 'mess:2026-10-12:dinner',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-10-12',
            'meal_type': 'dinner',
            'attending': true,
          },
        ),
      );

      expect(result, isTrue);
      expect(requests, hasLength(1));
      final req = requests.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/rest/v1/mess_opt_ins');
      expect(
        req.url.queryParameters['on_conflict'],
        'resident_id,opt_in_date,meal_type',
      );
      expect(
        req.headers['Prefer'] ?? req.headers['prefer'],
        contains('ignore-duplicates'),
      );
      expect(jsonDecode(req.body), {
        'resident_id': 'resident-1',
        'opt_in_date': '2026-10-12',
        'meal_type': 'dinner',
      });
    });

    test('replays delete when attending == false and before cutoff', () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        return http.Response('', 204, request: request);
      });
      final client = await _createClient(transport, userId: 'resident-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(
        client: client,
        // 23:59 IST on Oct 11 (breakfast cutoff is 00:00 Oct 12)
        now: () => DateTime.utc(2026, 10, 11, 23, 59),
      );

      final result = await processor.processMutation(
        _mutation(
          opId: 'mess:2026-10-12:breakfast',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-10-12',
            'meal_type': 'breakfast',
            'attending': false,
          },
        ),
      );

      expect(result, isTrue);
      expect(requests, hasLength(1));
      final req = requests.single;
      expect(req.method, 'DELETE');
      expect(req.url.path, '/rest/v1/mess_opt_ins');
      expect(req.url.queryParameters['resident_id'], 'eq.resident-1');
      expect(req.url.queryParameters['opt_in_date'], 'eq.2026-10-12');
      expect(req.url.queryParameters['meal_type'], 'eq.breakfast');
    });

    test(
      'returns true without hitting Supabase when hasMealCutoffPassed is true',
      () async {
        var httpCalls = 0;
        final transport = MockClient((request) async {
          httpCalls++;
          return http.Response('[]', 200, request: request);
        });
        final client = await _createClient(transport, userId: 'resident-1');
        addTearDown(() async {
          await client.dispose();
          transport.close();
        });

        // Exactly 16:00 IST on Oct 12 -> dinner cutoff passed.
        final processor = HostelOutboxProcessor(
          client: client,
          now: () => DateTime.utc(2026, 10, 12, 16, 0),
        );

        final dinnerResult = await processor.processMutation(
          _mutation(
            opId: 'mess:2026-10-12:dinner',
            opType: HostelOutboxProcessor.opMessOptInSet,
            payload: {
              'resident_id': 'resident-1',
              'opt_in_date': '2026-10-12',
              'meal_type': 'dinner',
              'attending': true,
            },
          ),
        );
        expect(dinnerResult, isTrue);

        // 00:00 IST on Oct 12 -> lunch/breakfast cutoff passed.
        final lunchResult = await processor.processMutation(
          _mutation(
            opId: 'mess:2026-10-12:lunch',
            opType: HostelOutboxProcessor.opMessOptInSet,
            payload: {
              'resident_id': 'resident-1',
              'opt_in_date': '2026-10-12',
              'meal_type': 'lunch',
              'attending': false,
            },
          ),
        );
        expect(lunchResult, isTrue);
        expect(httpCalls, 0);
      },
    );

    test('drops mutation without hitting Supabase when resident_id mismatches active user or signed out', () async {
      var httpCalls = 0;
      final transport = MockClient((request) async {
        httpCalls++;
        return http.Response('[]', 200, request: request);
      });
      final mismatchedClient = await _createClient(
        transport,
        userId: 'resident-2',
      );
      final signedOutClient = await _createClient(transport, userId: null);
      addTearDown(() async {
        await mismatchedClient.dispose();
        await signedOutClient.dispose();
        transport.close();
      });

      final mutation = _mutation(
        opId: 'mess:2026-10-12:dinner',
        opType: HostelOutboxProcessor.opMessOptInSet,
        payload: {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': true,
        },
      );

      final mismatchedProcessor = HostelOutboxProcessor(
        client: mismatchedClient,
        now: () => DateTime.utc(2026, 10, 12, 9, 0),
      );
      expect(await mismatchedProcessor.processMutation(mutation), isTrue);

      final signedOutProcessor = HostelOutboxProcessor(
        client: signedOutClient,
        now: () => DateTime.utc(2026, 10, 12, 9, 0),
      );
      expect(await signedOutProcessor.processMutation(mutation), isTrue);
      expect(httpCalls, 0);
    });

    test('drops malformed mess payloads without hitting Supabase', () async {
      var httpCalls = 0;
      final transport = MockClient((request) async {
        httpCalls++;
        return http.Response('[]', 200, request: request);
      });
      final client = await _createClient(transport, userId: 'resident-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(
        client: client,
        now: () => DateTime.utc(2026, 10, 12, 9, 0),
      );

      final malformedPayloads = <PendingSyncMutation>[
        _mutation(
          opId: 'bad-json',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: null,
          rawPayload: '{not-json',
        ),
        _mutation(
          opId: 'bad-date',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-02-31',
            'meal_type': 'dinner',
            'attending': true,
          },
        ),
        _mutation(
          opId: 'bad-meal',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-10-12',
            'meal_type': 'snacks',
            'attending': true,
          },
        ),
        _mutation(
          opId: 'bad-attending',
          opType: HostelOutboxProcessor.opMessOptInSet,
          payload: {
            'resident_id': 'resident-1',
            'opt_in_date': '2026-10-12',
            'meal_type': 'dinner',
            'attending': 'yes',
          },
        ),
      ];

      for (final item in malformedPayloads) {
        expect(await processor.processMutation(item), isTrue);
      }
      expect(httpCalls, 0);
    });
  });

  group('HostelOutboxProcessor - opGatePassComplete', () {
    test('updates outpasses status=completed only when status IN (approved, Approved)', () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode([
            {'id': '22222222-2222-4222-8222-222222222222'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });
      final client = await _createClient(transport, userId: 'warden-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(client: client);
      final ok = await processor.processMutation(
        _mutation(
          opId: 'gate_complete:22222222-2222-4222-8222-222222222222',
          opType: HostelOutboxProcessor.opGatePassComplete,
          payload: {'pass_id': '22222222-2222-4222-8222-222222222222'},
        ),
      );

      expect(ok, isTrue);
      expect(requests, hasLength(1));
      final req = requests.single;
      expect(req.method, 'PATCH');
      expect(req.url.path, '/rest/v1/outpasses');
      expect(
        req.url.queryParameters['id'],
        'eq.22222222-2222-4222-8222-222222222222',
      );
      expect(req.url.queryParameters['status'], 'in.("approved","Approved")');
      expect(jsonDecode(req.body), {'status': 'completed'});
    });

    test(
      'ignores 0-row already-completed passes cleanly (both 204 and PGRST116)',
      () async {
        var status = 204;
        var body = '';
        final transport = MockClient((request) async {
          return http.Response(
            body,
            status,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        });
        final client = await _createClient(transport, userId: 'warden-1');
        addTearDown(() async {
          await client.dispose();
          transport.close();
        });

        final processor = HostelOutboxProcessor(client: client);
        final mutation = _mutation(
          opId: 'gate_complete:pass-1',
          opType: HostelOutboxProcessor.opGatePassComplete,
          payload: {'pass_id': 'pass-1'},
        );

        expect(await processor.processMutation(mutation), isTrue);

        status = 406;
        body = jsonEncode({
          'code': 'PGRST116',
          'message': 'JSON object requested, multiple (or no) rows returned',
        });
        expect(await processor.processMutation(mutation), isTrue);
      },
    );
  });

  group('HostelOutboxProcessor - Error Classification & Outbox Drain', () {
    for (final testCase in [
      (status: 401, code: '401', label: 'HTTP 401'),
      (status: 403, code: '403', label: 'HTTP 403'),
      (status: 403, code: '42501', label: 'Postgres 42501 RLS'),
      (status: 409, code: '23503', label: 'Postgres 23503 FK violation'),
      (status: 406, code: 'PGRST116', label: 'PostgREST PGRST116'),
    ]) {
      test(
        'treats permanent ${testCase.label} as ack/drop (returns true)',
        () async {
          final transport = MockClient((request) async {
            return http.Response(
              jsonEncode({'code': testCase.code, 'message': 'permanent error'}),
              testCase.status,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          });
          final client = await _createClient(transport, userId: 'resident-1');
          addTearDown(() async {
            await client.dispose();
            transport.close();
          });

          final processor = HostelOutboxProcessor(
            client: client,
            now: () => DateTime.utc(2026, 10, 12, 9, 0),
          );

          final ok = await processor.processMutation(
            _mutation(
              opId: 'mess:2026-10-12:dinner',
              opType: HostelOutboxProcessor.opMessOptInSet,
              payload: {
                'resident_id': 'resident-1',
                'opt_in_date': '2026-10-12',
                'meal_type': 'dinner',
                'attending': true,
              },
            ),
          );
          expect(ok, isTrue);
        },
      );
    }

    test('drops unknown opType without wedging outbox', () async {
      final transport = MockClient(
        (request) async => http.Response('[]', 200, request: request),
      );
      final client = await _createClient(transport, userId: 'resident-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(client: client);
      expect(
        await processor.processMutation(
          _mutation(
            opId: 'unknown-1',
            opType: 'unsupported_op',
            payload: {'x': 1},
          ),
        ),
        isTrue,
      );
    });

    test('treats SocketException, ClientException, TimeoutException, AccountVerificationRequiredException, and 5xx as transient (returns false)', () async {
      late Object nextError;
      final transport = MockClient((request) async {
        if (nextError case final http.Response response) {
          return response;
        }
        throw nextError;
      });
      final client = await _createClient(transport, userId: 'resident-1');
      addTearDown(() async {
        await client.dispose();
        transport.close();
      });

      final processor = HostelOutboxProcessor(
        client: client,
        now: () => DateTime.utc(2026, 10, 12, 9, 0),
      );
      final mutation = _mutation(
        opId: 'mess:2026-10-12:dinner',
        opType: HostelOutboxProcessor.opMessOptInSet,
        payload: {
          'resident_id': 'resident-1',
          'opt_in_date': '2026-10-12',
          'meal_type': 'dinner',
          'attending': true,
        },
      );

      for (final error in <Object>[
        const SocketException('network unreachable'),
        http.ClientException('connection closed'),
        TimeoutException('timed out'),
        const AccountVerificationRequiredException(),
        http.Response(
          jsonEncode({'code': '503', 'message': 'service unavailable'}),
          503,
          headers: {'content-type': 'application/json'},
        ),
        http.Response(
          jsonEncode({'code': '429', 'message': 'rate limited'}),
          429,
          headers: {'content-type': 'application/json'},
        ),
      ]) {
        nextError = error;
        expect(
          await processor.processMutation(mutation),
          isFalse,
          reason: 'Expected transient failure for $error',
        );
      }
    });

    test(
      'OfflineSyncService retains transient failures and acks after recovery',
      () async {
        var online = false;
        final transport = MockClient((request) async {
          if (!online) {
            return http.Response(
              jsonEncode({'code': '503', 'message': 'offline'}),
              503,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return http.Response('[]', 200, request: request);
        });
        final client = await _createClient(transport, userId: 'resident-1');
        final bridge = _InMemoryOutboxBridge();
        final offlineSync = OfflineSyncService(
          bridge: bridge,
          storage: _InMemorySecureStorage(),
          dbPathResolver: () async => '/tmp/outbox_processor_test.db',
        );
        addTearDown(() async {
          offlineSync.resetForTesting();
          await client.dispose();
          transport.close();
        });

        final processor = HostelOutboxProcessor(
          client: client,
          now: () => DateTime.utc(2026, 10, 12, 9, 0),
        );
        offlineSync.configureOutboxSender(processor.processMutation);

        expect(
          await offlineSync.enqueueMutation(
            scope: 'scope-1',
            opId: 'mess:2026-10-12:dinner',
            opType: HostelOutboxProcessor.opMessOptInSet,
            payload: {
              'resident_id': 'resident-1',
              'opt_in_date': '2026-10-12',
              'meal_type': 'dinner',
              'attending': true,
            },
          ),
          isTrue,
        );

        expect(await offlineSync.drainActiveScope(), 0);
        expect(bridge.ackedOps, isEmpty);
        expect(
          bridge.outbox['scope-1']?.containsKey('mess:2026-10-12:dinner'),
          isTrue,
        );

        online = true;
        expect(await offlineSync.drainActiveScope(), 1);
        expect(bridge.ackedOps, ['scope-1:mess:2026-10-12:dinner']);
        expect(bridge.outbox['scope-1'], isEmpty);
      },
    );
  });
}
