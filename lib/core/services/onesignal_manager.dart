import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/app_error_handler.dart';

class OneSignalManager {
  static final OneSignalManager _instance = OneSignalManager._internal();
  factory OneSignalManager() => _instance;
  OneSignalManager._internal();

  bool _isInitialized = false;
  Future<void>? _initialization;
  Future<void> _identityWork = Future<void>.value();
  String? _requestedExternalId;
  bool _identityRequested = false;
  int _identityRevision = 0;
  final ValueNotifier<bool?> permissionGranted = ValueNotifier(null);
  Future<bool?>? _permissionRequest;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> initialize(String appId) {
    if (!_supported || _isInitialized || appId.trim().isEmpty) {
      return Future<void>.value();
    }
    return _initialization ??= _initialize(appId).whenComplete(() {
      _initialization = null;
    });
  }

  Future<void> _initialize(String appId) async {
    // Native messages can contain identifiers; errors are reported by type.
    try {
      await OneSignal.Debug.setLogLevel(OSLogLevel.none);
      await OneSignal.initialize(appId);
    } catch (error) {
      reportAppError(error, source: 'Push initialization');
      return;
    }

    _isInitialized = true;
    permissionGranted.value = OneSignal.Notifications.permission;
    OneSignal.Notifications.addPermissionObserver((granted) {
      permissionGranted.value = granted;
    });

    // Set external user id if user is already logged in
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      login(user.id);
    } else {
      // AuthGate may have signed out while initialization was still pending.
      logout();
    }

    // Automatically ask for permission so the user becomes part of the Audience
    unawaited(requestPermission());
  }

  void login(String userId) {
    if (!_supported || !_isInitialized || userId.isEmpty) return;
    _setIdentity(userId);
  }

  void logout() {
    if (!_supported || !_isInitialized) return;
    _setIdentity(null);
  }

  // Serialize native calls so a late login cannot undo a newer logout.
  void _setIdentity(String? userId) {
    if (_identityRequested && _requestedExternalId == userId) return;
    _identityRequested = true;
    _requestedExternalId = userId;
    final revision = ++_identityRevision;
    _identityWork = _identityWork.then((_) async {
      if (revision != _identityRevision) return;
      try {
        if (userId == null) {
          await OneSignal.logout();
        } else {
          await OneSignal.login(userId);
        }
      } catch (error) {
        if (revision == _identityRevision) _identityRequested = false;
        reportAppError(error, source: 'Push identity update');
      }
    });
  }

  Future<bool?> requestPermission() {
    if (!_supported || !_isInitialized) return Future<bool?>.value();
    return _permissionRequest ??= _requestPermission().whenComplete(() {
      _permissionRequest = null;
    });
  }

  Future<bool?> _requestPermission() async {
    try {
      final granted = await OneSignal.Notifications.requestPermission(true);
      permissionGranted.value = granted;
      return granted;
    } catch (error) {
      reportAppError(error, source: 'Push permission request');
      // SDK failure is unknown permission status, not proof of user denial.
      return null;
    }
  }
}
