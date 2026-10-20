import 'dart:async';

import 'core/motion.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'student/student_dashboard.dart' deferred as student_dashboard;
import 'auth/login_screen.dart';
import 'auth/pending_approval_screen.dart';
import 'shared/time_service.dart';
import 'admin/admin_dashboard.dart' deferred as admin_dashboard;
import 'shared/onesignal_manager.dart';
import 'shared/account_role.dart';
import 'shared/theme_preferences.dart';
import 'shared/startup_gate.dart';
import 'shared/app_error_handler.dart';
import 'shared/external_uri.dart';
import 'shared/secure_auth_storage.dart';
import 'shared/app_connectivity.dart';
import 'shared/app_failure.dart';
import 'shared/app_state_widgets.dart';
import 'shared/auth_session_state.dart';
import 'shared/load_state.dart';

import 'package:flutter/foundation.dart' show kIsWeb;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installAppErrorHandlers();

  // Only local preferences precede the first frame, so the saved theme is
  // applied before drawing. Network and notification work must not hold it up.
  appThemeMode.value = await _themePreferences.load();
  updateTheme();
  appThemeMode.addListener(() {
    updateTheme();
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

  try {
    final accountUri = parseHttpsUri(supabaseUrl);
    if (accountUri == null || supabaseAnonKey.isEmpty) {
      throw StateError('Account configuration is unavailable.');
    }
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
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

class AppColors {
  static const Color surface = Color(0xFFFCF9F8);
  static const Color surface0 = Color(0xFFFFFFFF);
  static const Color surfaceContainer = Color(0xFFF0EDED);
  static const Color surface50 = Color(0xFFF8FAF9);
  static const Color surface100 = Color(0xFFF1F5F3);

  static const Color brand700 = Color(0xFF3A655B);
  static const Color brand600 = Color(0xFF4C786D);
  static const Color brand100 = Color(0xFFDDEBE7);

  static const Color mint500 = Color(0xFF83BBAE);
  static const Color mint100 = Color(0xFFE8F3F0);

  static const Color pink100 = Color(0xFFFCE8E9);
  static const Color statusDanger = Color(0xFFC76565);
  static const Color statusWarning = Color(0xFFD59B27);
  static const Color warningBg = Color(0xFFFEF7E8);

  static const Color accentYellow = Color(0xFFE5A92A);
  static const Color statusInfo = Color(0xFF5B8FA8);
  static const Color tertiary = Color(0xFF67383B);
  static const Color borderCard = Color(0xFFE6ECE9);

  static const Color ink900 = Color(0xFF202020);
  static const Color ink700 = Color(0xFF3F4542);
  static const Color ink500 = Color(0xFF6E7672);
  static const Color ink300 = Color(0xFFB8BFBC);
}

// Global Theme Variables (used across multiple files)
final ValueNotifier<bool> isBlackAndWhiteTheme = ValueNotifier<bool>(
  WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.dark,
);
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier<ThemeMode>(
  ThemeMode.system,
);
final ThemePreferences _themePreferences = ThemePreferences();

void updateTheme() {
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
    try {
      await Supabase.instance.client.auth
          .signOut(scope: SignOutScope.local)
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      reportAppError(error, source: 'Session recovery');
      // Local sign-out precedes the network request. If local removal worked,
      // AuthGate is already showing sign-in and a network failure is harmless.
      final context = appNavigatorKey.currentContext;
      if (Supabase.instance.client.auth.currentSession != null &&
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
    if (appThemeMode.value == ThemeMode.system) updateTheme();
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
    return ValueListenableBuilder<ThemeMode>(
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
          themeMode: currentMode,
          themeAnimationDuration: AppMotion.durationOf(
            context,
            AppMotion.standard,
          ),
          themeAnimationCurve: AppMotion.move,
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: AppColors.surface,
            fontFamily: 'Inter',
            colorScheme: ColorScheme.fromSeed(
              seedColor: AppColors.brand700,
              surface: AppColors.surface0,
              primary: AppColors.brand700,
            ),
            pageTransitionsTheme: AppMotion.pageTransitions,
          ),
          darkTheme: ThemeData.dark().copyWith(
            pageTransitionsTheme: AppMotion.pageTransitions,
            scaffoldBackgroundColor: const Color(0xFF131514),
            colorScheme: ColorScheme.fromSeed(
              seedColor: AppColors.brand700,
              surface: const Color(0xFF131514),
              primary: AppColors.brand700,
              brightness: Brightness.dark,
            ),
          ),
          home: StartupGate(
            initialize: _initializeAccountServices,
            onReady: _initializeBackgroundServices,
            builder: (_) => const AuthGate(),
          ),
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? _profileUserId;
  Future<AccountProfile>? _profileFuture;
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
  }

  void _authChanged() {
    if (_authState.session == null) _sessionRecoveryRequired.value = false;
    if (_authState.session?.user.id != _profileUserId ||
        _authState.expired ||
        _sessionRecoveryRequired.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
        }
      });
    }
  }

  @override
  void dispose() {
    _authState.removeListener(_authChanged);
    _sessionRecoveryRequired.removeListener(_authChanged);
    _authState.dispose();
    _profileState.dispose();
    super.dispose();
  }

  Future<AccountProfile> _loadProfile(String userId) async {
    _profileState.begin();
    try {
      final profile = await loadAccountProfile(
        Supabase.instance.client,
        userId,
        timeout: const Duration(seconds: 10),
      );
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
      if (mounted && _profileUserId == userId) _profileState.succeed();
      return profile;
    } catch (error) {
      if (mounted && _profileUserId == userId) _profileState.fail(error);
      rethrow;
    }
  }

  Future<void> _retryProfile() async {
    if (_profileState.isLoading) return;
    final userId = _profileUserId;
    if (userId == null) return;
    final future = _loadProfile(userId);
    setState(() => _profileFuture = future);
    // FutureBuilder owns rendering the error; the retry button must complete.
    try {
      await future;
    } catch (_) {}
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await Supabase.instance.client.auth.signOut().timeout(
        const Duration(seconds: 10),
      );
    } catch (error) {
      reportAppError(error, source: 'Account sign out');
      if (mounted && Supabase.instance.client.auth.currentSession != null) {
        showAppFailure(
          context,
          error,
          fallback: 'Unable to sign out. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  void _resetNavigation(String? userId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _profileUserId == userId) {
        appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_authState, _sessionRecoveryRequired]),
      builder: (context, _) {
        if (_authState.expired || _sessionRecoveryRequired.value) {
          return const Scaffold(
            body: AppFailureView(error: AppSessionExpiredException()),
          );
        }
        final session = _authState.session;
        if (session != null) {
          final userId = session.user.id;
          if (_profileUserId != userId) {
            _profileUserId = userId;
            _profileState.reset();
            _profileFuture = _loadProfile(userId);
            _resetNavigation(userId);
          }

          // Set OneSignal external user ID (deduped inside the manager).
          OneSignalManager().login(userId);

          return FutureBuilder<AccountProfile>(
            key: ValueKey(userId),
            future: _profileFuture,
            builder: (context, profileSnapshot) {
              if (profileSnapshot.connectionState != ConnectionState.done) {
                return Scaffold(
                  body: AnimatedBuilder(
                    animation: _profileState,
                    builder: (context, _) => AppLoadingState(
                      label: 'Opening your account...',
                      slow: _profileState.isSlow,
                    ),
                  ),
                );
              }

              if (profileSnapshot.hasError || profileSnapshot.data == null) {
                return Scaffold(
                  body: Column(
                    children: [
                      Expanded(
                        child: AppFailureView(
                          error:
                              profileSnapshot.error ??
                              StateError('Missing profile'),
                          onRetry: _retryProfile,
                          fallback:
                              'Unable to load your account. Please try again.',
                        ),
                      ),
                      TextButton(
                        onPressed: _signingOut ? null : _signOut,
                        child: Text(
                          _signingOut ? 'Signing out...' : 'Sign out',
                        ),
                      ),
                    ],
                  ),
                );
              }

              final profile = profileSnapshot.data!;
              if (isStaffRole(profile.role)) {
                return admin_dashboard.AdminDashboardScreen(
                  key: ValueKey(userId),
                );
              }
              if (!profile.isApproved) {
                return PendingApprovalScreen(
                  profile: profile,
                  onSignOut: _signOut,
                  onRefresh: _retryProfile,
                );
              }
              return student_dashboard.StudentDashboardScreen(
                key: ValueKey(userId),
                initialProfile: profile,
              );
            },
          );
        } else {
          if (_profileUserId != null) _resetNavigation(null);
          _profileUserId = null;
          _profileFuture = null;
          // Clear OneSignal external user ID on logout (deduped)
          OneSignalManager().logout();

          return const LoginScreen();
        }
      },
    );
  }
}

