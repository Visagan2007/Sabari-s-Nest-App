import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/account_write_guard.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'unverified accounts can read and reauthenticate before writing',
    () async {
      final project = Uri.parse('https://example.supabase.co');
      final requests = <String>[];
      final guard = AccountWriteGuard();
      final client = guard.wrap(
        project,
        inner: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          return http.Response('', 200);
        }),
      );
      addTearDown(client.close);

      await client.get(project.resolve('/rest/v1/profiles'));
      await client.post(project.resolve('/rest/v1/rpc/get_my_payment_summary'));
      await client.post(project.resolve('/rest/v1/rpc/get_my_roommates'));
      await client.post(project.resolve('/auth/v1/token'));
      await client.post(project.resolve('/auth/v1/logout'));
      final denied = isA<AccountVerificationRequiredException>().having(
        (error) => AppFailure.from(error).message,
        'message',
        'Reconnect to verify your account before making changes.',
      );
      await expectLater(
        client.post(project.resolve('/rest/v1/tickets')),
        throwsA(denied),
      );
      await expectLater(
        client.post(project.resolve('/storage/v1/object/avatars/test.jpg')),
        throwsA(denied),
      );
      expect(requests, [
        'GET /rest/v1/profiles',
        'POST /rest/v1/rpc/get_my_payment_summary',
        'POST /rest/v1/rpc/get_my_roommates',
        'POST /auth/v1/token',
        'POST /auth/v1/logout',
      ]);

      guard.verified = true;
      await client.post(project.resolve('/rest/v1/tickets'));
      expect(requests.last, 'POST /rest/v1/tickets');
    },
  );

  test('unverified accounts allow read methods regardless of case and block PATCH/PUT/DELETE', () async {
    final project = Uri.parse('https://example.supabase.co');
    final requests = <String>[];
    final guard = AccountWriteGuard();
    final client = guard.wrap(
      project,
      inner: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        return http.Response('', 200);
      }),
    );
    addTearDown(client.close);

    for (final method in ['get', 'head', 'options', 'HEAD', 'OPTIONS']) {
      await client.send(
        http.Request(method, project.resolve('/rest/v1/profiles')),
      );
    }
    await client.send(
      http.Request(
        'post',
        project.resolve('/rest/v1/rpc/get_my_payment_summary'),
      ),
    );
    await client.send(http.Request('post', project.resolve('/auth/v1/signup')));

    for (final method in ['PATCH', 'PUT', 'DELETE', 'patch', 'put', 'delete']) {
      await expectLater(
        client.send(http.Request(method, project.resolve('/rest/v1/tickets'))),
        throwsA(isA<AccountVerificationRequiredException>()),
        reason: '$method must be blocked while unverified',
      );
    }

    expect(requests, [
      'get /rest/v1/profiles',
      'head /rest/v1/profiles',
      'options /rest/v1/profiles',
      'HEAD /rest/v1/profiles',
      'OPTIONS /rest/v1/profiles',
      'post /rest/v1/rpc/get_my_payment_summary',
      'POST /auth/v1/signup',
    ]);
  });

  test('wrap resets verified and isolates superseded clients', () async {
    final project = Uri.parse('https://example.supabase.co');
    final requests = <String>[];
    final guard = AccountWriteGuard();
    final firstClient = guard.wrap(
      project,
      inner: MockClient((request) async {
        requests.add('first:${request.method}');
        return http.Response('', 200);
      }),
    );
    addTearDown(firstClient.close);

    guard.verified = true;
    await firstClient.post(project.resolve('/rest/v1/tickets'));
    expect(requests, ['first:POST']);

    final secondClient = guard.wrap(
      project,
      inner: MockClient((request) async {
        requests.add('second:${request.method}');
        return http.Response('', 200);
      }),
    );
    addTearDown(secondClient.close);

    expect(guard.verified, isFalse);
    await expectLater(
      secondClient.post(project.resolve('/rest/v1/tickets')),
      throwsA(isA<AccountVerificationRequiredException>()),
    );
    await expectLater(
      firstClient.post(project.resolve('/rest/v1/tickets')),
      throwsA(isA<AccountVerificationRequiredException>()),
    );

    guard.verified = true;
    await secondClient.post(project.resolve('/rest/v1/tickets'));
    await expectLater(
      firstClient.post(project.resolve('/rest/v1/tickets')),
      throwsA(isA<AccountVerificationRequiredException>()),
    );
    expect(requests, ['first:POST', 'second:POST']);
  });

  test(
    'a timed-out signup cannot create an autoconfirm session later',
    () async {
      final project = Uri.parse('https://example.supabase.co');
      final transport = _SignupTransport();
      final client = AccountWriteGuard().wrap(
        project,
        inner: transport,
        authTimeout: const Duration(milliseconds: 100),
      );
      final auth = GoTrueClient(
        url: '$project/auth/v1',
        autoRefreshToken: false,
        httpClient: client,
        asyncStorage: _MemoryGotrueAsyncStorage(),
      );
      addTearDown(auth.dispose);
      addTearDown(client.close);

      final signup = auth.signUp(
        email: 'resident@example.com',
        password: 'password123',
      );
      await expectLater(
        signup,
        throwsA(
          isA<AuthRetryableFetchException>().having(
            (error) => AppFailure.from(error).kind,
            'failure kind',
            FailureKind.timeout,
          ),
        ),
      );
      await transport.abortFuture;
      expect(transport.lastPath, '/auth/v1/signup');
      expect(auth.currentSession, isNull);

      // Even if the transport delivers a late autoconfirm session, GoTrue never receives it.
      transport.body.add(_authBody('late-user'));
      await transport.body.close();
      await Future<void>.delayed(Duration.zero);
      expect(auth.currentSession, isNull);
    },
  );

  testWidgets(
    'default wrap caps signup timeout at 15s while keeping 20s for token',
    (tester) async {
      final project = Uri.parse('https://example.supabase.co');
      final signupTransport = _SignupTransport();
      final client = AccountWriteGuard().wrap(project, inner: signupTransport);
      final auth = GoTrueClient(
        url: '$project/auth/v1',
        autoRefreshToken: false,
        httpClient: client,
        asyncStorage: _MemoryGotrueAsyncStorage(),
      );
      addTearDown(auth.dispose);
      addTearDown(client.close);

      Object? signupError;
      unawaited(
        auth
            .signUp(email: 'resident@example.com', password: 'password123')
            .then<void>(
              (_) {},
              onError: (Object error, StackTrace _) => signupError = error,
            ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 14, milliseconds: 999));
      expect(signupError, isNull);
      expect(signupTransport.aborted, isFalse);

      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(signupTransport.aborted, isTrue);
      expect(signupError, isA<AuthRetryableFetchException>());
      expect(AppFailure.from(signupError!).kind, FailureKind.timeout);

      final passwordTransport = _PasswordTransport();
      final tokenClient = AccountWriteGuard().wrap(
        project,
        inner: passwordTransport,
      );
      final tokenAuth = GoTrueClient(
        url: '$project/auth/v1',
        autoRefreshToken: false,
        httpClient: tokenClient,
      );
      addTearDown(tokenAuth.dispose);
      addTearDown(tokenClient.close);

      Object? tokenError;
      unawaited(
        tokenAuth
            .signInWithPassword(email: 'first@example.com', password: 'first')
            .then<void>(
              (_) {},
              onError: (Object error, StackTrace _) => tokenError = error,
            ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 15));
      expect(tokenError, isNull);

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(tokenError, isA<AuthRetryableFetchException>());
      expect(AppFailure.from(tokenError!).kind, FailureKind.timeout);
    },
  );

  testWidgets('default wrap caps logout timeout at 8s and aborts on timeout', (
    tester,
  ) async {
    final project = Uri.parse('https://example.supabase.co');
    final logoutTransport = _SignupTransport();
    final client = AccountWriteGuard().wrap(project, inner: logoutTransport);
    addTearDown(client.close);

    Object? logoutError;
    unawaited(
      client
          .post(project.resolve('/auth/v1/logout'))
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace _) => logoutError = error,
          ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 7, milliseconds: 999));
    expect(logoutError, isNull);
    expect(logoutTransport.aborted, isFalse);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(logoutTransport.lastPath, '/auth/v1/logout');
    expect(logoutTransport.aborted, isTrue);
    expect(logoutError, isA<AccountRequestTimeoutException>());
    expect(AppFailure.from(logoutError!).kind, FailureKind.timeout);
  });

  test('a timed-out password response cannot replace the next session', () async {
    final project = Uri.parse('https://example.supabase.co');
    final transport = _PasswordTransport();
    final client = AccountWriteGuard().wrap(
      project,
      inner: transport,
      authTimeout: const Duration(milliseconds: 100),
    );
    final auth = GoTrueClient(
      url: '$project/auth/v1',
      autoRefreshToken: false,
      httpClient: client,
      asyncStorage: _MemoryGotrueAsyncStorage(),
    );
    addTearDown(auth.dispose);
    addTearDown(client.close);

    final first = auth.signInWithPassword(
      email: 'first@example.com',
      password: 'first',
    );
    await expectLater(
      first,
      throwsA(
        isA<AuthRetryableFetchException>().having(
          (error) => AppFailure.from(error).kind,
          'failure kind',
          FailureKind.timeout,
        ),
      ),
    );
    await transport.firstAbort;
    expect(transport.lastGrantType, 'password');
    expect(auth.currentSession, isNull);

    await auth.signInWithPassword(
      email: 'second@example.com',
      password: 'second',
    );
    expect(auth.currentUser?.id, 'second');

    // The fake transport ignores cancellation and delivers a late body anyway.
    transport.firstBody.add(_authBody('first'));
    await transport.firstBody.close();
    expect(auth.currentUser?.id, 'second');
  });

  test('upstream AbortableRequest.abortTrigger error does not leak an unhandled zone exception', () async {
    final project = Uri.parse('https://example.supabase.co');
    final innerAborted = Completer<void>();
    final responseGate = Completer<void>();
    final client = AccountWriteGuard().wrap(
      project,
      inner: _AbortSpyTransport(
        onAbortTrigger: (trigger) {
          if (trigger != null) {
            unawaited(
              trigger.whenComplete(() {
                if (!innerAborted.isCompleted) innerAborted.complete();
              }),
            );
          }
        },
        responseGate: responseGate.future,
      ),
    );
    addTearDown(() {
      if (!responseGate.isCompleted) responseGate.complete();
      client.close();
    });

    final uncaught = <Object>[];
    await runZonedGuarded(() async {
      final upstreamAbort = Completer<void>();
      upstreamAbort.future.ignore();
      final req = http.AbortableRequest(
        'POST',
        project.resolve('/auth/v1/token?grant_type=password'),
        abortTrigger: upstreamAbort.future,
      );
      final sendFuture = client.send(req);
      await Future<void>.delayed(Duration.zero);
      upstreamAbort.completeError(StateError('upstream abort failed'));
      await innerAborted.future.timeout(const Duration(seconds: 2));
      responseGate.complete();
      final response = await sendFuture;
      await response.stream.drain<void>();
      await Future<void>.delayed(Duration.zero);
    }, (error, _) => uncaught.add(error));

    expect(innerAborted.isCompleted, isTrue);
    expect(uncaught, isEmpty);
  });
}

