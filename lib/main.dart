import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'student/student_dashboard.dart';
import 'auth/login_screen.dart';
import 'shared/time_service.dart';
import 'admin/admin_dashboard.dart';
import 'shared/onesignal_manager.dart';
import 'shared/account_role.dart';
import 'shared/theme_preferences.dart';
import 'shared/startup_gate.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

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
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
    );
  } catch (error) {
    // Supabase can mark its singleton initialized before auth storage finishes.
    // Reset a failed attempt so Retry does not reuse a partially ready client.
    try {
      await Supabase.instance.dispose();
    } catch (cleanupError) {
      debugPrint('Could not reset account initialization: $cleanupError');
    }
    rethrow;
  }
}

void _initializeBackgroundServices() {
  unawaited(TimeService.init());
  unawaited(
    OneSignalManager().initialize('f38e6d7c-22d3-4f98-959a-e529419b6829'),
  );
}

class AppColors {
  static const Color surface = Color(0xFFFCF9F8);
  static const Color surface0 = Color(0xFFFFFFFF);
  static const Color surfaceContainerLow = Color(0xFFF6F3F2);
  static const Color surfaceContainer = Color(0xFFF0EDED);
  static const Color surface50 = Color(0xFFF8FAF9);
  static const Color surface100 = Color(0xFFF1F5F3);

  static const Color brand700 = Color(0xFF3A655B);
  static const Color brand600 = Color(0xFF4C786D);
  static const Color brand100 = Color(0xFFDDEBE7);

  static const Color mint500 = Color(0xFF83BBAE);
  static const Color mint100 = Color(0xFFE8F3F0);

  static const Color pink400 = Color(0xFFF5B3B5);
  static const Color pink100 = Color(0xFFFCE8E9);
  static const Color statusDanger = Color(0xFFC76565);
  static const Color statusWarning = Color(0xFFD59B27);
  static const Color warningBg = Color(0xFFFEF7E8);

  static const Color accentYellow = Color(0xFFE5A92A);
  static const Color statusInfo = Color(0xFF5B8FA8);
  static const Color secondary = Color(0xFF30685D);
  static const Color tertiary = Color(0xFF67383B);
  static const Color borderCard = Color(0xFFE6ECE9);

  static const Color ink900 = Color(0xFF202020);
  static const Color ink700 = Color(0xFF3F4542);
  static const Color ink500 = Color(0xFF6E7672);
  static const Color ink300 = Color(0xFFB8BFBC);
}

// Global Theme Variables (used across multiple files)
final ValueNotifier<bool> isBlackAndWhiteTheme = ValueNotifier<bool>(
  WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark,
);
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
final ThemePreferences _themePreferences = ThemePreferences();

void updateTheme() {
  if (appThemeMode.value == ThemeMode.system) {
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    isBlackAndWhiteTheme.value = brightness == Brightness.dark;
  } else {
    isBlackAndWhiteTheme.value = appThemeMode.value == ThemeMode.dark;
  }
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class HostelAdminApp extends StatefulWidget {
  const HostelAdminApp({super.key});

  @override
  State<HostelAdminApp> createState() => _HostelAdminAppState();
}

class _HostelAdminAppState extends State<HostelAdminApp>
    with WidgetsBindingObserver {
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
          title: 'Sabari\'s Nest',
          themeMode: currentMode,
          theme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: AppColors.surface,
            fontFamily: 'Inter',
            colorScheme: ColorScheme.fromSeed(
              seedColor: AppColors.brand700,
              surface: AppColors.surface0,
              primary: AppColors.brand700,
            ),
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: <TargetPlatform, PageTransitionsBuilder>{
                TargetPlatform.android: ZoomPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.windows: ZoomPageTransitionsBuilder(),
                TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.linux: ZoomPageTransitionsBuilder(),
              },
            ),
          ),
          darkTheme: ThemeData.dark().copyWith(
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

  Future<AccountProfile> _loadProfile(String userId) {
    return loadAccountProfile(
      Supabase.instance.client,
      userId,
      timeout: const Duration(seconds: 10),
    );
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
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session =
            snapshot.data?.session ??
            Supabase.instance.client.auth.currentSession;
        if (session != null) {
          final userId = session.user.id;
          if (_profileUserId != userId) {
            _profileUserId = userId;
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
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }

              if (profileSnapshot.hasError || profileSnapshot.data == null) {
                return Scaffold(
                  body: Center(child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Unable to load your account. Please try again.'),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () {
                          final profileFuture = _loadProfile(userId);
                          setState(() {
                            _profileFuture = profileFuture;
                          });
                        },
                        child: const Text('Retry'),
                      ),
                      TextButton(
                        onPressed: () => Supabase.instance.client.auth.signOut(),
                        child: const Text('Sign out'),
                      ),
                    ],
                  )),
                );
              }

              final profile = profileSnapshot.data!;
              return isStaffRole(profile.role)
                  ? AdminDashboardScreen(key: ValueKey(userId))
                  : StudentDashboardScreen(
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

  static Color get surface => isDark ? const Color(0xFF131514) : AppColors.surface;
  static Color get surface0 => isDark ? const Color(0xFF131514) : AppColors.surface0;
  static Color get surfaceContainerLow => isDark ? const Color(0xFF19221E) : AppColors.surfaceContainerLow;
  static Color get surfaceContainer => isDark ? const Color(0xFF19221E) : AppColors.surfaceContainer;
  static Color get surface50 => isDark ? const Color(0xFF19221E) : AppColors.surface50;
  static Color get surface100 => isDark ? const Color(0xFF19221E) : AppColors.surface100;
  
  static Color get brand700 => isDark ? const Color(0xFF81C784) : AppColors.brand700;
  static Color get brand600 => isDark ? const Color(0xFF66BB6A) : AppColors.brand600;
  static Color get brand100 => isDark ? const Color(0xFF121A18) : AppColors.brand100;

  static Color get mint500 => isDark ? const Color(0xFF81C784) : AppColors.mint500;
  static Color get mint100 => isDark ? const Color(0xFF121A18) : AppColors.mint100;

  static Color get pink400 => isDark ? const Color(0xFFE57373) : AppColors.pink400;
  static Color get pink100 => isDark ? const Color(0xFF3E1C1F) : AppColors.pink100;
  
  static Color get statusDanger => isDark ? const Color(0xFFEF5350) : AppColors.statusDanger;
  static Color get statusWarning => isDark ? const Color(0xFFFFCA28) : AppColors.statusWarning;
  static Color get warningBg => isDark ? const Color(0xFF332A1C) : AppColors.warningBg;

  static Color get accentYellow => isDark ? const Color(0xFFFFD54F) : AppColors.accentYellow;
  static Color get statusInfo => isDark ? const Color(0xFF64B5F6) : AppColors.statusInfo;
  
  static Color get secondary => isDark ? const Color(0xFF81C784) : AppColors.secondary;
  static Color get tertiary => isDark ? const Color(0xFFE57373) : AppColors.tertiary;
  static Color get borderCard => isDark ? Colors.white.withValues(alpha: 0.12) : AppColors.borderCard;

  static Color get ink900 => isDark ? const Color(0xFFE0E0E0) : AppColors.ink900;
  static Color get ink700 => isDark ? const Color(0xFFBDBDBD) : AppColors.ink700;
  static Color get ink500 => isDark ? const Color(0xFF9E9E9E) : AppColors.ink500;
  static Color get ink300 => isDark ? const Color(0xFF757575) : AppColors.ink300;
  
  static Color get cardColor => isDark ? const Color(0xFF19221E) : Colors.white;

}
