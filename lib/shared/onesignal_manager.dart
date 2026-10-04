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

  Future<void> initialize(String appId) async {
    if (kIsWeb) return; // OneSignal does not support Flutter Web
    if (_isInitialized) return;
    
    // Verbose native logging is expensive; only enable it in debug builds.
    OneSignal.Debug.setLogLevel(kDebugMode ? OSLogLevel.verbose : OSLogLevel.none);

    // Initialize OneSignal
    OneSignal.initialize(appId);
    
    _isInitialized = true;
    
    // Set external user id if user is already logged in
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      login(user.id);
    }
    
    // Automatically ask for permission so the user becomes part of the Audience
    requestPermission();
  }

  void login(String userId) {
    if (kIsWeb || !_isInitialized) return;
    if (_currentExternalId == userId) return;
    _currentExternalId = userId;
    _loggedOut = false;
    OneSignal.login(userId);
  }

  void logout() {
    if (kIsWeb || !_isInitialized) return;
    if (_loggedOut) return;
    _loggedOut = true;
    _currentExternalId = null;
    OneSignal.logout();
  }

  void requestPermission() {
    if (kIsWeb) return;
    OneSignal.Notifications.requestPermission(true);
  }

}
