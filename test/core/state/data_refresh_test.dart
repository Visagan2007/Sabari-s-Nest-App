import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/state/refresh_coordinator.dart';
import 'package:hostel_admin/core/state/tab_activity_scope.dart';
import 'package:hostel_admin/student/payments/payments_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AccountWriteGuard.instance.verified = false;
    TimeService.resetForTesting();
    addTearDown(() {
      AccountWriteGuard.instance.verified = false;
      TimeService.resetForTesting();
    });
  });
  testWidgets('hidden realtime bursts refresh once when the tab is shown', (
    tester,
  ) async {
    var reads = 0;
    final coordinator = RefreshCoordinator(() async => reads++);
    addTearDown(coordinator.dispose);
    coordinator.setActive(false);
    for (var i = 0; i < 12; i++) {
      coordinator.schedule();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 0);
    coordinator.setActive(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
  });

  testWidgets('explicit refresh remains immediate in a hidden tab', (
    tester,
  ) async {
    var reads = 0;
    final coordinator = RefreshCoordinator(() async => reads++);
    addTearDown(coordinator.dispose);
    coordinator.setActive(false);
    coordinator.schedule();
    await coordinator.refresh();
    expect(reads, 1);
    coordinator.setActive(true);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
  });

  testWidgets('background invalidation during a read waits until visible', (
    tester,
  ) async {
    var reads = 0;
    final pending = Completer<void>();
    final coordinator = RefreshCoordinator(() {
      reads++;
      return reads == 1 ? pending.future : Future<void>.value();
    });
    addTearDown(coordinator.dispose);
    final first = coordinator.refresh();
    coordinator.setActive(false);
    coordinator.schedule();
    pending.complete();
    await first;
    expect(reads, 1);
    coordinator.setActive(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 2);
  });

  testWidgets('bound coordinators follow scope and foreground state', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var reads = 0;
    final coordinator = RefreshCoordinator(() async => reads++);
    addTearDown(coordinator.dispose);
    Future<void> mount(bool active) => tester.pumpWidget(
      TabActivityScope(
        active: active,
        child: _RefreshProbe(coordinator: coordinator),
      ),
    );
    await mount(false);
    coordinator.schedule();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 0);
    await mount(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    coordinator.schedule();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 2);
  });

  testWidgets('automatic refresh waits offline and runs once on reconnect', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final changes = StreamController<List<ConnectivityResult>>(sync: true);
    final connectivity = AppConnectivity(
      check: () async => [ConnectivityResult.none],
      changes: changes.stream,
    )..start();
    var reads = 0;
    final coordinator = RefreshCoordinator(() async => reads++);
    addTearDown(() async {
      coordinator.dispose();
      connectivity.dispose();
      await changes.close();
    });
    await tester.pumpWidget(
      AppConnectivityScope(
        connectivity: connectivity,
        child: _RefreshProbe(coordinator: coordinator),
      ),
    );
    await tester.pump();
    coordinator.schedule();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 0);

    changes.add([ConnectivityResult.mobile]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(reads, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
  });

  testWidgets('events during a fast read retain their quiet-period debounce', (
    tester,
  ) async {
    var reads = 0;
    final pending = Completer<void>();
    final coordinator = RefreshCoordinator(() {
      reads++;
      return reads == 1 ? pending.future : Future<void>.value();
    });
    addTearDown(coordinator.dispose);
    final first = coordinator.refresh();
    coordinator.schedule();
    pending.complete();
    await first;
    expect(reads, 1);
    await tester.pump(const Duration(milliseconds: 299));
    expect(reads, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reads, 2);
  });

  Future<void> setUser(SupabaseClient client, String userId) async {
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'session-$userId',
        'token_type': 'bearer',
        'user': {'id': userId},
      }),
    );
  }

  Map<String, Object?> summary(num amount) => {
    'invoices': [
      {'id': 'old-unpaid', 'amount_due': amount, 'amount_paid': 25},
      {'id': 'new-unpaid', 'amount_due': 100, 'amount_paid': 0},
    ],
    'profile': {'name': 'Resident'},
  };

  http.Response response(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
    request: http.Request(
      'POST',
      Uri.parse(
        'https://example.supabase.co/rest/v1/rpc/get_my_payment_summary',
      ),
    ),
  );

  test(
    'Home and Payments share one request and all outstanding invoices',
    () async {
      var reads = 0;
      final pending = Completer<http.Response>();
      final transport = MockClient((_) {
        reads++;
        return reads == 1
            ? pending.future
            : Future.value(response(summary(200)));
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      try {
        await setUser(client, 'resident-1');
        final home = PaymentsRepository(client);
        final payments = PaymentsRepository(client);
        final first = home.fetch('resident-1');
        final second = payments.fetch('resident-1');
        expect(identical(first, second), isTrue);
        pending.complete(response(summary(100)));
        expect((await first).totalDue, 175);
        expect((await second).totalDue, 175);
        expect((await payments.fetch('resident-1')).totalDue, 175);
        expect(reads, 1);
        home.invalidate('resident-1');
        expect((await payments.fetch('resident-1')).totalDue, 275);
        expect(reads, 2);
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );

  test(
    'an invalidated in-flight result cannot refill the shared cache',
    () async {
      var reads = 0;
      final pending = Completer<http.Response>();
      final transport = MockClient((_) {
        reads++;
        return reads == 1
            ? pending.future
            : Future.value(response(summary(200)));
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      try {
        await setUser(client, 'resident-1');
        final repository = PaymentsRepository(client);
        final old = repository.fetch('resident-1');
        repository.invalidate('resident-1');
        pending.complete(response(summary(100)));
        expect((await old).totalDue, 175);
        expect((await repository.fetch('resident-1')).totalDue, 275);
        expect(reads, 2);
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );

  test('replayed auth events and token rotation preserve only the current sign-in', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const userId = 'resident-1';
    var sessionId = 0;
    var tokenVersion = 0;
    var reads = 0;
    final firstRead = Completer<http.Response>();
    final oldRead = Completer<http.Response>();
    String encode(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value)));
    Map<String, Object?> session() => {
      'access_token':
          '${encode({'alg': 'HS256'})}.'
          '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': 'session-$sessionId', 'iat': ++tokenVersion, 'exp': 4102444800})}.AA',
      'refresh_token': 'refresh-$sessionId',
      'token_type': 'bearer',
      'user': {'id': userId},
    };
    final transport = MockClient((request) async {
      if (request.url.path.endsWith('/logout')) return http.Response('', 204);
      if (request.url.path.endsWith('/token')) {
        if (request.url.queryParameters['grant_type'] == 'password') {
          sessionId++;
        }
        return response(session());
      }
      reads++;
      return switch (reads) {
        1 => firstRead.future,
        2 => oldRead.future,
        _ => response(summary(200)),
      };
    });
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-public-key',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    Future<void> signIn() => client.auth.signInWithPassword(
      email: 'resident@example.com',
      password: 'test-password',
    );
    try {
      await signIn();
      await client.auth.signOut();
      await signIn();
      final repository = PaymentsRepository(client);
      final first = repository.fetch(userId);
      await client.auth.refreshSession();
      expect(repository.fetch(userId), same(first));
      firstRead.complete(response(summary(100)));
      expect((await first).totalDue, 175);
      expect((await repository.fetch(userId)).totalDue, 175);
      expect(reads, 1);

      final old = repository.fetch(userId, force: true);
      final assertion = expectLater(
        old,
        throwsA(isA<AppSessionExpiredException>()),
      );
      await signIn();
      expect(await repository.readCached(userId), isNull);
      final latest = repository.fetch(userId);
      expect(latest, isNot(same(old)));
      oldRead.complete(response(summary(100)));
      await assertion;
      expect((await latest).totalDue, 275);
      expect(reads, 3);
    } finally {
      if (!firstRead.isCompleted) firstRead.complete(response(summary(100)));
      if (!oldRead.isCompleted) oldRead.complete(response(summary(100)));
      await client.dispose();
      transport.close();
    }
  });

  test(
    'an account switch rejects old results and clears cached balances',
    () async {
      var reads = 0;
      final pending = Completer<http.Response>();
      final transport = MockClient((_) {
        reads++;
        return reads == 1
            ? pending.future
            : Future.value(response(summary(200)));
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      try {
        await setUser(client, 'resident-1');
        final repository = PaymentsRepository(client);
        final old = repository.fetch('resident-1');
        await setUser(client, 'resident-2');
        final assertion = expectLater(
          old,
          throwsA(isA<AppSessionExpiredException>()),
        );
        pending.complete(response(summary(100)));
        await assertion;
        expect((await repository.fetch('resident-2')).totalDue, 275);
        await expectLater(
          repository.fetch('resident-1'),
          throwsA(isA<AppSessionExpiredException>()),
        );
        await setUser(client, 'resident-1');
        await repository.fetch('resident-1');
        expect(reads, 3);
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );
  test(
    'reconciliation after invalidation does not join an older read',
    () async {
      var reads = 0;
      final pending = Completer<http.Response>();
      final transport = MockClient((_) {
        reads++;
        return reads == 1
            ? pending.future
            : Future.value(response(summary(200)));
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-public-key',
        httpClient: transport,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      try {
        await setUser(client, 'resident-1');
        final home = PaymentsRepository(client);
        final old = home.fetch('resident-1');
        home.invalidate('resident-1');
        final reconciled = PaymentsRepository(client).fetch('resident-1');
        expect(identical(old, reconciled), isFalse);
        expect((await reconciled).totalDue, 275);
        pending.complete(response(summary(100)));
        expect((await old).totalDue, 175);
        expect((await home.fetch('resident-1')).totalDue, 275);
        expect(reads, 2);
      } finally {
        await client.dispose();
        transport.close();
      }
    },
  );
}

class _RefreshProbe extends StatefulWidget {
  const _RefreshProbe({required this.coordinator});

  final RefreshCoordinator coordinator;

  @override
  State<_RefreshProbe> createState() => _RefreshProbeState();
}

class _RefreshProbeState extends State<_RefreshProbe> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.coordinator.bindTo(context);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