class ThemeColors {
  static bool get isDark => isBlackAndWhiteTheme.value;

  static Color get surface =>
      isDark ? const Color(0xFF131514) : AppColors.surface;
  static Color get surface0 =>
      isDark ? const Color(0xFF131514) : AppColors.surface0;
  static Color get surfaceContainer =>
      isDark ? const Color(0xFF19221E) : AppColors.surfaceContainer;
  static Color get surface50 =>
      isDark ? const Color(0xFF19221E) : AppColors.surface50;
  static Color get surface100 =>
      isDark ? const Color(0xFF19221E) : AppColors.surface100;

  static Color get brand700 =>
      isDark ? const Color(0xFF81C784) : AppColors.brand700;
  static Color get brand600 =>
      isDark ? const Color(0xFF66BB6A) : AppColors.brand600;
  static Color get brand100 =>
      isDark ? const Color(0xFF121A18) : AppColors.brand100;

  static Color get mint500 =>
      isDark ? const Color(0xFF81C784) : AppColors.mint500;
  static Color get mint100 =>
      isDark ? const Color(0xFF121A18) : AppColors.mint100;

  static Color get pink100 =>
      isDark ? const Color(0xFF3E1C1F) : AppColors.pink100;

  static Color get statusDanger =>
      isDark ? const Color(0xFFEF5350) : AppColors.statusDanger;
  static Color get statusWarning =>
      isDark ? const Color(0xFFFFCA28) : AppColors.statusWarning;
  static Color get warningBg =>
      isDark ? const Color(0xFF332A1C) : AppColors.warningBg;

  static Color get accentYellow =>
      isDark ? const Color(0xFFFFD54F) : AppColors.accentYellow;
  static Color get statusInfo =>
      isDark ? const Color(0xFF64B5F6) : AppColors.statusInfo;

  static Color get tertiary =>
      isDark ? const Color(0xFFE57373) : AppColors.tertiary;
  static Color get borderCard =>
      isDark ? Colors.white.withValues(alpha: 0.12) : AppColors.borderCard;

  static Color get ink900 =>
      isDark ? const Color(0xFFE0E0E0) : AppColors.ink900;
  static Color get ink700 =>
      isDark ? const Color(0xFFBDBDBD) : AppColors.ink700;
  static Color get ink500 =>
      isDark ? const Color(0xFF9E9E9E) : AppColors.ink500;
  static Color get ink300 =>
      isDark ? const Color(0xFF757575) : AppColors.ink300;

  static Color get cardColor => isDark ? const Color(0xFF19221E) : Colors.white;
}
