import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_dashboard.dart' deferred as admin_dashboard;
import 'app/account_write_guard.dart';
import 'app/animated_startup_splash.dart';
import 'app/auth_session_state.dart';
import 'app/secure_auth_storage.dart';
import 'app/startup_gate.dart';
import 'app/theme_preferences.dart';
import 'auth/login_screen.dart';
import 'auth/password_recovery_sheet.dart';
import 'auth/pending_approval_screen.dart';
import 'core/network/app_connectivity.dart';
import 'core/network/app_error_handler.dart';
import 'core/network/app_failure.dart';
import 'core/network/external_uri.dart';
import 'core/services/account_role.dart';
import 'core/services/hostel_outbox_processor.dart';
import 'core/services/offline_sync_service.dart';
import 'core/services/onesignal_manager.dart';
import 'core/services/student_read_cache.dart';
import 'core/services/time_service.dart';
import 'core/state/load_state.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/motion.dart';
import 'shared/widgets/app_state_widgets.dart';
import 'student/student_dashboard.dart' deferred as student_dashboard;

export 'core/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installAppErrorHandlers();

  // Only local preferences precede the first frame, so the saved theme is
  // applied before drawing. Network and notification work must not hold it up.
  appThemeMode.value = await _themePreferences.load();
  _updateTheme();

  runApp(const HostelAdminApp());
}

http.Client? _accountTransport;

bool _isSupabaseInitialized() {
  try {
    return Supabase.instance.isInitialized;
  } on AssertionError {
    return false;
  }
}

Future<void> _initializeAccountServices() => initializeAccountServices();

@visibleForTesting
Future<void> initializeAccountServices({
  String? supabaseUrl,
  String? supabaseAnonKey,
  Future<void> Function({
    required String url,
    required String publishableKey,
    required http.Client httpClient,
    required LocalStorage? localStorage,
  })?
  initializeSupabase,
  bool Function()? isSupabaseInitialized,
  Future<void> Function()? disposeSupabase,
  http.Client Function(Uri accountUri)? wrapTransport,
}) async {
  // Task 3: Read Supabase config from --dart-define environment variables
  // Build with: flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
  const defaultSupabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://pwrptlrltsjqbxbtgfdq.supabase.co',
  );
  const defaultSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InB3cnB0bHJsdHNqcWJ4YnRnZmRxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA4NjcxNDgsImV4cCI6MjEwNjQ0MzE0OH0.M8KslPCdPqGUxjVH-NoP-mELui4PA6fTAoqNWJbliPs',
  );
  final effectiveUrl = supabaseUrl ?? defaultSupabaseUrl;
  final effectiveKey = supabaseAnonKey ?? defaultSupabaseAnonKey;
  final checkInitialized = isSupabaseInitialized ?? _isSupabaseInitialized;
  final doDispose = disposeSupabase ?? (() => Supabase.instance.dispose());

  http.Client? transport;
  var initStarted = false;
  try {
    final accountUri = parseHttpsUri(effectiveUrl);
    if (accountUri == null || effectiveKey.isEmpty) {
      throw StateError('Account configuration is unavailable.');
    }
    if (checkInitialized()) {
      await doDispose();
    }
    _accountTransport?.close();
    _accountTransport = null;
    transport = (wrapTransport ?? AccountWriteGuard.instance.wrap)(accountUri);
    _accountTransport = transport;
    final storage = kIsWeb
        ? null
        : SecureAuthStorage(
            sessionKey: 'sb-${accountUri.host.split('.').first}-auth-token',
          );
    initStarted = true;
    if (initializeSupabase != null) {
      await initializeSupabase(
        url: effectiveUrl,
        publishableKey: effectiveKey,
        httpClient: transport,
        localStorage: storage,
      );
    } else {
      await Supabase.initialize(
        url: effectiveUrl,
        publishableKey: effectiveKey,
        httpClient: transport,
        debug: false,
        authOptions: FlutterAuthClientOptions(localStorage: storage),
      );
    }
  } catch (error) {
    // Supabase can mark its singleton initialized before auth storage finishes.
    // Reset a failed attempt so Retry does not reuse a partially ready client.
    try {
      if (initStarted && checkInitialized()) {
        await doDispose();
      }
    } catch (cleanupError) {
      reportAppError(cleanupError, source: 'Account initialization cleanup');
    } finally {
      transport?.close();
      if (identical(_accountTransport, transport)) {
        _accountTransport = null;
      }
    }
    rethrow;
  }
}

