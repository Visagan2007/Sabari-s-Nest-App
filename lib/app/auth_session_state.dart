import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';

/// Explicitly handles auth stream errors. Temporary connection failures must
/// not discard a session or expose another account's cached screen.
class AuthSessionState extends ChangeNotifier {
  AuthSessionState({
    required Stream<AuthState> changes,
    Session? initialSession,
  }) : _session = initialSession {
    _subscription = changes.listen(_onState, onError: _onError);
  }

  late final StreamSubscription<AuthState> _subscription;
  Session? _session;
  AuthChangeEvent? _event;
  bool _expired = false;
  bool _passwordRecovery = false;
  bool _disposed = false;

  Session? get session => _session;
  AuthChangeEvent? get event => _event;
  bool get expired => _expired;
  bool get isPasswordRecovery => _passwordRecovery;

  void clearPasswordRecovery() {
    if (_disposed || !_passwordRecovery) return;
    _passwordRecovery = false;
    notifyListeners();
  }

  void _onState(AuthState state) {
    if (_disposed) return;
    _session = state.session;
    _event = state.event;
    _expired =
        state.event == AuthChangeEvent.signedOut &&
        (state.signOutReason == SignOutReason.sessionExpired ||
            state.signOutReason == SignOutReason.sessionMissing);
    if (state.event == AuthChangeEvent.passwordRecovery) {
      _passwordRecovery = true;
    } else if (state.event == AuthChangeEvent.userUpdated ||
        state.event == AuthChangeEvent.signedOut) {
      _passwordRecovery = false;
    }
    notifyListeners();
  }

  void _onError(Object error, StackTrace stack) {
    if (_disposed) return;
    reportAppError(error, source: 'Auth session observation');
    _event = null;
    if (AppFailure.from(error).requiresSignIn) _expired = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
