import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/features/notifications/notifications_repository.dart';
import 'package:hostel_admin/features/notifications/notifications_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SpyRealtimeChannel implements RealtimeChannel {
  @override
  RealtimeChannel onPostgresChanges({
    required PostgresChangeEvent event,
    String? schema,
    String? table,
    PostgresChangeFilter? filter,
    List<PostgresChangeFilter>? filters,
    List<String>? select,
    required void Function(PostgresChangePayload payload) callback,
  }) => this;

  @override
  RealtimeChannel subscribe([
    void Function(RealtimeSubscribeStatus status, Object? error)? callback,
    Duration? timeout,
  ]) => this;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingRemoveChannelClient implements SupabaseClient {
  _FailingRemoveChannelClient(this._inner);

  final SupabaseClient _inner;
  int removeCalls = 0;

  @override
  GoTrueClient get auth => _inner.auth;

  @override
  SupabaseQueryBuilder from(String table) => _inner.from(table);

  @override
  RealtimeChannel channel(
    String topic, {
    RealtimeChannelConfig opts = const RealtimeChannelConfig(),
  }) => _SpyRealtimeChannel();

  @override
  Future<String> removeChannel(RealtimeChannel channel) {
    removeCalls++;
    return Future<String>.error(StateError('removeChannel failed'));
  }

  @override
  Future<void> dispose() => _inner.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> _notificationRow(
  String id, {
  String userId = 'user-1',
  String title = 'Rent Invoice Generated',
  String message = 'December 2026 invoice of ₹8,500 is due on Dec 8.',
  bool isRead = false,
  String createdAt = '2026-12-01T09:00:00Z',
}) => {
  'id': id,
  'user_id': userId,
  'title': title,
  'message': message,
  'is_read': isRead,
  'created_at': createdAt,
};

http.Response _response(
  http.Request request,
  Object body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

Future<SupabaseClient> _client(
  MockClient transport, {
  String userId = 'user-1',
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-public-key',
    httpClient: transport,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  await client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'test-session-token',
      'token_type': 'bearer',
      'user': {'id': userId},
    }),
  );
  return client;
}

