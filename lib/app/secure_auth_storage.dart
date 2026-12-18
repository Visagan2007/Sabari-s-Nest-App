import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Migrates native Supabase sessions only after an encrypted write succeeds.
/// Storage failures propagate to the startup retry instead of using plaintext.
class SecureAuthStorage extends LocalStorage {
  SecureAuthStorage({
    required String sessionKey,
    LocalStorage? secureStorage,
    LocalStorage? legacyStorage,
  }) : _secure = secureStorage ?? _PlatformSessionStorage(sessionKey),
       _legacy =
           legacyStorage ??
           SharedPreferencesLocalStorage(persistSessionKey: sessionKey);

  final LocalStorage _secure;
  final LocalStorage _legacy;
  static const _signedOutMarker = 'hostel_admin:signed_out';
  Future<void> _pending = Future<void>.value();

  static String? _normalize(String? value) =>
      value == null || value.isEmpty || value == _signedOutMarker
      ? null
      : value;

  @override
  Future<void> initialize() => _serialize(() async {
    await _secure.initialize();
    await _legacy.initialize();
    final current = await _secure.accessToken();
    if (current != _signedOutMarker && _normalize(current) == null) {
      final existing = _normalize(await _legacy.accessToken());
      if (existing != null) await _secure.persistSession(existing);
    }
    // Remove stale legacy values even when encrypted storage already exists.
    await _legacy.removePersistedSession();
  });

  @override
  Future<String?> accessToken() =>
      _serialize(() async => _normalize(await _secure.accessToken()));

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<void> persistSession(String persistSessionString) =>
      _serialize(() => _secure.persistSession(persistSessionString));

  @override
  Future<void> removePersistedSession() => _serialize(() async {
    Object? failure;
    StackTrace? failureStack;
    try {
      // An encrypted tombstone prevents stale plaintext from being migrated
      // again if preferences removal fails or older preferences reappear.
      await _secure.persistSession(_signedOutMarker);
    } catch (error, stack) {
      failure = error;
      failureStack = stack;
      try {
        await _secure.removePersistedSession();
      } catch (_) {
        // Still attempt legacy cleanup before surfacing the storage failure.
      }
    }
    try {
      await _legacy.removePersistedSession();
    } catch (error, stack) {
      failure ??= error;
      failureStack ??= stack;
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  });

  Future<T> _serialize<T>(Future<T> Function() action) {
    final operation = _pending.then((_) => action());
    // Keep the queue usable after an error; the caller still receives it.
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}

class _PlatformSessionStorage extends LocalStorage {
  _PlatformSessionStorage(this.key);

  final String key;
  // This app does not share keychain items. The legacy macOS keychain avoids
  // changing provisioning profiles or requiring Keychain Sharing capability.
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<void> initialize() async {}

  @override
  Future<String?> accessToken() => _storage.read(key: key);

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: key);
}
