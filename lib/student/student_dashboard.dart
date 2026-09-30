import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart'; // To access AppColors
import 'student_profile_screen.dart';
import 'mess_menu_card.dart'; // Ensure correct import
import 'student_payments_screen.dart';
import 'student_room_screen.dart';
import 'student_complaints_screen.dart';
import 'student_outpass_screen.dart';
import 'bouncing_button.dart';
import 'time_service.dart';
import 'dart:async';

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
    if (user != null) {
      try {
        final res = await _supabase.from('profiles').select('name, avatar_url, room_no, bed_no').eq('id', user.id).maybeSingle();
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
        
        // Fetch rent
        final rentRes = await _supabase.from('rent_ledger').select().eq('resident_id', user.id).order('created_at', ascending: false).limit(1).maybeSingle();
        if (mounted && rentRes != null) {
          setState(() {
            _amountDue = rentRes['amount_due'] as int?;
            _rentMonth = rentRes['month_year'] as String?;
            _rentStatus = rentRes['status'] as String?;
            
            if (rentRes['due_date'] != null) {
              final due = DateTime.parse(rentRes['due_date']);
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
        }
      } catch (e) {
        debugPrint('Error fetching data: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget currentBody;
    switch (_currentIndex) {
      case 1:
        currentBody = const StudentRoomScreen();
        break;
      case 2:
        currentBody = const StudentPaymentsScreen();
        break;
      case 3:
        currentBody = const StudentComplaintsScreen();
        break;
      case 4:
        currentBody = const StudentOutpassScreen();
        break;
      case 0:
      default:
        currentBody = _buildHomeBody();
    }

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

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        title: Row(
          children: [
            Icon(pageIcon, color: AppColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.brand700)),
                Text(pageTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink900)),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_outlined, color: AppColors.ink700),
            onPressed: () {},
          ),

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
                backgroundColor: AppColors.brand700,
                radius: 16,
                backgroundImage: _avatarUrl != null ? NetworkImage(_avatarUrl!) : null,
                child: _avatarUrl == null ? const Icon(Icons.person, color: Colors.white, size: 20) : null,
              ),
            ),
          )
        ],
      ),
      body: currentBody,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, -4),
            )
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (index) {
            setState(() {
              _currentIndex = index;
            });
          },
          backgroundColor: Colors.white,
          selectedItemColor: AppColors.brand700,
          unselectedItemColor: AppColors.ink500,
          type: BottomNavigationBarType.fixed,
          selectedFontSize: 11,
          unselectedFontSize: 11,
          selectedLabelStyle: const TextStyle(fontWeight: FontWeight.bold),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined),
              activeIcon: Icon(Icons.home),
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.door_front_door_outlined),
              activeIcon: Icon(Icons.door_front_door),
              label: 'My Room',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.payments_outlined),
              activeIcon: Icon(Icons.payments),
              label: 'Payments',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.support_agent_outlined),
              activeIcon: Icon(Icons.support_agent),
              label: 'Complaints',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.badge_outlined),
              activeIcon: Icon(Icons.badge),
              label: 'Outpass',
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
      padding: const EdgeInsets.all(20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Greeting & Room Info
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$greeting, $_firstName! 🌸', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.ink900, letterSpacing: -0.5)),
                  const SizedBox(height: 4),
                  Text(
                    _roomNo != null && _bedNo != null ? 'Room $_roomNo • Bed $_bedNo' : 'Room not assigned yet',
                    style: const TextStyle(fontSize: 13, color: AppColors.ink500),
                  ),
                ],
              ),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.pink100,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(Icons.hotel, color: AppColors.statusDanger),
              )
            ],
          ),
          const SizedBox(height: 16),
          
          // Micro Badges
          Row(
            children: [
              _buildMicroBadge('Resident Active', AppColors.mint100, AppColors.brand700, Icons.check_circle, AppColors.brand700),
              const SizedBox(width: 8),
              _buildMicroBadge('Curfew: 8:30 PM', AppColors.surfaceContainer, AppColors.ink700, Icons.nightlight, AppColors.statusWarning),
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
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.surface0,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.surfaceContainer),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.02),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  )
                ]
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.restaurant_menu, color: AppColors.brand700, size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text("Mess Meal Plan", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                        const SizedBox(height: 4),
                        const Text("Tap here to opt-in or view your meals", style: TextStyle(fontSize: 12, color: AppColors.ink500)),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.ink500),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRentCard(BuildContext context) {
    if (_amountDue == null) {
      return const SizedBox.shrink(); // Hide if no rent due
    }
    
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.brand700, AppColors.brand600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.brand700.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          )
        ]
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("SABARI'S NEST DUES", style: TextStyle(color: AppColors.mint100, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1)),
                  const SizedBox(height: 2),
                  Text("$_rentMonth Rent", style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              if (_rentStatus != 'paid')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.pink100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(_dueDateStr ?? 'Due Soon', style: const TextStyle(color: AppColors.statusDanger, fontWeight: FontWeight.bold, fontSize: 11)),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.mint100,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text('PAID', style: TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold, fontSize: 11)),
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
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.bolt, color: AppColors.statusWarning),
                label: const Text('Pay via UPI / GPay', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.brand700,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.check_circle, color: AppColors.brand700),
                label: const Text('Payment Successful', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppColors.brand700)),
                style: ElevatedButton.styleFrom(
                  disabledBackgroundColor: Colors.white.withValues(alpha: 0.9),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            )
        ],
      ),
    );
  }


}
