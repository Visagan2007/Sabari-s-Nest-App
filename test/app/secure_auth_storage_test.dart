import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/secure_auth_storage.dart';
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
      expect(secure.value, 'hostel_admin:signed_out');
      expect(await storage.accessToken(), isNull);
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

  test(
    'accessToken serializes with concurrent persistSession writes',
    () async {
      final secure = _MemoryStorage()
        ..value = 'initial-session'
        ..readGate = Completer<void>();
      final storage = SecureAuthStorage(
        sessionKey: 'fixture',
        secureStorage: secure,
        legacyStorage: _MemoryStorage(),
      );

      final events = <String>[];
      final readFuture = storage.accessToken().then((value) {
        events.add('read:$value');
        return value;
      });
      final writeFuture = storage.persistSession('updated-session').then((_) {
        events.add('write:${secure.value}');
      });

      await Future<void>.delayed(Duration.zero);
      // Write must wait until the queued accessToken read finishes.
      expect(secure.value, 'initial-session');
      expect(events, isEmpty);

      secure.readGate!.complete();
      final readValue = await readFuture;
      await writeFuture;
      expect(readValue, 'initial-session');
      expect(events, ['read:initial-session', 'write:updated-session']);
    },
  );

  test('empty strings in secure or legacy storage normalize to null', () async {
    final secure = _MemoryStorage()..value = '';
    final legacy = _MemoryStorage()..value = 'migrated-session';
    final storage = SecureAuthStorage(
      sessionKey: 'fixture',
      secureStorage: secure,
      legacyStorage: legacy,
    );

    await storage.initialize();
    expect(await storage.accessToken(), 'migrated-session');
    expect(await storage.hasAccessToken(), isTrue);
    expect(legacy.value, isNull);

    final emptySecure = _MemoryStorage()..value = '';
    final emptyLegacy = _MemoryStorage()..value = '';
    final emptyStorage = SecureAuthStorage(
      sessionKey: 'fixture',
      secureStorage: emptySecure,
      legacyStorage: emptyLegacy,
    );
    await emptyStorage.initialize();
    expect(await emptyStorage.accessToken(), isNull);
    expect(await emptyStorage.hasAccessToken(), isFalse);
    expect(emptySecure.value, '');
    expect(emptyLegacy.value, isNull);
  });
}

class _MemoryStorage extends LocalStorage {
  String? value;
  bool failWrites = false;
  bool failDeletes = false;
  Completer<void>? writeGate;
  Completer<void>? readGate;

  @override
  Future<void> initialize() async {}
  @override
  Future<String?> accessToken() async {
    await readGate?.future;
    return value;
  }

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;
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
