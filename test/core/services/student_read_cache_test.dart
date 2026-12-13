import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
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
      await cache.clearScope('first');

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
}
