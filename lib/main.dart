import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_dashboard.dart' deferred as admin_dashboard;
import 'auth/login_screen.dart';
import 'auth/pending_approval_screen.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/motion.dart';
import 'core/services/account_role.dart';
import 'app/account_write_guard.dart';
import 'app/animated_startup_splash.dart';
import 'core/network/app_connectivity.dart';
import 'core/network/app_error_handler.dart';
import 'core/network/app_failure.dart';
import 'shared/widgets/app_state_widgets.dart';
import 'app/auth_session_state.dart';
import 'core/network/external_uri.dart';
import 'core/state/load_state.dart';
import 'core/services/onesignal_manager.dart';
import 'app/secure_auth_storage.dart';
import 'app/startup_gate.dart';
import 'core/services/student_read_cache.dart';
import 'app/theme_preferences.dart';
import 'core/services/time_service.dart';
import 'student/student_dashboard.dart' deferred as student_dashboard;

export 'core/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installAppErrorHandlers();

  // Only local preferences precede the first frame, so the saved theme is
  // applied before drawing. Network and notification work must not hold it up.
  appThemeMode.value = await _themePreferences.load();
  _updateTheme();
  appThemeMode.addListener(() {
    _updateTheme();
    unawaited(_themePreferences.save(appThemeMode.value));
  });

  runApp(const HostelAdminApp());
}

