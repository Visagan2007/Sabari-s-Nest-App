import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/auth_session_state.dart';
import 'package:hostel_admin/auth/password_recovery_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> _sessionPayload(String userId) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value)));
  final token =
      '${encode({'alg': 'HS256'})}.'
      '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'exp': 4102444800})}.AA';
  return {
    'access_token': token,
    'refresh_token': 'test-refresh-token',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {'id': userId, 'email': '$userId@example.com'},
  };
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

Future<SupabaseClient> _client(MockClient transport, {String? userId}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-public-key',
    httpClient: transport,
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
  );
  if (userId != null) {
    await client.auth.setInitialSession(jsonEncode(_sessionPayload(userId)));
  }
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'AuthSessionState tracks and clears passwordRecovery lifecycle',
    () async {
      final controller = StreamController<AuthState>.broadcast();
      final state = AuthSessionState(
        changes: controller.stream,
        initialSession: null,
      );
      try {
        expect(state.isPasswordRecovery, isFalse);

        final fakeSession = Session.fromJson(_sessionPayload('res-1'));
        controller.add(
          AuthState(AuthChangeEvent.passwordRecovery, fakeSession),
        );
        await Future<void>.delayed(Duration.zero);
        expect(state.isPasswordRecovery, isTrue);

        controller.add(AuthState(AuthChangeEvent.userUpdated, fakeSession));
        await Future<void>.delayed(Duration.zero);
        expect(state.isPasswordRecovery, isFalse);

        controller.add(
          AuthState(AuthChangeEvent.passwordRecovery, fakeSession),
        );
        await Future<void>.delayed(Duration.zero);
        expect(state.isPasswordRecovery, isTrue);

        state.clearPasswordRecovery();
        expect(state.isPasswordRecovery, isFalse);

        controller.add(
          AuthState(AuthChangeEvent.passwordRecovery, fakeSession),
        );
        await Future<void>.delayed(Duration.zero);
        expect(state.isPasswordRecovery, isTrue);

        controller.add(const AuthState(AuthChangeEvent.signedOut, null));
        await Future<void>.delayed(Duration.zero);
        expect(state.isPasswordRecovery, isFalse);
      } finally {
        state.dispose();
        await controller.close();
      }
    },
  );

  testWidgets(
    'showForgotPasswordSheet validates email, sends reset code, and verifies recovery OTP',
    (tester) async {
      final recoverBodies = <Map<String, dynamic>>[];
      final verifyBodies = <Map<String, dynamic>>[];

      final transport = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/recover')) {
          recoverBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse(request, <String, dynamic>{});
        }
        if (path.endsWith('/verify')) {
          verifyBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse(request, _sessionPayload('res-1'));
        }
        return _jsonResponse(request, <String, dynamic>{});
      });

      late SupabaseClient client;
      await tester.runAsync(() async => client = await _client(transport));
      bool? sheetResult;

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    sheetResult = await showForgotPasswordSheet(
                      context,
                      client: client,
                    );
                  },
                  child: const Text('Forgot password?'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Forgot password?'));
        await tester.pumpAndSettle();

        // Invalid email blocks request.
        await tester.enterText(find.byType(TextFormField).first, 'bad-email');
        await tester.tap(find.text('Send Reset Code'));
        await tester.pumpAndSettle();
        expect(recoverBodies, isEmpty);
        expect(find.textContaining('valid email'), findsOneWidget);

        // Valid email sends POST /recover and switches to OTP entry.
        await tester.enterText(
          find.byType(TextFormField).first,
          'resident@example.com',
        );
        await tester.tap(find.text('Send Reset Code'));
        await tester.pumpAndSettle();

        expect(recoverBodies, hasLength(1));
        expect(recoverBodies.single['email'], 'resident@example.com');
        expect(find.text('Verify Code'), findsOneWidget);

        // Empty OTP blocks verify request.
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();
        expect(verifyBodies, isEmpty);

        // Entering recovery code submits POST /verify and closes sheet cleanly.
        await tester.enterText(find.byType(TextFormField).first, '123456');
        await tester.tap(find.text('Verify Code'));
        await tester.pumpAndSettle();

        expect(verifyBodies, hasLength(1));
        expect(verifyBodies.single['email'], 'resident@example.com');
        expect(verifyBodies.single['token'], '123456');
        expect(verifyBodies.single['type'], 'recovery');
        expect(sheetResult, isTrue);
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

  testWidgets(
    'ResetPasswordScreen validates strength, matches confirmation, updates password, and supports sign out',
    (tester) async {
      final userUpdates = <Map<String, dynamic>>[];
      final transport = MockClient((request) async {
        if (request.method == 'PUT' && request.url.path.endsWith('/user')) {
          userUpdates.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _jsonResponse(request, {
            'id': 'res-1',
            'email': 'res-1@example.com',
          });
        }
        return _jsonResponse(request, <String, dynamic>{});
      });

      late SupabaseClient client;
      await tester.runAsync(
        () async => client = await _client(transport, userId: 'res-1'),
      );
      var completed = false;
      var signedOut = false;

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ResetPasswordScreen(
              client: client,
              onComplete: () => completed = true,
              onSignOut: () async => signedOut = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Short password rejected.
        await tester.enterText(find.byType(TextFormField).at(0), '12345');
        await tester.enterText(find.byType(TextFormField).at(1), '12345');
        await tester.tap(find.text('Update Password'));
        await tester.pumpAndSettle();
        expect(userUpdates, isEmpty);
        expect(
          find.text('Password must be at least 6 characters.'),
          findsOneWidget,
        );

        // Mismatch rejected.
        await tester.enterText(find.byType(TextFormField).at(0), 'secret123');
        await tester.enterText(find.byType(TextFormField).at(1), 'different');
        await tester.tap(find.text('Update Password'));
        await tester.pumpAndSettle();
        expect(userUpdates, isEmpty);
        expect(find.textContaining('match'), findsOneWidget);

        // Valid matching passwords submit PUT /user and invoke onComplete.
        await tester.enterText(find.byType(TextFormField).at(0), 'secret123');
        await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
        await tester.tap(find.text('Update Password'));
        await tester.pumpAndSettle();
        expect(userUpdates, hasLength(1));
        expect(userUpdates.single['password'], 'secret123');
        expect(completed, isTrue);

        await tester.tap(find.text('Back to Sign In'));
        await tester.pumpAndSettle();
        expect(signedOut, isTrue);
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
