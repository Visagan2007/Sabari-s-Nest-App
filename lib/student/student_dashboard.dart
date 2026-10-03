import 'package:flutter/material.dart';
import 'dart:ui';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart'; // To access AppColors
import 'student_profile_screen.dart';
import '../features/mess_menu_card.dart'; // Ensure correct import
import 'student_payments_screen.dart';
import 'student_room_screen.dart';
import 'student_tickets_screen.dart';
import '../features/student_outpass_screen.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import 'dart:async';
import '../shared/frosted_glass_card.dart';

class StudentDashboardScreen extends StatefulWidget {
  const StudentDashboardScreen({super.key});

  @override
  State<StudentDashboardScreen> createState() => _StudentDashboardScreenState();
}

class _StudentDashboardScreenState extends State<StudentDashboardScreen> {
  final _supabase = Supabase.instance.client;
  String _firstName = 'Student';
  String? _avatarUrl;
  String? _roomNo;
  String? _bedNo;
  int? _amountDue;
  String? _rentMonth;
  String? _dueDateStr;
  String? _rentStatus;
  
  bool _isLoading = true;
  
  int _currentIndex = 0;
  RealtimeChannel? _adminChannel;

  @override
  void initState() {
    super.initState();
    _fetchProfileAndRent();
    _setupAdminChannel();
    
  }

  void _setupAdminChannel() {
    final user = _supabase.auth.currentUser;
    if (user != null) {
      _adminChannel = _supabase.channel('admin_actions');
      _adminChannel!.onBroadcast(
        event: 'user_deleted',
        callback: (payload) {
          if (payload['user_id'] == user.id) {
            _supabase.auth.signOut();
          }
        },
      ).onBroadcast(
        event: 'rent_updated',
        callback: (payload) {
          if (payload['user_id'] == user.id || payload['user_id'] == '*') {
            _fetchProfileAndRent();
          }
        },
      ).subscribe();
    }
  }

  @override
  void dispose() {
    if (_adminChannel != null) {
      _supabase.removeChannel(_adminChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchProfileAndRent() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      // Concurrent fetch: profile + rent (was sequential ~2x RTT)
      final results = await Future.wait([
        _supabase.from('profiles').select('name, avatar_url, room_no, bed_no').eq('id', user.id).maybeSingle(),
        _supabase.from('rent_ledger').select('status, amount_due, amount_paid, month_year, due_date, created_at').eq('resident_id', user.id).order('created_at', ascending: false),
      ]);
      final res = results[0] as Map<String, dynamic>?;
      final rentRes = results[1] as List;

      if (mounted && res != null) {
        setState(() {
          if (res['name'] != null) {
            final fullName = res['name'] as String;
            _firstName = fullName.split(' ')[0];
          }
          if (res['avatar_url'] != null) {
            _avatarUrl = res['avatar_url'] as String;
          }
          if (res['room_no'] != null) {
            _roomNo = res['room_no'] as String;
          }
          if (res['bed_no'] != null) {
            _bedNo = res['bed_no'] as String;
          }
        });
      }
      
      if (mounted && rentRes.isNotEmpty) {
        setState(() {
          int totalDue = 0;
          Map<String, dynamic>? latestUnpaid;
          
          for (var inv in rentRes) {
            if (inv['status'] != 'paid') {
              totalDue += ((inv['amount_due'] as num?)?.toInt() ?? 0) - ((inv['amount_paid'] as num?)?.toInt() ?? 0);
              latestUnpaid ??= inv;
            }
          }
          
          final displayInv = latestUnpaid ?? rentRes.first;
          
          _amountDue = totalDue > 0 ? totalDue : (displayInv['amount_due'] as int?);
          _rentMonth = displayInv['month_year'] as String?;
          _rentStatus = totalDue > 0 ? 'pending' : 'paid';
          
          if (displayInv['due_date'] != null) {
            final due = DateTime.parse(displayInv['due_date']);
            final diff = due.difference(TimeService.now()).inDays;
            if (diff < 0) {
              _dueDateStr = 'Overdue by ${-diff} days';
            } else if (diff == 0) {
              _dueDateStr = 'Due today';
            } else {
              _dueDateStr = 'Due in $diff days';
            }
          }
        });
      } // Restore missing brace
      
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching data: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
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
        pageTitle = 'Complaints';
        pageIcon = Icons.support_agent;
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
        return Scaffold(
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
                  // Refresh in case they updated their avatar or room
                  _fetchProfileAndRent();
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
      // Bug 4 Fix: IndexedStack preserves the state of all child screens
      body: IndexedStack(
        index: _currentIndex,
        children: [
          _buildHomeBody(),
          const StudentRoomScreen(),
          const StudentPaymentsScreen(),
          const StudentTicketsScreen(),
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
          _buildNavItem(Icons.support_agent_outlined, Icons.support_agent, 'Complaints', 3),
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
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: isSelected 
                    ? (ThemeColors.isDark ? ThemeColors.mint500.withValues(alpha: 0.15) : ThemeColors.brand700.withValues(alpha: 0.15))
                    : (ThemeColors.isDark ? ThemeColors.mint500.withValues(alpha: 0.0) : ThemeColors.brand700.withValues(alpha: 0.0)),
                borderRadius: BorderRadius.circular(20),
              ),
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

  Widget _buildMicroBadge(String text, Color bgColor, Color textColor, IconData icon, Color iconColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: textColor)),
        ],
      ),
    );
  }