class _MemoryGotrueAsyncStorage extends GotrueAsyncStorage {
  final _data = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _data[key];

  @override
  Future<void> removeItem({required String key}) async => _data.remove(key);

  @override
  Future<void> setItem({required String key, required String value}) async =>
      _data[key] = value;
}

class _SignupTransport extends http.BaseClient {
  final body = StreamController<List<int>>();
  Future<void>? abortFuture;
  bool aborted = false;
  String? lastPath;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastPath = request.url.path;
    final trigger = (request as http.AbortableRequest).abortTrigger;
    abortFuture = trigger;
    if (trigger != null) {
      unawaited(trigger.whenComplete(() => aborted = true));
    }
    return http.StreamedResponse(body.stream, 200);
  }

  @override
  void close() {
    if (!body.isClosed) unawaited(body.close());
    super.close();
  }
}

class _PasswordTransport extends http.BaseClient {
  final firstBody = StreamController<List<int>>();
  late Future<void> firstAbort;
  var _requests = 0;
  String? lastGrantType;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastGrantType = request.url.queryParameters['grant_type'];
    if (++_requests == 1) {
      firstAbort = (request as http.AbortableRequest).abortTrigger!;
      return http.StreamedResponse(firstBody.stream, 200);
    }
    return http.StreamedResponse(Stream.value(_authBody('second')), 200);
  }

  @override
  void close() {
    if (!firstBody.isClosed) unawaited(firstBody.close());
    super.close();
  }
}

class _AbortSpyTransport extends http.BaseClient {
  _AbortSpyTransport({
    required this.onAbortTrigger,
    required this.responseGate,
  });

  final void Function(Future<void>? trigger) onAbortTrigger;
  final Future<void> responseGate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final trigger = (request as http.AbortableRequest).abortTrigger;
    onAbortTrigger(trigger);
    await responseGate;
    return http.StreamedResponse(Stream.value(_authBody('resident')), 200);
  }
}

List<int> _authBody(String userId) => utf8.encode(
  jsonEncode({
    'access_token': 'test-token-$userId',
    'token_type': 'bearer',
    'refresh_token': 'refresh-token-$userId',
    'user': {'id': userId},
  }),
);
