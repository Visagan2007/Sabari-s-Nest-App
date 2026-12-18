import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../network/app_error_handler.dart';

class OneSignalManager {
  static final OneSignalManager _instance = OneSignalManager._internal();
  factory OneSignalManager() => _instance;
  OneSignalManager._internal()
    : _supportedOverride = null,
      _currentUserIdOverride = null;

  @visibleForTesting
  OneSignalManager.forTesting({
    bool? supported,
    String? Function()? currentUserId,
  }) : _supportedOverride = supported,
       _currentUserIdOverride = currentUserId;

  final bool? _supportedOverride;
  final String? Function()? _currentUserIdOverride;

  bool _isInitialized = false;
  Future<void>? _initialization;
  Future<void> _identityWork = Future<void>.value();
  String? _requestedExternalId;
  bool _identityRequested = false;
  String? _desiredExternalId;
  bool _hasDesiredIdentity = false;
  int _identityRevision = 0;
  final ValueNotifier<bool?> permissionGranted = ValueNotifier(null);
  Future<bool?>? _permissionRequest;
  bool _permissionRequestFallbackToSettings = false;
  bool _permissionObserverRegistered = false;

  @visibleForTesting
  bool get isInitialized => _isInitialized;

  bool get _supported =>
      _supportedOverride ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS));

  Future<void> initialize(String appId) {
    if (!_supported || _isInitialized || appId.trim().isEmpty) {
      return Future<void>.value();
    }
    return _initialization ??= _initialize(appId).whenComplete(() {
      _initialization = null;
    });
  }

  void _onPermissionChanged(bool granted) {
    permissionGranted.value = granted;
  }

  String? _readCurrentUserId() {
    if (_currentUserIdOverride != null) return _currentUserIdOverride();
    try {
      return Supabase.instance.client.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  Future<void> _initialize(String appId) async {
    // Native messages can contain identifiers; errors are reported by type.
    try {
      await OneSignal.Debug.setLogLevel(OSLogLevel.none);
      await OneSignal.initialize(appId);
      permissionGranted.value = OneSignal.Notifications.permission;
      if (!_permissionObserverRegistered) {
        OneSignal.Notifications.addPermissionObserver(_onPermissionChanged);
        _permissionObserverRegistered = true;
      }
      _isInitialized = true;

      // Preserve early AuthGate login/logout decisions over stale currentUser.
      if (_hasDesiredIdentity) {
        _setIdentity(_desiredExternalId);
      } else {
        final userId = _readCurrentUserId();
        _setIdentity(userId != null && userId.isNotEmpty ? userId : null);
      }

      // Cold launch asks OS permission without hijacking to device Settings.
      unawaited(requestPermission(fallbackToSettings: false));
    } catch (error) {
      _isInitialized = false;
      reportAppError(error, source: 'Push initialization');
    }
  }

  void login(String userId) {
    if (!_supported || userId.isEmpty) return;
    _hasDesiredIdentity = true;
    _desiredExternalId = userId;
    if (!_isInitialized) return;
    _setIdentity(userId);
  }

  void logout() {
    if (!_supported) return;
    _hasDesiredIdentity = true;
    _desiredExternalId = null;
    if (!_isInitialized) return;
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

  Future<bool?> requestPermission({bool fallbackToSettings = false}) async {
    if (!_supported) return null;
    if (!_isInitialized) {
      final pending = _initialization;
      if (pending != null) await pending;
      if (!_isInitialized) return null;
    }
    final awaitedRequests = <Future<bool?>>{};
    while (_permissionRequest != null) {
      final pending = _permissionRequest!;
      if (!fallbackToSettings || _permissionRequestFallbackToSettings) {
        return pending;
      }
      if (!awaitedRequests.add(pending)) break;
      await pending;
      if (permissionGranted.value == true) return true;
    }
    _permissionRequestFallbackToSettings = fallbackToSettings;
    final request = _requestPermission(fallbackToSettings: fallbackToSettings);
    _permissionRequest = request;
    try {
      return await request;
    } finally {
      if (identical(_permissionRequest, request)) {
        _permissionRequest = null;
        _permissionRequestFallbackToSettings = false;
      }
    }
  }

  Future<bool?> _requestPermission({required bool fallbackToSettings}) async {
    try {
      final granted = await OneSignal.Notifications.requestPermission(
        fallbackToSettings,
      );
      permissionGranted.value = granted;
      return granted;
    } catch (error) {
      reportAppError(error, source: 'Push permission request');
      // SDK failure is unknown permission status, not proof of user denial.
      return null;
    }
  }

  @visibleForTesting
  Future<void> waitForPendingIdentity() => _identityWork;
}
