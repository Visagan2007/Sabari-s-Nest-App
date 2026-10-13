import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/secure_auth_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'migrates an existing session and removes plaintext after success',
    () async {
      final secure = _MemoryStorage();
      final legacy = _MemoryStorage()..value = 'fixture-session';
      final storage = SecureAuthStorage(
        sessionKey: 'fixture',
        secureStorage: secure,
        legacyStorage: legacy,
      );
      await storage.initialize();
      expect(await storage.accessToken(), 'fixture-session');
      expect(legacy.value, isNull);
      expect(await storage.hasAccessToken(), isTrue);
    },
  );

  test('failed encrypted migration preserves the session for retry', () async {
    final secure = _MemoryStorage()..failWrites = true;
    final legacy = _MemoryStorage()..value = 'fixture-session';
    final storage = SecureAuthStorage(
      sessionKey: 'fixture',
      secureStorage: secure,
      legacyStorage: legacy,
    );
    await expectLater(storage.initialize(), throwsStateError);
    expect(legacy.value, 'fixture-session');
    secure.failWrites = false;
    await storage.initialize();
    expect(legacy.value, isNull);
    expect(await storage.accessToken(), 'fixture-session');
  });

  test('existing encrypted session wins over stale plaintext', () async {
    final secure = _MemoryStorage()..value = 'current-fixture';
    final legacy = _MemoryStorage()..value = 'stale-fixture';
    final storage = SecureAuthStorage(
      sessionKey: 'fixture',
      secureStorage: secure,
      legacyStorage: legacy,
    );
    await storage.initialize();
    expect(await storage.accessToken(), 'current-fixture');
    expect(legacy.value, isNull);
  });

  test(
    'logout waits for an earlier persist so it cannot resurrect a session',
    () async {
      final secure = _MemoryStorage()..writeGate = Completer<void>();
      final storage = SecureAuthStorage(
        sessionKey: 'fixture',
        secureStorage: secure,
        legacyStorage: _MemoryStorage(),
      );
      await storage.initialize();
      final persist = storage.persistSession('fixture-session');
      final logout = storage.removePersistedSession();
      await Future<void>.delayed(Duration.zero);
      secure.writeGate!.complete();
      await Future.wait([persist, logout]);
      expect(await storage.hasAccessToken(), isFalse);
      expect(secure.value, isNot('fixture-session'));
    },
  );
  test(
    'a failed plaintext cleanup cannot resurrect a logged-out session',
    () async {
      final secure = _MemoryStorage()..value = 'current-fixture';
      final legacy = _MemoryStorage();
      SecureAuthStorage storage() => SecureAuthStorage(
        sessionKey: 'fixture',
        secureStorage: secure,
        legacyStorage: legacy,
      );
      final first = storage();
      await first.initialize();
      legacy
        ..value = 'stale-fixture'
        ..failDeletes = true;
      await expectLater(first.removePersistedSession(), throwsStateError);
      expect(await first.hasAccessToken(), isFalse);
      legacy.failDeletes = false;
      final restarted = storage();
      await restarted.initialize();
      expect(await restarted.hasAccessToken(), isFalse);
      expect(legacy.value, isNull);
    },
  );
}

class _MemoryStorage extends LocalStorage {
  String? value;
  bool failWrites = false;
  bool failDeletes = false;
  Completer<void>? writeGate;

  @override
  Future<void> initialize() async {}
  @override
  Future<String?> accessToken() async => value;
  @override
  Future<bool> hasAccessToken() async => value != null;
  @override
  Future<void> persistSession(String persistSessionString) async {
    if (failWrites) throw StateError('Secure storage fixture failure');
    await writeGate?.future;
    value = persistSessionString;
  }

  @override
  Future<void> removePersistedSession() async {
    if (failDeletes) throw StateError('Preferences fixture failure');
    value = null;
  }
}