Future<void> _waitUntil(WidgetTester tester, bool Function() condition) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > const Duration(seconds: 5)) break;
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('NotificationsRepository fetches, counts unread, marks read/all read, and guards malformed or expired state', () async {
    final requests = <http.Request>[];
    var returnMalformed = false;
    late SupabaseClient client;

    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'PATCH') {
        return _response(request, [
          {'id': 'n1'},
        ]);
      }
      if (returnMalformed) {
        return _response(request, {'unexpected': true});
      }
      if (request.url.queryParameters['is_read'] == 'eq.false') {
        return _response(request, [
          {'id': 'n1'},
          {'id': 'n2'},
        ]);
      }
      return _response(request, [
        _notificationRow('n2', title: 'Outpass Approved', isRead: false),
        _notificationRow('n1', title: 'Rent Invoice', isRead: true),
      ]);
    });

    client = await _client(transport);
    try {
      final repo = NotificationsRepository(client);
      final items = await repo.fetchRecent();
      expect(items, hasLength(2));
      expect(items.first.id, 'n2');
      expect(items.first.isRead, isFalse);

      final unread = await repo.fetchUnreadCount();
      expect(unread, 2);

      await repo.markRead('n2');
      await repo.markAllRead();

      final patches = requests.where((r) => r.method == 'PATCH').toList();
      expect(patches, hasLength(2));
      expect(patches[0].url.queryParameters['id'], 'eq.n2');
      expect(patches[1].url.queryParameters['is_read'], 'eq.false');

      returnMalformed = true;
      await expectLater(repo.fetchRecent(), throwsFormatException);

      await client.auth.signOut();
      await expectLater(
        repo.fetchRecent(),
        throwsA(isA<AppSessionExpiredException>()),
      );
    } finally {
      await client.dispose();
      transport.close();
    }
  });

  testWidgets(
    'NotificationsBellButton skips network reads when disabled, loads unread badge on enable, and updates read states in sheet',
    (tester) async {
      final requests = <http.Request>[];
      final notifications = [
        _notificationRow('n1', title: 'Outpass Approved', isRead: false),
        _notificationRow('n2', title: 'Rent Invoice Due', isRead: false),
        _notificationRow('n3', title: 'Ticket Resolved', isRead: true),
      ];

      final transport = MockClient((request) async {
        requests.add(request);
        if (request.method == 'PATCH') {
          final idFilter = request.url.queryParameters['id'];
          if (idFilter != null) {
            final targetId = idFilter.replaceFirst('eq.', '');
            for (final n in notifications) {
              if (n['id'] == targetId) n['is_read'] = true;
            }
          } else {
            for (final n in notifications) {
              n['is_read'] = true;
            }
          }
          return _response(request, [
            {'id': 'ok'},
          ]);
        }
        if (request.url.queryParameters['is_read'] == 'eq.false') {
          return _response(
            request,
            notifications
                .where((n) => n['is_read'] == false)
                .map((n) => {'id': n['id']})
                .toList(),
          );
        }
        return _response(request, notifications);
      });

      late SupabaseClient client;
      await tester.runAsync(() async => client = await _client(transport));
      final enabled = ValueNotifier(false);

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  ValueListenableBuilder<bool>(
                    valueListenable: enabled,
                    builder: (_, isEnabled, _) => NotificationsBellButton(
                      enabled: isEnabled,
                      client: client,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(requests, isEmpty);

        // Enable after startup verification completes.
        enabled.value = true;
        await _waitUntil(tester, () => find.text('2').evaluate().isNotEmpty);

        // Open sheet and mark one read -> count drops to 1.
        await tester.tap(find.byTooltip('Notifications'));
        await tester.pumpAndSettle();
        expect(find.text('Outpass Approved'), findsOneWidget);
        expect(find.text('Mark all read'), findsOneWidget);

        await tester.tap(find.text('Outpass Approved'));
        await _waitUntil(tester, () => find.text('1').evaluate().isNotEmpty);

        // Mark remaining read.
        await tester.tap(find.text('Mark all read'));
        await _waitUntil(
          tester,
          () =>
              find.text('1').evaluate().isEmpty &&
              find.text('2').evaluate().isEmpty,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        enabled.dispose();
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'NotificationsBellButton catches async removeChannel errors cleanly on dispose',
    (tester) async {
      final transport = MockClient(
        (request) async => _response(request, <Object>[]),
      );
      late SupabaseClient inner;
      await tester.runAsync(() async => inner = await _client(transport));
      final spyClient = _FailingRemoveChannelClient(inner);
      final zoneErrors = <Object>[];

      try {
        await runZonedGuarded(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                appBar: AppBar(
                  actions: [
                    NotificationsBellButton(enabled: true, client: spyClient),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }, (error, _) => zoneErrors.add(error));

        expect(spyClient.removeCalls, 1);
        expect(zoneErrors, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.runAsync(() async {
          await inner.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'NotificationsSheet virtualizes long lists without shrinkWrap and fits small high-text-scale viewports',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final rows = List.generate(
        40,
        (i) => _notificationRow(
          'n-$i',
          title: 'Notification #$i',
          message: 'Alert body for notification #$i',
          isRead: i.isOdd,
        ),
      );
      final transport = MockClient((request) async => _response(request, rows));
      late SupabaseClient client;
      await tester.runAsync(() async => client = await _client(transport));

      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: NotificationsSheet(
                repository: NotificationsRepository(client),
              ),
            ),
          ),
        );
        await _waitUntil(
          tester,
          () => find.text('Notification #0').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        final listView = tester.widget<ListView>(find.byType(ListView));
        expect(listView.shrinkWrap, isFalse);
        expect(find.text('Notification #39'), findsNothing);

        await tester.scrollUntilVisible(
          find.text('Notification #39'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Notification #39'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await client.dispose();
          transport.close();
        });
      }
    },
  );
}
