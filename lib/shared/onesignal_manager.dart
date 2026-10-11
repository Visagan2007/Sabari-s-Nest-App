import 'package:flutter/foundation.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OneSignalManager {
  static final OneSignalManager _instance = OneSignalManager._internal();
  factory OneSignalManager() => _instance;
  OneSignalManager._internal();

  bool _isInitialized = false;
  String? _currentExternalId;
  bool _loggedOut = false;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> initialize(String appId) async {
    if (!_supported) return;
    if (_isInitialized) return;

    // Verbose native logging is expensive; only enable it in debug builds.
    try {
      await OneSignal.Debug.setLogLevel(
        kDebugMode ? OSLogLevel.verbose : OSLogLevel.none,
      );
      await OneSignal.initialize(appId);
    } catch (error) {
      debugPrint('Push notifications unavailable: $error');
      return;
    }

    _isInitialized = true;

    // Set external user id if user is already logged in
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      login(user.id);
    } else {
      // AuthGate may have signed out while initialization was still pending.
      logout();
    }

    // Automatically ask for permission so the user becomes part of the Audience
    requestPermission();
  }

  void login(String userId) {
    if (kIsWeb || !_isInitialized) return;
    if (_currentExternalId == userId) return;
    _currentExternalId = userId;
    _loggedOut = false;
    OneSignal.login(userId).catchError((Object error) {
      _currentExternalId = null;
      debugPrint('Push login failed: $error');
    });
  }

  void logout() {
    if (kIsWeb || !_isInitialized) return;
    if (_loggedOut) return;
    _loggedOut = true;
    _currentExternalId = null;
    OneSignal.logout().catchError((Object error) {
      _loggedOut = false;
      debugPrint('Push logout failed: $error');
    });
  }

  void requestPermission() {
    if (!_supported || !_isInitialized) return;
    OneSignal.Notifications.requestPermission(true).catchError((Object error) {
      debugPrint('Push permission request failed: $error');
      return false;
    });
  }
}
