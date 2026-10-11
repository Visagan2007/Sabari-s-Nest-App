import 'dart:async';
import 'package:flutter/material.dart';
import 'dart:ui';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../shared/lazy_indexed_stack.dart';
import '../shared/account_role.dart';
import '../main.dart'; // To access AppColors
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

  @override
  void initState() {
    super.initState();
    final profile = widget.initialProfile;
    if (profile != null && profile.userId == _supabase.auth.currentUser?.id) {
      _avatarUrl = profile.avatarUrl;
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
              final profile = await _supabase.from('profiles').select('id')
                  .eq('id', user.id).maybeSingle();
              if (mounted && profile == null &&
                  _supabase.auth.currentUser?.id == user.id) {
                await _supabase.auth.signOut();
              }
            } catch (error) {
              debugPrint('Could not verify account deletion: $error');
            }
          });
    }
  }

  @override
  void dispose() {
    _adminSub?.cancel();
    super.dispose();
  }

  void _returnHome() {
    if (!mounted || _currentIndex == 0) return;
    setState(() {
      _currentIndex = 0;
    });
  }

  Future<void> _fetchProfile() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      final res = await _supabase
          .from('profiles')
          .select('avatar_url')
          .eq('id', user.id)
          .maybeSingle();

      if (mounted && res != null) {
        setState(() {
          _avatarUrl = res['avatar_url'] as String?;
        });
      }
    } catch (e) {
      debugPrint('Error fetching avatar: $e');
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
          child: Scaffold(
          extendBody: true,
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        title: Row(
          children: [
            Icon(pageIcon, color: ThemeColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.brand700)),
                Text(pageTitle, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ThemeColors.ink900)),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0, left: 4.0),
            child: BouncingButton(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const StudentProfileScreen()),
                ).then((_) {
                  if (!mounted) return;
                  _returnHome();
                  // Refresh in case they updated their avatar
                  _fetchProfile();
                });
              },
              child: CircleAvatar(
                backgroundColor: ThemeColors.brand700,
                radius: 16,
                backgroundImage: _avatarUrl != null ? NetworkImage(_avatarUrl!) : null,
                child: _avatarUrl == null ? const Icon(Icons.person, color: Colors.white, size: 20) : null,
              ),
            ),
          )
        ],
      ),
      // IndexedStack preserves the state of all child screens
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
          const StudentPaymentsScreen(),
          StudentTicketsScreen(onReturnHome: _returnHome),
          const StudentOutpassScreen(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, bottom: 16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: ThemeColors.isDark 
                      ? Colors.black.withValues(alpha: 0.3) 
                      : ThemeColors.brand700.withValues(alpha: 0.15),
                  blurRadius: 24,
                  spreadRadius: 0,
                  offset: const Offset(0, 8),
                )
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: _buildNavBarContent(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
      }
    );
}

  Widget _buildNavBarContent() {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: ThemeColors.isDark
            ? Colors.black.withValues(alpha: 0.65)
            : const Color.fromARGB(
                124,
                255,
                255,
                255,
              ).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: ThemeColors.isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.white.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildNavItem(Icons.home_outlined, Icons.home, 'Home', 0),
          _buildNavItem(Icons.door_front_door_outlined, Icons.door_front_door, 'My Room', 1),
          _buildNavItem(Icons.payments_outlined, Icons.payments, 'Payments', 2),
          _buildNavItem(Icons.confirmation_number_outlined, Icons.confirmation_number, 'Tickets', 3),
          _buildNavItem(Icons.badge_outlined, Icons.badge, 'Outpass', 4),
        ],
      ),
    );
  }

  Widget _buildNavItem(IconData icon, IconData activeIcon, String label, int index) {
    final isSelected = _currentIndex == index;
    return Expanded(
      child: BouncingButton(
        onTap: () {
          setState(() {
            _currentIndex = index;
          });
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Icon(
                isSelected ? activeIcon : icon,
                color: isSelected 
                    ? (ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700) 
                    : ThemeColors.ink500,
                size: 24,
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              height: isSelected ? 18 : 0,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: isSelected ? 1.0 : 0.0,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700,
                      fontWeight: FontWeight.bold,
                      fontSize: 10,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
