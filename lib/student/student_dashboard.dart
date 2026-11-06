import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../shared/lazy_indexed_stack.dart';
import '../shared/adaptive_navigation_scaffold.dart';
import '../shared/app_avatar.dart';
import '../shared/liquid_glass_navigation_bar.dart';
import '../shared/account_role.dart';
import '../shared/external_uri.dart';
import '../shared/app_error_handler.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/app_failure.dart';
import '../shared/app_state_widgets.dart';
import '../shared/load_state.dart';
import '../core/motion.dart';
import '../core/app_theme.dart';
import 'student_profile_screen.dart';
import 'student_payments_screen.dart';
import 'student_room_screen.dart';
import 'student_tickets_screen.dart';
import '../features/student_outpass_screen.dart';
import '../shared/admin_actions_bus.dart';
import '../shared/bouncing_button.dart';
import 'student_home_screen.dart';

class StudentDashboardScreen extends StatefulWidget {
  const StudentDashboardScreen({super.key, this.initialProfile});

  final AccountProfile? initialProfile;

  @override
  State<StudentDashboardScreen> createState() => _StudentDashboardScreenState();
}

class _StudentDashboardScreenState extends State<StudentDashboardScreen> {
  final _supabase = Supabase.instance.client;
  String? _avatarUrl;
  int _currentIndex = 0;
  StreamSubscription<AdminAction>? _adminSub;
  late final _profileRefresh = RefreshCoordinator(_loadProfile);
  final _profileLoad = LoadStateController();

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
      _avatarUrl = parseHttpsUri(profile.avatarUrl)?.toString();
      _profileLoad.seed();
    } else {
      _fetchProfile();
    }
    _setupAdminChannel();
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
                  .maybeSingle();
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
    _profileLoad.dispose();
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
    if (!mounted) return;
    _profileLoad.begin();
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _avatarUrl = null;
      _profileLoad.fail(const AppSessionExpiredException());
      return;
    }
    try {
      final res = await _supabase
          .from('profiles')
          .select('avatar_url')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (mounted) {
        if (_supabase.auth.currentUser?.id != user.id) {
          throw const AppSessionExpiredException();
        }
        if (res == null) throw const AppPermissionDeniedException();
        setState(() {
          _avatarUrl = parseHttpsUri(res['avatar_url'])?.toString();
        });
        _profileLoad.succeed();
      }
    } catch (e) {
      reportAppError(e, source: 'student.avatar');
      if (mounted) {
        _profileLoad.fail(e);
        if (!_profileLoad.hasLoaded) setState(() => _avatarUrl = null);
      }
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
        pageTitle = 'Payment';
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
                            foregroundColor: Colors.white,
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
            // IndexedStack preserves the state of all child screens
            body: LoadStateView(
              state: _profileLoad,
              onRetry: _fetchProfile,
              loadingLabel: 'Loading profile…',
              showCachedBanner: false,
              child: LazyIndexedStack(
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
                  const StudentPaymentsScreen(),
                  StudentTicketsScreen(onReturnHome: _returnHome),
                  const StudentOutpassScreen(),
                ],
              ),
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