Future<void> _initializeAccountServices() async {
  // Task 3: Read Supabase config from --dart-define environment variables
  // Build with: flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
  const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://pwrptlrltsjqbxbtgfdq.supabase.co',
  );
  const supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InB3cnB0bHJsdHNqcWJ4YnRnZmRxIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA4NjcxNDgsImV4cCI6MjEwNjQ0MzE0OH0.M8KslPCdPqGUxjVH-NoP-mELui4PA6fTAoqNWJbliPs',
  );

  http.Client? transport;
  try {
    final accountUri = parseHttpsUri(supabaseUrl);
    if (accountUri == null || supabaseAnonKey.isEmpty) {
      throw StateError('Account configuration is unavailable.');
    }
    transport = AccountWriteGuard.instance.wrap(accountUri);
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
      httpClient: transport,
      debug: false,
      authOptions: FlutterAuthClientOptions(
        localStorage: kIsWeb
            ? null
            : SecureAuthStorage(
                sessionKey: 'sb-${accountUri.host.split('.').first}-auth-token',
              ),
      ),
    );
  } catch (error) {
    // Supabase can mark its singleton initialized before auth storage finishes.
    // Reset a failed attempt so Retry does not reuse a partially ready client.
    try {
      await Supabase.instance.dispose();
    } catch (cleanupError) {
      reportAppError(cleanupError, source: 'Account initialization cleanup');
    } finally {
      transport?.close();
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

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
final ValueNotifier<bool> _sessionRecoveryRequired = ValueNotifier(false);

class HostelAdminApp extends StatefulWidget {
  const HostelAdminApp({super.key});

  @override
  State<HostelAdminApp> createState() => _HostelAdminAppState();
}

class _HostelAdminAppState extends State<HostelAdminApp>
    with WidgetsBindingObserver {
  Future<void>? _sessionRecovery;

  Future<void> _signInAgain() => _sessionRecovery ??= _clearLocalSession()
      .whenComplete(() => _sessionRecovery = null);

  Future<void> _clearLocalSession() async {
    final auth = Supabase.instance.client.auth;
    final signingOutSession = auth.currentSession;
    try {
      await auth
          .signOut(scope: SignOutScope.local)
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      reportAppError(error, source: 'Session recovery');
      // Local sign-out precedes the network request. If local removal worked,
      // AuthGate is already showing sign-in and a network failure is harmless.
      final context = appNavigatorKey.currentContext;
      if (signingOutSession != null &&
          identical(auth.currentSession, signingOutSession) &&
          context != null &&
          context.mounted) {
        showAppFailure(
          context,
          error,
          fallback: 'We could not clear your session. Please try again.',
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    isBlackAndWhiteTheme.addListener(_onThemeFlipped);
  }

  @override
  void dispose() {
    isBlackAndWhiteTheme.removeListener(_onThemeFlipped);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (appThemeMode.value == ThemeMode.system) _updateTheme();
  }

  /// Many screens read the static [ThemeColors] getters and are inserted as
  /// `const` children (e.g. inside IndexedStacks), so they would not rebuild
  /// on a theme flip. Mark the whole tree dirty once (state is preserved).
  void _onThemeFlipped() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void rebuild(Element el) {
        el.markNeedsBuild();
        el.visitChildren(rebuild);
      }

      (context as Element).visitChildren(rebuild);
    });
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
                initialize: _initializeAccountServices,
                onReady: _initializeBackgroundServices,
                builder: (_) => const AuthGate(),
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
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  static const _routeCacheKey = 'account-route';
  final _cache = StudentReadCache.instance;
  final _writeGuard = AccountWriteGuard.instance;
  String? _profileUserId;
  String? _profileScope;
  int _profileRevision = 0;
  Future<void>? _profileRequest;
  AccountProfile? _profile;
  Object? _profileError;
  bool _restoringProfile = false;
  bool _usingSavedProfile = false;
  bool _refreshAfterRequest = false;
  NetworkAvailability? _network;
  bool _tokenWasExpired = false;
  final _profileState = LoadStateController();
  late final AuthSessionState _authState;
  bool _signingOut = false;

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    _authState = AuthSessionState(
      changes: auth.onAuthStateChange,
      initialSession: auth.currentSession,
    );
    _authState.addListener(_authChanged);
    _sessionRecoveryRequired.addListener(_authChanged);
    WidgetsBinding.instance.addObserver(this);
    _authChanged();
  }

  void _authChanged() {
    final session = _authState.session;
    if (session == null && _sessionRecoveryRequired.value) {
      _sessionRecoveryRequired.value = false;
      return;
    }
    final usableSession = _authState.expired || _sessionRecoveryRequired.value
        ? null
        : session;
    final userId = usableSession?.user.id;
    final scope = StudentReadCache.scopeFor(usableSession);
    final tokenExpired = usableSession?.isExpired ?? false;
    final tokenRecovered = _tokenWasExpired && !tokenExpired;
    _tokenWasExpired = tokenExpired;
    if (userId == _profileUserId && scope == _profileScope) {
      setState(() {});
      if (tokenRecovered) _refreshUnverified();
      return;
    }

    final previousScope = _profileScope;
    final revision = ++_profileRevision;
    _writeGuard.verified = false;
    setState(() {
      _profileUserId = userId;
      _profileScope = scope;
      _profile = null;
      _profileError = null;
      _profileRequest = null;
      _usingSavedProfile = false;
      _refreshAfterRequest = false;
      _signingOut = false;
      _restoringProfile =
          scope != null && usableSession?.refreshToken?.isNotEmpty == true;
    });
    if (previousScope != null) unawaited(_cache.clearScope(previousScope));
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = AppConnectivityScope.maybeOf(context)?.availability;
    if (_network == NetworkAvailability.offline &&
        next == NetworkAvailability.available) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshUnverified();
      });
    }
    _network = next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshUnverified();
  }

  @override
  void dispose() {
    _writeGuard.verified = false;
    WidgetsBinding.instance.removeObserver(this);
    _authState.removeListener(_authChanged);
    _sessionRecoveryRequired.removeListener(_authChanged);
    _authState.dispose();
    _profileState.dispose();
    super.dispose();
  }

  bool _isCurrent(int revision) => mounted && revision == _profileRevision;

  bool _isTemporary(Object error) {
    final failure = AppFailure.from(error);
    return failure.isConnectionFailure || failure.kind == FailureKind.server;
  }

  void _refreshUnverified() {
    if (_profileUserId == null ||
        (_profile != null && !_usingSavedProfile) ||
        (_profileError != null && !_isTemporary(_profileError!))) {
      return;
    }
    if (_profileRequest != null) {
      _refreshAfterRequest = true;
      return;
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
      await student_dashboard.loadLibrary().timeout(
        const Duration(seconds: 15),
      );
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
    if (_usingSavedProfile) {
      setState(() {
        _profile = null;
        _usingSavedProfile = false;
      });
      _resetNavigation(revision);
    }
    if (scope != null) unawaited(_cache.clearScope(scope));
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
      _writeGuard.verified = profile.isApproved;
      if (!profile.canRestoreResidentDashboard) {
        _discardSavedProfile(scope, revision);
      } else if (scope != null) {
        unawaited(_cache.write(scope, _routeCacheKey, profile.toJson()));
      }
      // Keep dashboard code off the sign-in path. The existing account loading
      // and retry states also cover a failed or slow feature download.
      if (isStaffRole(profile.role)) {
        await admin_dashboard.loadLibrary().timeout(
          const Duration(seconds: 15),
        );
      } else if (profile.isApproved) {
        await student_dashboard.loadLibrary().timeout(
          const Duration(seconds: 15),
        );
      }
      if (!_isCurrent(revision)) return;
      setState(() {
        _profile = profile;
        _profileError = null;
        _restoringProfile = false;
        _usingSavedProfile = false;
      });
      _profileState.succeed();
    } catch (error) {
      if (!_isCurrent(revision)) return;
      // Once the server has verified the resident, a feature download
      // failure must not erase their saved data.
      if (verifiedProfile == null && !_isTemporary(error)) {
        _discardSavedProfile(scope, revision);
      }
      setState(() {
        if (!_usingSavedProfile) _profile = null;
        _profileError = error;
      });
      _profileState.fail(error);
    }
  }

  Future<void> _retryProfile() {
    if (_profileRequest case final request?) return request;
    final userId = _profileUserId;
    if (userId == null) return Future<void>.value();
    final revision = _profileRevision;
    return _profileRequest = _loadProfile(userId, _profileScope, revision)
        .whenComplete(() {
          if (!_isCurrent(revision)) return;
          _profileRequest = null;
          final refreshAgain = _refreshAfterRequest;
          _refreshAfterRequest = false;
          if (refreshAgain && _profileError != null) _refreshUnverified();
        });
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    final auth = Supabase.instance.client.auth;
    final signingOutSession = auth.currentSession;
    final revision = _profileRevision;
    setState(() => _signingOut = true);
    try {
      await auth
          .signOut(scope: SignOutScope.local)
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      reportAppError(error, source: 'Account sign out');
      if (mounted &&
          signingOutSession != null &&
          identical(auth.currentSession, signingOutSession)) {
        showAppFailure(
          context,
          error,
          fallback: 'Unable to sign out. Please try again.',
        );
      }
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
    if (_authState.expired || _sessionRecoveryRequired.value) {
      return const Scaffold(
        body: AppFailureView(error: AppSessionExpiredException()),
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
          onRefresh: _retryProfile,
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
          TextButton(
            onPressed: _signingOut ? null : _signOut,
            child: Text(_signingOut ? 'Signing out...' : 'Sign out'),
          ),
        ],
      ),
    );
  }
}