void _initializeBackgroundServices() {
  unawaited(TimeService.init());
  unawaited(
    OneSignalManager().initialize(
      const String.fromEnvironment(
        'ONESIGNAL_APP_ID',
        defaultValue: 'f38e6d7c-22d3-4f98-959a-e529419b6829',
      ),
    ),
  );
}

final ThemePreferences _themePreferences = ThemePreferences();

void _updateTheme() {
  if (appThemeMode.value == ThemeMode.system) {
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    isBlackAndWhiteTheme.value = brightness == Brightness.dark;
  } else {
    isBlackAndWhiteTheme.value = appThemeMode.value == ThemeMode.dark;
  }
}

Future<void> _signOutLocally({
  required String errorSource,
  required String failureFallback,
  required BuildContext? Function() contextResolver,
}) async {
  final auth = Supabase.instance.client.auth;
  final signingOutSession = auth.currentSession;
  try {
    await auth
        .signOut(scope: SignOutScope.local)
        .timeout(const Duration(seconds: 10));
  } catch (error) {
    reportAppError(error, source: errorSource);
    // Local sign-out precedes the network request. If local removal worked,
    // AuthGate is already showing sign-in and a network failure is harmless.
    final context = contextResolver();
    if (signingOutSession != null &&
        identical(auth.currentSession, signingOutSession) &&
        context != null &&
        context.mounted) {
      showAppFailure(context, error, fallback: failureFallback);
    }
  }
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class HostelAdminApp extends StatefulWidget {
  const HostelAdminApp({
    super.key,
    @visibleForTesting this.initializeServices,
    @visibleForTesting this.onServicesReady,
    @visibleForTesting this.themePreferences,
    @visibleForTesting this.connectivity,
  });

  final Future<void> Function()? initializeServices;
  final VoidCallback? onServicesReady;
  final ThemePreferences? themePreferences;
  final AppConnectivity? connectivity;

  @override
  State<HostelAdminApp> createState() => _HostelAdminAppState();
}

class _HostelAdminAppState extends State<HostelAdminApp>
    with WidgetsBindingObserver {
  Future<void>? _sessionRecovery;
  final ValueNotifier<bool> _sessionRecoveryRequired = ValueNotifier(false);

  void _onThemePreferenceChanged() {
    _updateTheme();
    unawaited(
      (widget.themePreferences ?? _themePreferences).save(appThemeMode.value),
    );
  }

  Future<void> _signInAgain() => _sessionRecovery ??= _signOutLocally(
    errorSource: 'Session recovery',
    failureFallback: 'We could not clear your session. Please try again.',
    contextResolver: () => appNavigatorKey.currentContext,
  ).whenComplete(() => _sessionRecovery = null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appThemeMode.addListener(_onThemePreferenceChanged);
  }

  @override
  void dispose() {
    appThemeMode.removeListener(_onThemePreferenceChanged);
    _sessionRecoveryRequired.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (appThemeMode.value == ThemeMode.system) _updateTheme();
  }

  @override
  Widget build(BuildContext context) {
    return AppMotionPreferences(
      child: Builder(
        builder: (context) => ValueListenableBuilder<ThemeMode>(
          valueListenable: appThemeMode,
          builder: (context, currentMode, child) {
            return MaterialApp(
              navigatorKey: appNavigatorKey,
              builder: (context, child) {
                return AppSessionActions(
                  onSignInAgain: _signInAgain,
                  onSessionExpired: () {
                    if (Supabase.instance.client.auth.currentSession != null) {
                      _sessionRecoveryRequired.value = true;
                    }
                  },
                  child: ConnectivityStatusHost(
                    connectivity: widget.connectivity,
                    child: child ?? const SizedBox.shrink(),
                  ),
                );
              },
              title: 'Sabari\'s Nest',
              scrollBehavior: const AppScrollBehavior(),
              themeMode: currentMode,
              themeAnimationDuration: AppMotion.durationOf(
                context,
                AppMotion.standard,
              ),
              themeAnimationCurve: AppMotion.move,
              theme: buildAppTheme(Brightness.light),
              darkTheme: buildAppTheme(Brightness.dark),
              home: StartupGate(
                initialize:
                    widget.initializeServices ?? _initializeAccountServices,
                onReady:
                    widget.onServicesReady ?? _initializeBackgroundServices,
                builder: (_) =>
                    AuthGate(sessionRecoveryRequired: _sessionRecoveryRequired),
              ),
              debugShowCheckedModeBanner: false,
            );
          },
        ),
      ),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    this.sessionRecoveryRequired,
    @visibleForTesting this.loadAdminLibrary,
    @visibleForTesting this.loadStudentLibrary,
    @visibleForTesting this.offlineSyncService,
    @visibleForTesting this.clock,
  });

  final ValueNotifier<bool>? sessionRecoveryRequired;
  final Future<void> Function()? loadAdminLibrary;
  final Future<void> Function()? loadStudentLibrary;
  final OfflineSyncService? offlineSyncService;
  final DateTime Function()? clock;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  static const _routeCacheKey = 'account-route';
  final _cache = StudentReadCache.instance;
  final _writeGuard = AccountWriteGuard.instance;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  SupabaseClient? get _client =>
      _isSupabaseInitialized() ? Supabase.instance.client : null;
  late final HostelOutboxProcessor _outboxProcessor = HostelOutboxProcessor(
    clientResolver: () => _client,
  );
  String? _profileUserId;
  String? _profileScope;
  int _profileRevision = 0;
  Future<void>? _profileRequest;
  AccountProfile? _profile;
  Object? _profileError;
  bool _restoringProfile = false;
  bool _usingSavedProfile = false;
  bool _refreshAfterRequest = false;
  bool _forceRefreshAfterRequest = false;
  NetworkAvailability? _network;
  bool _tokenWasExpired = false;
  bool _renderedAuthExpired = false;
  bool _renderedSessionRecovery = false;
  bool _renderedPasswordRecovery = false;
  final _profileState = LoadStateController();
  late final AuthSessionState _authState;
  ValueNotifier<bool>? _ownedRecoveryRequired;
  bool _signingOut = false;

  ValueNotifier<bool> get _sessionRecovery =>
      widget.sessionRecoveryRequired ??
      (_ownedRecoveryRequired ??= ValueNotifier(false));

  Future<void> _loadAdminDashboard() =>
      (widget.loadAdminLibrary ?? admin_dashboard.loadLibrary)();

  Future<void> _loadStudentDashboard() =>
      (widget.loadStudentLibrary ?? student_dashboard.loadLibrary)();

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    _authState = AuthSessionState(
      changes: auth.onAuthStateChange,
      initialSession: auth.currentSession,
    );
    _authState.addListener(_onAuthStateChanged);
    _sessionRecovery.addListener(_onSessionRecoveryChanged);
    WidgetsBinding.instance.addObserver(this);
    _syncSessionState(initial: true);
  }

  @override
  void didUpdateWidget(covariant AuthGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sessionRecoveryRequired != oldWidget.sessionRecoveryRequired) {
      final oldNotifier =
          oldWidget.sessionRecoveryRequired ?? _ownedRecoveryRequired;
      oldNotifier?.removeListener(_onSessionRecoveryChanged);
      final newNotifier = _sessionRecovery;
      newNotifier.addListener(_onSessionRecoveryChanged);
      if (widget.sessionRecoveryRequired != null) {
        _ownedRecoveryRequired?.dispose();
        _ownedRecoveryRequired = null;
      }
      _syncSessionState();
    }
  }

  void _onAuthStateChanged() {
    final session = _authState.session;
    final event = _authState.event;
    final isFreshSession =
        session != null &&
        !_authState.expired &&
        !session.isExpired &&
        (event == AuthChangeEvent.signedIn ||
            event == AuthChangeEvent.tokenRefreshed);
    if (_sessionRecovery.value && (session == null || isFreshSession)) {
      _sessionRecovery.value = false;
      return;
    }
    _syncSessionState();
  }

  void _onSessionRecoveryChanged() {
    _syncSessionState();
  }

  void _syncSessionState({bool initial = false}) {
    final session = _authState.session;
    final authExpired = _authState.expired;
    final sessionRecovery = _sessionRecovery.value;
    final passwordRecovery = _authState.isPasswordRecovery;
    final usableSession = authExpired || sessionRecovery || passwordRecovery
        ? null
        : session;
    final userId = usableSession?.user.id;
    final scope = StudentReadCache.scopeFor(usableSession);
    final tokenExpired = usableSession?.isExpired ?? false;
    final tokenRecovered =
        usableSession != null &&
        !tokenExpired &&
        (_tokenWasExpired ||
            (_authState.event == AuthChangeEvent.tokenRefreshed &&
                _profileError != null));
    _tokenWasExpired = tokenExpired;
    if (userId == _profileUserId && scope == _profileScope) {
      final uiFlagsChanged =
          authExpired != _renderedAuthExpired ||
          sessionRecovery != _renderedSessionRecovery ||
          passwordRecovery != _renderedPasswordRecovery;
      if (uiFlagsChanged) {
        void updateFlags() {
          _renderedAuthExpired = authExpired;
          _renderedSessionRecovery = sessionRecovery;
          _renderedPasswordRecovery = passwordRecovery;
        }

        if (initial) {
          updateFlags();
        } else {
          setState(updateFlags);
        }
      }
      if (tokenRecovered) {
        _refreshUnverified(force: true);
        if (_writeGuard.verified && scope != null) {
          unawaited(_drainOutboxForScope(scope, _profileRevision));
        }
      }
      return;
    }

    final previousScope = _profileScope;
    final revision = ++_profileRevision;
    _writeGuard.verified = false;
    _offlineSync.configureOutboxSender(null);
    void applyNewSession() {
      _profileUserId = userId;
      _profileScope = scope;
      _renderedAuthExpired = authExpired;
      _renderedSessionRecovery = sessionRecovery;
      _renderedPasswordRecovery = passwordRecovery;
      _profile = null;
      _profileError = null;
      _profileRequest = null;
      _usingSavedProfile = false;
      _refreshAfterRequest = false;
      _forceRefreshAfterRequest = false;
      _signingOut = false;
      _restoringProfile =
          scope != null && usableSession?.refreshToken?.isNotEmpty == true;
    }

    if (initial) {
      applyNewSession();
    } else {
      setState(applyNewSession);
    }
    if (previousScope != null) unawaited(_clearOfflineScope(previousScope));
    _resetNavigation(revision);

    if (userId == null) {
      OneSignalManager().logout();
      return;
    }
    OneSignalManager().login(userId);
    _profileState.reset();
    unawaited(_retryProfile());
    if (_restoringProfile && scope != null) {
      unawaited(_restoreProfile(userId, scope, revision));
    }
  }

  Future<void> _clearOfflineScope(String scope) async {
    await _cache.clearScope(scope);
    if (widget.offlineSyncService != null) {
      await widget.offlineSyncService!.wipeScope(scope);
    }
  }

  Future<bool> _ensureFreshSessionForOutbox(String scope, int revision) async {
    if (!_isCurrent(revision) || !_writeGuard.verified) return false;
    if (_offlineSync.activeScope != scope) return false;

    final client = _client;
    final session = client?.auth.currentSession;
    final expiresAt = session?.expiresAt;
    if (client != null && session != null && expiresAt != null) {
      final expiry = DateTime.fromMillisecondsSinceEpoch(
        expiresAt * 1000,
        isUtc: true,
      );
      final refreshAt = expiry.subtract(const Duration(seconds: 30));
      final nowUtc = (widget.clock ?? DateTime.now)().toUtc();
      if (!nowUtc.isBefore(refreshAt)) {
        try {
          await client.auth.refreshSession().timeout(
            const Duration(seconds: 10),
          );
        } catch (error, stack) {
          reportAppError(
            error,
            source: 'Outbox session refresh',
            stackTrace: stack,
          );
          return false;
        }
        if (!_isCurrent(revision) ||
            !_writeGuard.verified ||
            _offlineSync.activeScope != scope) {
          return false;
        }
      }
    }
    return true;
  }

  Future<void> _drainOutboxForScope(String scope, int revision) async {
    final ready = await _offlineSync.ensureInitializedForScope(scope);
    if (!ready || !_isCurrent(revision) || !_writeGuard.verified) return;
    if (_offlineSync.activeScope != scope) return;
    await _offlineSync.drainActiveScope();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = AppConnectivityScope.maybeOf(context)?.availability;
    if (_network == NetworkAvailability.offline &&
        next == NetworkAvailability.available) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _refreshUnverified();
        if (_writeGuard.verified && _profileScope != null) {
          unawaited(_drainOutboxForScope(_profileScope!, _profileRevision));
        }
      });
    }
    _network = next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshUnverified();
      if (_writeGuard.verified && _profileScope != null) {
        unawaited(_drainOutboxForScope(_profileScope!, _profileRevision));
      }
    }
  }

  @override
  void dispose() {
    _writeGuard.verified = false;
    _offlineSync.configureOutboxSender(null);
    WidgetsBinding.instance.removeObserver(this);
    _authState.removeListener(_onAuthStateChanged);
    _sessionRecovery.removeListener(_onSessionRecoveryChanged);
    _ownedRecoveryRequired?.dispose();
    _authState.dispose();
    _profileState.dispose();
    super.dispose();
  }

  bool _isCurrent(int revision) => mounted && revision == _profileRevision;

  bool _isTemporary(Object error) {
    final failure = AppFailure.from(error);
    return failure.isConnectionFailure || failure.kind == FailureKind.server;
  }

  void _refreshUnverified({bool force = false}) {
    if (_profileUserId == null ||
        (_profile != null && _profile!.isApproved && !_usingSavedProfile) ||
        (!force && _profileError != null && !_isTemporary(_profileError!))) {
      return;
    }
    if (_profileRequest != null) {
      _refreshAfterRequest = true;
      if (force) _forceRefreshAfterRequest = true;
      return;
    }
    if (force && _profileError != null) {
      setState(() => _profileError = null);
    }
    unawaited(_retryProfile());
  }

  Future<void> _restoreProfile(
    String userId,
    String scope,
    int revision,
  ) async {
    try {
      final saved = await _cache.read<AccountProfile>(scope, _routeCacheKey, (
        json,
      ) {
        final map = (json as Map).cast<String, dynamic>();
        final profile = AccountProfile.fromJson(map, userId: userId);
        if (map['is_approved'] != true ||
            !profile.canRestoreResidentDashboard) {
          throw const FormatException('Invalid saved resident account');
        }
        return profile;
      }, maxAge: const Duration(hours: 24));
      if (saved == null || !_isCurrent(revision) || !_restoringProfile) return;
      await _loadStudentDashboard().timeout(const Duration(seconds: 15));
      if (!_isCurrent(revision) || !_restoringProfile || _profile != null) {
        return;
      }
      setState(() {
        _profile = saved;
        _usingSavedProfile = true;
      });
      _profileState.seedCached();
    } catch (error) {
      reportAppError(error, source: 'Restore resident account');
    } finally {
      if (_isCurrent(revision) && _restoringProfile) {
        setState(() => _restoringProfile = false);
      }
    }
  }

  void _discardSavedProfile(String? scope, int revision) {
    _restoringProfile = false;
    _offlineSync.configureOutboxSender(null);
    if (_usingSavedProfile) {
      setState(() {
        _profile = null;
        _usingSavedProfile = false;
      });
      _resetNavigation(revision);
    }
    if (scope != null) unawaited(_clearOfflineScope(scope));
  }

  Future<void> _loadProfile(String userId, String? scope, int revision) async {
    _profileState.begin();
    if (_profileError != null) setState(() => _profileError = null);
    AccountProfile? verifiedProfile;
    try {
      final profile = await loadAccountProfile(
        Supabase.instance.client,
        userId,
      );
      if (!_isCurrent(revision)) return;
      verifiedProfile = profile;
      if (!profile.canRestoreResidentDashboard) {
        _discardSavedProfile(scope, revision);
      } else if (scope != null) {
        unawaited(_cache.write(scope, _routeCacheKey, profile.toJson()));
      }
      // Keep dashboard code off the sign-in path. The existing account loading
      // and retry states also cover a failed or slow feature download.
      if (isStaffRole(profile.role)) {
        await _loadAdminDashboard().timeout(const Duration(seconds: 15));
      } else if (profile.isApproved) {
        await _loadStudentDashboard().timeout(const Duration(seconds: 15));
      }
      if (!_isCurrent(revision)) return;
      _writeGuard.verified = profile.isApproved;
      setState(() {
        _profile = profile;
        _profileError = null;
        _restoringProfile = false;
        _usingSavedProfile = false;
      });
      _profileState.succeed();
      if (profile.isApproved && scope != null) {
        _offlineSync.configureOutboxSender(
          _outboxProcessor.processMutation,
          beforeDrain: () => _ensureFreshSessionForOutbox(scope, revision),
        );
        unawaited(_drainOutboxForScope(scope, revision));
      } else {
        _offlineSync.configureOutboxSender(null);
      }
    } catch (error) {
      if (!_isCurrent(revision)) return;
      // Once the server has verified the resident, a feature download
      // failure must not erase their saved data.
      if (verifiedProfile == null && !_isTemporary(error)) {
        _discardSavedProfile(scope, revision);
      }
      setState(() {
        if (!_usingSavedProfile && !_isTemporary(error)) _profile = null;
        _profileError = error;
      });
      _profileState.fail(error);
      rethrow;
    }
  }

  Future<void> _retryProfile({bool propagateError = false}) {
    var request = _profileRequest;
    if (request == null) {
      final userId = _profileUserId;
      if (userId == null) return Future<void>.value();
      final revision = _profileRevision;
      late final Future<void> active;
      active = _loadProfile(userId, _profileScope, revision).whenComplete(() {
        if (!_isCurrent(revision) || !identical(_profileRequest, active)) {
          return;
        }
        _profileRequest = null;
        final refreshAgain = _refreshAfterRequest;
        final forceAgain = _forceRefreshAfterRequest;
        _refreshAfterRequest = false;
        _forceRefreshAfterRequest = false;
        if (refreshAgain) {
          _refreshUnverified(force: forceAgain);
        }
      });
      _profileRequest = active;
      request = active;
    }
    return propagateError
        ? request
        : request.catchError((Object _, StackTrace _) {});
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    final revision = _profileRevision;
    setState(() => _signingOut = true);
    try {
      await _signOutLocally(
        errorSource: 'Account sign out',
        failureFallback: 'Unable to sign out. Please try again.',
        contextResolver: () => mounted ? context : null,
      );
    } finally {
      if (_isCurrent(revision)) setState(() => _signingOut = false);
    }
  }

  void _resetNavigation(int revision) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isCurrent(revision)) {
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_authState.expired || _sessionRecovery.value) {
      return const Scaffold(
        body: AppFailureView(error: AppSessionExpiredException()),
      );
    }
    if (_authState.isPasswordRecovery) {
      return ResetPasswordScreen(
        key: ValueKey('password-recovery-$_profileRevision'),
        onComplete: _authState.clearPasswordRecovery,
        onSignOut: _signOut,
      );
    }
    if (_profileUserId == null) return const LoginScreen();

    final key = ValueKey(_profileRevision);
    if (_profile case final profile?) {
      if (isStaffRole(profile.role)) {
        return admin_dashboard.AdminDashboardScreen(key: key);
      }
      if (!profile.isApproved) {
        return PendingApprovalScreen(
          key: key,
          profile: profile,
          onSignOut: _signOut,
          onRefresh: () => _retryProfile(propagateError: true),
        );
      }
      return Column(
        children: [
          if (_usingSavedProfile)
            SafeArea(
              bottom: false,
              child: LoadStateBanner(
                key: const ValueKey('saved-account-status'),
                state: _profileState,
                onRetry: _retryProfile,
                errorFallback: 'We could not verify your account. Try again.',
              ),
            ),
          Expanded(
            key: const ValueKey('resident-dashboard'),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: _usingSavedProfile,
              child: student_dashboard.StudentDashboardScreen(
                key: key,
                initialProfile: profile,
                accountVerified: _writeGuard.verified,
              ),
            ),
          ),
        ],
      );
    }

    final error = _profileError;
    if (error == null || _restoringProfile) {
      return AnimatedBuilder(
        animation: _profileState,
        builder: (context, _) =>
            AnimatedStartupSplash(slow: _profileState.isSlow),
      );
    }
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: AppFailureView(
              error: error,
              onRetry: _retryProfile,
              fallback: 'Unable to load your account. Please try again.',
            ),
          ),
          SafeArea(
            top: false,
            child: TextButton(
              onPressed: _signingOut ? null : _signOut,
              child: Text(_signingOut ? 'Signing out...' : 'Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
