import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Session session(String id, String sessionId, {int exp = 100}) {
    String encode(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value)));
    return Session(
      accessToken:
          '${encode({'alg': 'HS256'})}.'
          '${encode({'iss': 'https://test.supabase.co/auth/v1', 'sub': id, 'session_id': sessionId, 'exp': exp})}.AA',
      tokenType: 'bearer',
      user: User(
        id: id,
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
      ),
    );
  }

  test(
    'a saved read survives a restart and a token refresh for its session',
    () async {
      final original = StudentReadCache.scopeFor(session('resident', 'first'))!;
      final refreshed = StudentReadCache.scopeFor(
        session('resident', 'first', exp: 200),
      );
      final newSignIn = StudentReadCache.scopeFor(
        session('resident', 'second'),
      )!;
      final otherResident = StudentReadCache.scopeFor(
        session('other', 'first'),
      )!;
      expect(refreshed, original);
      final cache = StudentReadCache();
      await cache.write(original, 'room', 'Room 10');

      final restarted = StudentReadCache();
      Future<String?> read(String scope) =>
          restarted.read(scope, 'room', (json) => json as String);
      expect(await read(original), 'Room 10');
      expect(await read(newSignIn), isNull);
      expect(await read(otherResident), isNull);
    },
  );

  test(
    'clearing a session waits for writes and preserves newer scopes',
    () async {
      final cache = StudentReadCache();
      final pending = cache.write('first', 'tickets', ['ticket']);
      final clear = cache.clearScope('first');
      final newer = cache.write('second', 'tickets', ['new']);
      await Future.wait([pending, clear, newer]);

      expect(await cache.read('first', 'tickets', (json) => json), isNull);
      expect(await cache.read('second', 'tickets', (json) => json), ['new']);
      await cache.clearScope('second');
      expect(await cache.read('second', 'tickets', (json) => json), isNull);
    },
  );

  test(
    'age, size, and malformed payloads limit what a screen can restore',
    () async {
      var now = DateTime.utc(2026, 11, 6);
      final cache = StudentReadCache(clock: () => now);
      await cache.write('first', 'room', 'Room 10');
      await cache.write('first', 'room', 'x' * (64 * 1024));
      expect(
        await cache.read('first', 'room', (json) => json as String),
        'Room 10',
      );
      expect(await cache.read('first', 'room', (json) => json as int), isNull);

      now = now.add(const Duration(hours: 24));
      expect(
        await cache.read(
          'first',
          'room',
          (json) => json,
          maxAge: const Duration(hours: 24),
        ),
        isNull,
      );
      expect(await cache.read('first', 'room', (json) => json), 'Room 10');
      now = now.add(const Duration(days: 6));
      expect(await cache.read('first', 'room', (json) => json), isNull);
    },
  );

  test('Android storage uses an isolated namespace', () {
    expect(
      StudentReadCache.defaultStorage.aOptions.storageNamespace,
      'student_read_cache',
    );
  });

  test('scopeFor rejects empty iss, sub, or session_id claims', () {
    Session jwtSession({
      required String userId,
      String? iss,
      String? sub,
      Object? sessionId,
    }) {
      String encode(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value)));
      return Session(
        accessToken:
            '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': ?iss, 'sub': ?sub, 'session_id': ?sessionId, 'exp': 100})}.AA',
        tokenType: 'bearer',
        user: User(
          id: userId,
          appMetadata: {},
          userMetadata: {},
          aud: 'authenticated',
          createdAt: '',
        ),
      );
    }

    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: '',
          sub: 'resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: '',
          iss: 'https://test.supabase.co/auth/v1',
          sub: '',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: '   ',
          sub: 'resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: null,
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: '',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: '   ',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'resident',
          sessionId: 123,
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        jwtSession(
          userId: 'resident',
          iss: 'https://test.supabase.co/auth/v1',
          sub: 'other-resident',
          sessionId: 's1',
        ),
      ),
      isNull,
    );
    expect(
      StudentReadCache.scopeFor(
        Session(
          accessToken: 'not-a-jwt',
          tokenType: 'bearer',
          user: const User(
            id: 'resident',
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '',
          ),
        ),
      ),
      isNull,
    );
  });

  test(
    'remove deletes corrupt entries while preserving other scopes',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'hostel_admin-resident-read-v1-room': '{corrupt-json',
      });
      final cache = StudentReadCache();
      await cache.remove('first', 'room');
      expect(
        await StudentReadCache.defaultStorage.read(
          key: 'hostel_admin-resident-read-v1-room',
        ),
        isNull,
      );

      await cache.write('second', 'room', 'Room 20');
      await cache.remove('first', 'room');
      expect(await cache.read('second', 'room', (json) => json), 'Room 20');
    },
  );

  test(
    'write timeout unwedges slot and serializes concurrent reads cleanly',
    () async {
      final storage = _FakeSecureStorage();
      final hangGate = Completer<void>();
      storage.writeBlocker = hangGate;
      final cache = StudentReadCache(
        storage: storage,
        storageTimeout: const Duration(milliseconds: 30),
      );

      final hungWrite = cache.write('first', 'room', 'Stalled');
      // Read during hung write times out safely without crashing.
      expect(await cache.read('first', 'room', (json) => json), isNull);
      await hungWrite;

      // Subsequent writes/reads succeed once timeout unwedged the slot.
      storage.writeBlocker = null;
      await cache.write('first', 'room', 'Room A');
      final readA = cache.read('first', 'room', (json) => json);
      final writeB = cache.write('first', 'room', 'Room B');
      expect(await readA, 'Room A');
      await writeB;
      expect(await cache.read('first', 'room', (json) => json), 'Room B');

      hangGate.complete();
    },
  );

  test('async readLimit timeout returns null, reports telemetry, and leaves slot unwedged', () async {
    final previousTelemetry = appErrorTelemetry;
    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    addTearDown(() => appErrorTelemetry = previousTelemetry);

    final storage = _FakeSecureStorage();
    final readGate = Completer<void>();
    storage.readBlocker = readGate;
    final cache = StudentReadCache(
      storage: storage,
      storageTimeout: const Duration(milliseconds: 25),
    );

    expect(await cache.read('first', 'room', (json) => json), isNull);
    expect(diagnostics.map((d) => d.source), ['Saved resident data read']);
    expect(diagnostics.single.errorType, TimeoutException);

    readGate.complete();
    storage.readBlocker = null;
    await cache.write('first', 'room', 'Room 204');
    expect(await cache.read('first', 'room', (json) => json), 'Room 204');
  });
}

class _FakeSecureStorage extends FlutterSecureStorage {
  final Map<String, String> data = {};
  Completer<void>? writeBlocker;
  Completer<void>? readBlocker;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (readGateOrNull case final blocker?) await blocker.future;
    return data[key];
  }

  Completer<void>? get readGateOrNull => readBlocker;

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
    if (writeBlocker != null) await writeBlocker!.future;
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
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
  }) async => data.remove(key);
}
