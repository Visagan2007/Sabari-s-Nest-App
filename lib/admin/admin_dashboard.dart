import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../shared/lazy_indexed_stack.dart';
import '../main.dart';
import '../shared/admin_actions_bus.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../student/payments/payments_models.dart';
import '../features/mess_management_screen.dart';
import '../features/student_outpass_screen.dart';
import '../student/student_profile_screen.dart';
import 'admin_tickets_screen.dart';
import 'manage_users_screen.dart';
import 'rent_ledger_screen.dart' as rent;
import 'room_matrix_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  int _occupiedBeds = 0;
  final int _totalBeds = 44;
  String _adminName = 'Kavitha';
  int _totalDiners = 0;
  int _optedOutDiners = 0;
  int _pendingOutpasses = 0;
  bool _isLoading = true;

  StreamSubscription<AdminAction>? _adminSub;
  RealtimeChannel? _messChannel;
  RealtimeChannel? _outpassChannel;
  RealtimeChannel? _profilesChannel;
  RealtimeChannel? _rentChannel;
  int _currentIndex = 0;

  // Animations
  late AnimationController _animController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    // M4 Fix: Fire independent queries concurrently instead of sequentially
    Future.wait([
      _fetchOccupancy(),
      _fetchProfile(),
      _fetchCollections(),
      _fetchDiners(),
      _fetchPendingOutpasses(),
    ]).then((_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    });
    _setupAdminChannel();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _animController, curve: Curves.easeOut));
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.1), end: Offset.zero).animate(
          CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
        );

    _animController.forward();
  }

  void _setupAdminChannel() {
    _adminSub = AdminActionsBus.instance
        .on('rent_updated')
        .listen((_) {
          if (mounted) {
            _fetchCollections();
          }
        });

    _messChannel = _supabase
        .channel('admin_dashboard:mess_opt_ins')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'mess_opt_ins',
          callback: (payload) {
            if (mounted) {
              _fetchDiners();
            }
          },
        )
        .subscribe();

    _outpassChannel = _supabase
        .channel('admin_dashboard:outpasses')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'outpasses',
          callback: (payload) {
            if (mounted) {
              _fetchPendingOutpasses();
            }
          },
        )
        .subscribe();

    _profilesChannel = _supabase
        .channel('admin_dashboard:profiles')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
            if (mounted) {
              _fetchOccupancy();
              _fetchDiners();
            }
          },
        )
        .subscribe();

    _rentChannel = _supabase
        .channel('admin_dashboard:rent_ledger')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          callback: (payload) {
            if (mounted) {
              _fetchCollections();
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _adminSub?.cancel();
    if (_messChannel != null) {
      _supabase.removeChannel(_messChannel!);
    }
    if (_outpassChannel != null) {
      _supabase.removeChannel(_outpassChannel!);
    }
    if (_profilesChannel != null) {
      _supabase.removeChannel(_profilesChannel!);
    }
    if (_rentChannel != null) {
      _supabase.removeChannel(_rentChannel!);
    }
    _animController.dispose();
    super.dispose();
  }

  Future<void> _fetchProfile() async {
    final user = _supabase.auth.currentUser;
    if (user != null) {
      try {
        final res = await _supabase
            .from('profiles')
            .select('name')
            .eq('id', user.id)
            .maybeSingle();
        if (mounted && res != null && res['name'] != null) {
          setState(() {
            _adminName = (res['name'] as String).split(' ')[0];
          });
        }
      } catch (e) {
        debugPrint('Error fetching profile: $e');
      }
    }
  }

  void _returnHome() {
    if (!mounted || _currentIndex == 0) return;
    setState(() {
      _currentIndex = 0;
    });
  }

  /// Optimization 1: Uses a server-side count-only query instead of fetching all profile
  /// rows and measuring the list length. This avoids downloading unnecessary data.
  Future<void> _fetchOccupancy() async {
    try {
      // M5 Fix: Use Supabase server-side count instead of downloading all IDs
      final countRes = await _supabase
          .from('profiles')
          .count(CountOption.exact)
          .inFilter('role', ['student', 'professional'])
          .not('room_no', 'is', null);
      if (mounted) {
        setState(() {
          _occupiedBeds = countRes;
        });
      }
    } catch (e) {
      debugPrint('Error fetching occupancy: $e');
    }
  }

  Future<void> _fetchDiners() async {
    try {
      final todayStr = DateFormat('yyyy-MM-dd').format(TimeService.now());
      // The resident count and today's opt-ins are independent reads; issue
      // them together to reduce dashboard refresh latency by one round trip.
      final results = await Future.wait<Object>([
        _supabase
            .from('profiles')
            .count(CountOption.exact)
            .inFilter('role', ['student', 'professional']),
        _supabase
            .from('mess_opt_ins')
            .select('resident_id')
            .eq('opt_in_date', todayStr),
      ]);
      final totalResidents = results[0] as int;
      final optInsRes = results[1] as List;

      final Set<String> dinerIds = {};
      for (final row in optInsRes) {
        final residentId = (row as Map)['resident_id']?.toString();
        if (residentId != null) dinerIds.add(residentId);
      }

      final dinersCount = dinerIds.length;
      final optedOutCount = totalResidents > dinersCount ? totalResidents - dinersCount : 0;

      if (mounted) {
        setState(() {
          _totalDiners = dinersCount;
          _optedOutDiners = optedOutCount;
        });
      }
    } catch (e) {
      debugPrint('Error fetching diners: $e');
    }
  }

  Future<void> _fetchPendingOutpasses() async {
    try {
      final countRes = await _supabase
          .from('outpasses')
          .count(CountOption.exact)
          .inFilter('status', ['pending', 'Pending'])
          .gt('return_time', TimeService.nowUtc().toIso8601String());
      if (mounted) {
        setState(() {
          _pendingOutpasses = countRes;
        });
      }
    } catch (e) {
      debugPrint('Error fetching pending outpasses: $e');
    }
  }

  num _collectedAmount = 0;
  num _pendingAmount = 0;

  /// Optimization 1: Select only the two columns needed for the calculation
  /// instead of fetching all columns from the rent_ledger table.
  Future<void> _fetchCollections() async {
    try {
      final currentMonthStr = DateFormat('MMMM yyyy').format(TimeService.now());
      final res = await _supabase
          .from('rent_ledger')
          .select('amount_due, amount_paid, status')
          .eq('month_year', currentMonthStr);

      num collected = 0;
      num pending = 0;
      for (final invoice in res) {
        final inv = RentInvoice.fromJson(invoice);
        collected += inv.settled;
        pending += inv.outstanding;
      }

      if (mounted) {
        setState(() {
          _collectedAmount = collected;
          _pendingAmount = pending;
        });
      }
    } catch (e) {
      debugPrint('Error fetching collections: $e');
    }
  }

  String _formatAmount(num amount) {
    if (amount >= 100000) {
      return '₹${(amount / 100000).toStringAsFixed(2)}L'.replaceAll(
        '.00L',
        'L',
      );
    } else if (amount >= 1000) {
      return '₹${(amount / 1000).toStringAsFixed(1)}k'.replaceAll('.0k', 'k');
    }
    return '₹$amount';
  }

  @override
  Widget build(BuildContext context) {
    final int vacantBeds = (_totalBeds - _occupiedBeds).clamp(0, _totalBeds);
    final now = TimeService.now();
    final hour = now.hour;
    String greeting;
    String partOfDay;
    if (hour < 12) {
      greeting = 'Good morning';
      partOfDay = 'morning';
    } else if (hour < 17) {
      greeting = 'Good afternoon';
      partOfDay = 'afternoon';
    } else {
      greeting = 'Good evening';
      partOfDay = 'evening';
    }

    return ValueListenableBuilder<bool>(
      valueListenable: isBlackAndWhiteTheme,
      builder: (context, isBw, child) {
        // UI Colors matching the Student Dashboard ThemeColors exactly for Dark Mode,
        // and using standard AppColors for Light Mode.
        final Color cardColor = ThemeColors.isDark
            ? const Color(0xFF1B2520)
            : ThemeColors.cardColor;
        final Color brandColor = ThemeColors.brand700;
        final Color ink900 = ThemeColors.ink900;
        final Color ink500 = ThemeColors.ink500;
        final Color ink700 = ThemeColors.ink700;
        final Color statusDanger = ThemeColors.statusDanger;
        final Color accentYellow = ThemeColors.statusWarning;

        final Color actionTileBg = ThemeColors.mint100;
        final Color actionTileIconColor = ThemeColors.brand700;

        String pageTitle;
        IconData pageIcon;
        switch (_currentIndex) {
          case 1:
            pageTitle = 'Room Matrix';
            pageIcon = Icons.grid_view;
            break;
          case 2:
            pageTitle = 'Rent Ledger';
            pageIcon = Icons.account_balance_wallet;
            break;
          case 3:
            pageTitle = 'Tickets';
            pageIcon = Icons.confirmation_number;
            break;
          case 4:
            pageTitle = 'Outpass';
            pageIcon = Icons.badge;
            break;
          case 0:
          default:
            pageTitle = 'Dashboard';
            pageIcon = Icons.dashboard;
        }

        return PopScope(
          canPop: _currentIndex == 0,
          onPopInvokedWithResult: (bool didPop, dynamic result) {
            if (!didPop) _returnHome();
          },
          child: Scaffold(
            backgroundColor: ThemeColors.surface,
            extendBody: true,
          appBar: AppBar(
            backgroundColor: ThemeColors.surface0,
            elevation: 1,
            shadowColor: Colors.black.withValues(alpha: 0.2),
            title: FadeTransition(
              opacity: _fadeAnimation,
              child: Row(
                children: [
                  Icon(pageIcon, color: brandColor),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Sabari's Nest Admin",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: brandColor,
                        ),
                      ),
                      Text(
                        pageTitle,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: ink900,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              FadeTransition(
                opacity: _fadeAnimation,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16.0, left: 4.0),
                  child: BouncingButton(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const StudentProfileScreen(),
                        ),
                      ).then((_) => _returnHome());
                    },
                    child: CircleAvatar(
                      backgroundColor: brandColor.withValues(alpha: 0.2),
                      radius: 16,
                      child: Icon(Icons.person, color: brandColor, size: 20),
                    ),
                  ),
                ),
              ),
            ],
          ),
          body: LazyIndexedStack(
            index: _currentIndex,
            children: [
              FadeTransition(
                opacity: _fadeAnimation,
                child: SlideTransition(
                  position: _slideAnimation,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20.0,
                      vertical: 16.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // SANCTUARY LIVE indicator
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: brandColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              "SANCTUARY LIVE",
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: brandColor,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$greeting, $_adminName 👋',
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.bold,
                                color: ink900,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              "Here is your serene $partOfDay briefing at Sabari's Nest.",
                              style: TextStyle(fontSize: 14, color: ink500),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Stats Grid
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: BouncingButton(
                                  onTap: () {
                                    setState(() {
                                      _currentIndex = 1;
                                    });
                                  },
                                  child: _isLoading ? _buildSkeletonCard(cardColor) : _buildNewStatCard(
                                    title: 'Occupancy',
                                    mainValue: '$_occupiedBeds',
                                    suffixValue: '/$_totalBeds',
                                    subValue: '$vacantBeds ${vacantBeds == 1 ? 'bed' : 'beds'} available',
                                    icon: Icons.bed,
                                    iconColor: brandColor,
                                    dotColor: brandColor,
                                    cardColor: cardColor,
                                    ink900: ink900,
                                    ink500: ink500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: BouncingButton(
                                  onTap: () {
                                    setState(() {
                                      _currentIndex = 2;
                                    });
                                  },
                                  child: _isLoading ? _buildSkeletonCard(cardColor) : _buildNewStatCard(
                                    title: 'Collected',
                                    mainValue: _formatAmount(_collectedAmount),
                                    suffixValue: '',
                                    subValue:
                                        '${_formatAmount(_pendingAmount)} pending',
                                    icon: Icons.account_balance_wallet_rounded,
                                    iconColor: statusDanger,
                                    dotColor: statusDanger,
                                    cardColor: cardColor,
                                    ink900: ink900,
                                    ink500: ink500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: BouncingButton(
                                  onTap: () {
                                    setState(() {
                                      _currentIndex = 4;
                                    });
                                  },
                                  child: _isLoading ? _buildSkeletonCard(cardColor) : _buildNewStatCard(
                                    title: 'Outpasses',
                                    mainValue: _pendingOutpasses.toString(),
                                    suffixValue: '',
                                    subValue: 'Pending approval',
                                    icon: Icons.assignment_ind_rounded,
                                    iconColor: accentYellow,
                                    dotColor: accentYellow,
                                    cardColor: cardColor,
                                    ink900: ink900,
                                    ink500: ink500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: BouncingButton(
                                  onTap: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) =>
                                            const MessManagementScreen(),
                                      ),
                                    );
                                  },
                                  child: _isLoading ? _buildSkeletonCard(cardColor) : _buildNewStatCard(
                                    title: 'Diners',
                                    mainValue: '$_totalDiners',
                                    suffixValue: '',
                                    subValue: '$_optedOutDiners opted out',
                                    icon: Icons.restaurant,
                                    iconColor: ink500,
                                    dotColor: ink500,
                                    cardColor: cardColor,
                                    ink900: ink900,
                                    ink500: ink500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _buildActionTile(
                          title: 'Residents',
                          subtitle: 'Delete Old Residents',
                          icon: Icons.people_alt_rounded,
                          bgColor: actionTileBg,
                          iconColor: actionTileIconColor,
                          cardColor: cardColor,
                          ink900: ink900,
                          ink500: ink500,
                          ink300: ink700,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ManageUsersScreen(),
                            ),
                          ),
                        ),
                        _buildActionTile(
                          title: 'Broadcast',
                          subtitle: 'Announce to all',
                          icon: Icons.campaign_rounded,
                          bgColor: actionTileBg,
                          iconColor: actionTileIconColor,
                          cardColor: cardColor,
                          ink900: ink900,
                          ink500: ink500,
                          ink300: ink700,
                          onTap: () {},
                        ),
                        const SizedBox(height: 100), // Space for bottom nav
                      ],
                    ),
                  ),
                ),
              ),
              const RoomMatrixScreen(),
              const rent.RentLedgerScreen(),
              AdminTicketsScreen(onReturnHome: _returnHome),
              const StudentOutpassScreen(),
            ],
          ),
          bottomNavigationBar: FadeTransition(
            opacity: _fadeAnimation,
            child: SafeArea(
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
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(30),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                      child: AnimatedContainer(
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
                            _buildNavItem(
                              Icons.home_outlined,
                              Icons.home_rounded,
                              'Home',
                              0,
                            ),
                            _buildNavItem(
                              Icons.meeting_room_outlined,
                              Icons.meeting_room_rounded,
                              'Rooms',
                              1,
                            ),
                            _buildNavItem(
                              Icons.receipt_long_outlined,
                              Icons.receipt_long_rounded,
                              'Ledger',
                              2,
                            ),
                            _buildNavItem(
                              Icons.confirmation_number_outlined,
                              Icons.confirmation_number,
                              'Tickets',
                              3,
                            ),
                            _buildNavItem(
                              Icons.badge_outlined,
                              Icons.badge,
                              'Outpass',
                              4,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      },
    );
  }

  Widget _buildNavItem(
    IconData icon,
    IconData activeIcon,
    String label,
    int index, {
    VoidCallback? onTap,
  }) {
    final isSelected = _currentIndex == index;
    return Expanded(
      child: BouncingButton(
        onTap: () {
          setState(() {
            _currentIndex = index;
          });
          if (onTap != null) onTap();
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
                    ? (ThemeColors.isDark
                          ? ThemeColors.mint500
                          : ThemeColors.brand700)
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
                      color: ThemeColors.isDark
                          ? ThemeColors.mint500
                          : ThemeColors.brand700,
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

  Widget _buildSkeletonCard(Color cardColor) {
    return Container(
      width: double.infinity,
      height: 140,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(width: 60, height: 14, color: Colors.black12),
              Container(width: 24, height: 24, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black12)),
            ],
          ),
          Container(width: 80, height: 32, color: Colors.black12),
          Container(width: 100, height: 12, color: Colors.black12),
        ],
      ),
    );
  }

  Widget _buildNewStatCard({
    required String title,
    required String mainValue,
    required String suffixValue,
    required String subValue,
    required IconData icon,
    required Color iconColor,
    required Color dotColor,
    required Color cardColor,
    required Color ink900,
    required Color ink500,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ink900,
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: mainValue,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: ink900,
                        height: 1.1,
                      ),
                    ),
                    if (suffixValue.isNotEmpty)
                      TextSpan(
                        text: suffixValue,
                        style: TextStyle(
                          fontSize: 18,
                          color: ink500,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    subValue,
                    style: TextStyle(
                      fontSize: 11,
                      color: dotColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color bgColor,
    required Color iconColor,
    required Color cardColor,
    required Color ink900,
    required Color ink500,
    required Color ink300,
    VoidCallback? onTap,
  }) {
    return BouncingButton(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12.0),
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 18.0),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ThemeColors.borderCard, width: 1.0),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: ink900,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(subtitle, style: TextStyle(color: ink500, fontSize: 13)),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_rounded, size: 22, color: ink300),
          ],
        ),
      ),
    );
  }
}
