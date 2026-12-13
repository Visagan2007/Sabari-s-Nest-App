import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../shared/navigation/lazy_indexed_stack.dart';
import '../shared/navigation/adaptive_navigation_scaffold.dart';
import '../shared/widgets/app_avatar.dart';
import '../shared/glass/liquid_glass_navigation_bar.dart';
import '../core/services/account_role.dart';
import '../core/network/external_uri.dart';
import '../core/network/app_error_handler.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/services/student_read_cache.dart';
import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import 'student_profile_screen.dart';
import 'student_payments_screen.dart';
import 'student_room_screen.dart';
import 'student_tickets_screen.dart';
import '../features/outpass/student_outpass_screen.dart';
import '../core/state/admin_actions_bus.dart';
import '../shared/widgets/bouncing_button.dart';
import 'student_home_screen.dart';

class StudentDashboardScreen extends StatefulWidget {
  const StudentDashboardScreen({
    super.key,
    this.initialProfile,
    this.accountVerified = true,
  });

  final AccountProfile? initialProfile;
  final bool accountVerified;

  @override
  State<StudentDashboardScreen> createState() => _StudentDashboardScreenState();
}

class _StudentDashboardScreenState extends State<StudentDashboardScreen> {
  final _supabase = Supabase.instance.client;
  String? _avatarUrl;
  int _currentIndex = 0;
  StreamSubscription<AdminAction>? _adminSub;
  late final _profileRefresh = RefreshCoordinator(_loadProfile);

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
      _avatarUrl = parseHttpsUri(profile.avatarUrl)?.toString();
    } else {
      unawaited(_fetchProfile());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _setupAdminChannel();
    });
  }

  @override
  void didUpdateWidget(StudentDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final profile = widget.initialProfile;
    if (!identical(oldWidget.initialProfile, profile) &&
        profile != null &&
        profile.userId == _supabase.auth.currentUser?.id) {
      _avatarUrl = parseHttpsUri(profile.avatarUrl)?.toString();
    }
  }

  void _setupAdminChannel() {
    final user = _supabase.auth.currentUser;
    if (user != null) {
      _adminSub = AdminActionsBus.instance
          .on('user_deleted')
          .where((action) => action.targets(user.id))
          .listen((_) async {
            try {
              // Broadcasts are refresh hints; verify deletion with the server.
              final profile = await _supabase
                  .from('profiles')
                  .select('id')
                  .eq('id', user.id)
                  .maybeSingle()
                  .timeout(StudentReadCache.requestTimeout);
              if (mounted &&
                  profile == null &&
                  _supabase.auth.currentUser?.id == user.id) {
                await _supabase.auth.signOut();
              }
            } catch (error) {
              reportAppError(error, source: 'student.account_deletion');
            }
          });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _profileRefresh.bindTo(context);
  }

  @override
  void dispose() {
    _profileRefresh.dispose();
    _adminSub?.cancel();
    super.dispose();
  }

  void _returnHome() {
    if (!mounted || _currentIndex == 0) return;
    setState(() {
      _currentIndex = 0;
    });
  }

  Future<void> _fetchProfile() => _profileRefresh.refresh();

  Future<void> _loadProfile() async {
    final user = _supabase.auth.currentUser;
    if (!mounted || user == null) return;
    final suppliedProfile = widget.initialProfile;
    try {
      final res = await _supabase
          .from('profiles')
          .select('avatar_url')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(StudentReadCache.requestTimeout);
      if (mounted &&
          _supabase.auth.currentUser?.id == user.id &&
          identical(suppliedProfile, widget.initialProfile)) {
        setState(() {
          _avatarUrl = parseHttpsUri(res?['avatar_url'])?.toString();
        });
      }
    } catch (e) {
      reportAppError(e, source: 'student.avatar');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Bug 4 Fix: Use IndexedStack to preserve tab state instead of rebuilding
    // screens from scratch on every tab switch. This prevents state loss,
    // scroll position resets, and redundant network queries.

    String pageTitle;
    IconData pageIcon;
    switch (_currentIndex) {
      case 1:
        pageTitle = 'My Room';
        pageIcon = Icons.hotel;
        break;
      case 2:
        pageTitle = 'Payments';
        pageIcon = Icons.account_balance_wallet;
        break;
      case 3:
        pageTitle = 'Tickets';
        pageIcon = Icons.confirmation_number;
        break;
      case 4:
        pageTitle = 'Outpass';
        pageIcon = Icons.qr_code_scanner;
        break;
      case 0:
      default:
        pageTitle = 'Home';
        pageIcon = Icons.home;
    }
    return ValueListenableBuilder<bool>(
      valueListenable: isBlackAndWhiteTheme,
      builder: (context, isBw, _) {
        return PopScope(
          canPop: _currentIndex == 0,
          onPopInvokedWithResult: (bool didPop, dynamic result) {
            if (!didPop) _returnHome();
          },
          child: AdaptiveNavigationScaffold(
            extendBody: true,
            backgroundColor: ThemeColors.surface,
            appBar: AppBar(
              toolbarHeight:
                  (MediaQuery.textScalerOf(context).scale(30) * 1.2 + 8).clamp(
                    kToolbarHeight,
                    double.infinity,
                  ),
              backgroundColor: ThemeColors.surface0,
              elevation: 1,
              shadowColor: Colors.black.withValues(alpha: 0.2),
              title: Row(
                children: [
                  Icon(pageIcon, color: ThemeColors.brand700),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Sabari's Nest",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: ThemeColors.brand700,
                          ),
                        ),
                        MotionSwitcher(
                          retainOutgoing: false,
                          child: Text(
                            pageTitle,
                            key: ValueKey(pageTitle),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: ThemeColors.ink900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 16.0, left: 4.0),
                  child: Semantics(
                    label: 'Open profile',
                    child: BouncingButton(
                      onTap: () {
                        Navigator.push(
                          context,
                          MotionPageRoute(
                            builder: (context) => const StudentProfileScreen(),
                          ),
                        ).then((_) {
                          if (!mounted) return;
                          _returnHome();
                          // Refresh in case they updated their avatar
                          _fetchProfile();
                        });
                      },
                      child: SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: AppAvatar(
                            imageUrl: _avatarUrl,
                            backgroundColor: ThemeColors.brand700,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onPrimary,
                            radius: 16,
                            fallbackIcon: Icons.person,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            body: LazyIndexedStack(
              index: _currentIndex,
              children: [
                StudentHomeScreen(
                  initialProfile: widget.initialProfile,
                  onNavigateTab: (index) {
                    setState(() {
                      _currentIndex = index;
                    });
                  },
                  onProfileRefresh: _fetchProfile,
                ),
                const StudentRoomScreen(),
                StudentPaymentsScreen(accountVerified: widget.accountVerified),
                StudentTicketsScreen(onReturnHome: _returnHome),
                const StudentOutpassScreen(),
              ],
            ),
            currentIndex: _currentIndex,
            onDestinationSelected: (index) =>
                setState(() => _currentIndex = index),
            destinations: const [
              LiquidGlassDestination(
                icon: CupertinoIcons.house,
                selectedIcon: CupertinoIcons.house_fill,
                label: 'Home',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.bed_double,
                selectedIcon: CupertinoIcons.bed_double_fill,
                label: 'My Room',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.creditcard,
                selectedIcon: CupertinoIcons.creditcard_fill,
                label: 'Payments',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.ticket,
                selectedIcon: CupertinoIcons.ticket_fill,
                label: 'Tickets',
              ),
              LiquidGlassDestination(
                icon: CupertinoIcons.person_crop_rectangle,
                selectedIcon: CupertinoIcons.person_crop_rectangle_fill,
                label: 'Outpass',
              ),
            ],
          ),
        );
      },
    );
  }
}