  Widget _buildHomeBody() {
    final now = TimeService.now();
    final hour = now.hour;
    String greeting;
    if (hour < 12) {
      greeting = 'Good morning';
    } else if (hour < 17) {
      greeting = 'Good afternoon';
    } else {
      greeting = 'Good evening';
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.only(left: 20.0, right: 20.0, top: 20.0, bottom: 120.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Greeting & Room Info
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$greeting, $_firstName! 🌸', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: ThemeColors.ink900, letterSpacing: -0.5)),
                    const SizedBox(height: 4),
                    Text(
                      _roomNo != null && _bedNo != null ? 'Room $_roomNo • Bed $_bedNo' : 'Room not assigned yet',
                      style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          
          // Micro Badges
          Row(
            children: [
              _buildMicroBadge('Resident Active', ThemeColors.mint100, ThemeColors.brand700, Icons.check_circle, ThemeColors.brand700),
              const SizedBox(width: 8),
              _buildMicroBadge('Curfew: 8:30 PM', ThemeColors.surfaceContainer, ThemeColors.ink700, Icons.nightlight, ThemeColors.statusWarning),
            ],
          ),
          const SizedBox(height: 24),
          
          // UPI Rent Card
          _buildRentCard(context),
          const SizedBox(height: 28),
          
          
          // Tomorrow's Mess Plan Button
          BouncingButton(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const MessMealPlanScreen()),
              );
            },
            child: FrostedGlassCard(
              borderRadius: 20,
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Container(
                    padding: EdgeInsets.all(12),
                    decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.restaurant_menu, color: ThemeColors.brand700, size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Mess Meal Plan", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
                        const SizedBox(height: 4),
                        Text("Tap here to opt-in or view your meals", style: TextStyle(fontSize: 12, color: ThemeColors.ink500)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: ThemeColors.ink500),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRentCard(BuildContext context) {
    if (_isLoading) {
      // Skeleton loader for Rent Card to improve LCP
      return FrostedGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        child: SizedBox(
          height: 160,
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(height: 14, width: 150, color: Colors.black12),
              const SizedBox(height: 8),
              Container(height: 24, width: 200, color: Colors.black12),
              const Spacer(),
              Container(height: 48, width: double.infinity, decoration: BoxDecoration(color: Colors.black12, borderRadius: BorderRadius.circular(12))),
            ],
          ),
        ),
      );
    }

    if (_amountDue == null) {
      return const SizedBox.shrink(); // Hide if no rent due
    }
    
    return BouncingButton(
      onTap: () {
        setState(() {
          _currentIndex = 2;
        });
      },
      child: FrostedGlassCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
      gradient: LinearGradient(
        colors: ThemeColors.isDark 
            ? [const Color(0xFF19221E), const Color(0xFF19221E)] 
            : [const Color(0xFF3A655B).withValues(alpha: 0.88), const Color(0xFF4C786D).withValues(alpha: 0.88)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(
        color: ThemeColors.isDark ? const Color(0xFF283630) : Colors.white.withValues(alpha: 0.25),
        width: 1.0,
      ),
      boxShadow: [
        BoxShadow(
          color: ThemeColors.isDark ? Colors.black.withValues(alpha: 0.5) : const Color(0xFF3A655B).withValues(alpha: 0.3),
          blurRadius: 16,
          offset: const Offset(0, 6),
        )
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("SABARI'S NEST DUES", style: TextStyle(color: ThemeColors.isDark ? ThemeColors.brand700 : ThemeColors.mint500, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1)),
                  const SizedBox(height: 2),
                  Text("$_rentMonth Rent", style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              if (_rentStatus != 'paid')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: ThemeColors.pink100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_dueDateStr ?? 'Due Soon', style: TextStyle(color: ThemeColors.statusDanger, fontWeight: FontWeight.bold, fontSize: 11)),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text('PAID', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                )
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('₹${_rentStatus == 'paid' ? 0 : _amountDue}', style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold, letterSpacing: -1)),
              const Padding(
                padding: EdgeInsets.only(bottom: 6.0, left: 4.0),
                child: Text('/ month', style: TextStyle(color: Colors.white70, fontSize: 14)),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (_rentStatus != 'paid')
            BouncingButton(
              onTap: () {},
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: null, // Disabled so BouncingButton handles the tap
                  icon: Icon(Icons.bolt, color: ThemeColors.statusWarning),
                  label: const Text('Pay via UPI / GPay', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  style: ElevatedButton.styleFrom(
                    disabledBackgroundColor: ThemeColors.isDark ? ThemeColors.brand700 : Colors.white,
                    disabledForegroundColor: ThemeColors.isDark ? const Color(0xFF121A18) : const Color(0xFF3A655B),
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: null,
                icon: Icon(Icons.check_circle, color: ThemeColors.isDark ? Colors.white54 : ThemeColors.brand700.withValues(alpha: 0.5)),
                label: const Text('Payment Successful', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                style: ElevatedButton.styleFrom(
                  disabledBackgroundColor: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.1) : ThemeColors.surface100,
                  disabledForegroundColor: ThemeColors.isDark ? Colors.white54 : ThemeColors.brand700.withValues(alpha: 0.5),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            )
        ],
      ),
    ));
  }


}
