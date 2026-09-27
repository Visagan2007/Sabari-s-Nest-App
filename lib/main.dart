import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'student_dashboard.dart';
import 'login_screen.dart';
import 'manage_users_screen.dart';
import 'mess_management_screen.dart';
import 'room_matrix_screen.dart';
import 'rent_ledger_screen.dart' as rent;
import 'bouncing_button.dart';
import 'time_service.dart';

import 'package:intl/intl.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://kkqeociwezdviwulfybo.supabase.co',
    publishableKey: 'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );

  await TimeService.init();

  runApp(const HostelAdminApp());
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

class HostelAdminApp extends StatelessWidget {
  const HostelAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sabari\'s Nest',
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.surface,
        fontFamily: 'Inter',
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.brand700,
          surface: AppColors.surface0,
          primary: AppColors.brand700,
        ),
        pageTransitionsTheme: PageTransitionsTheme(
          builders: <TargetPlatform, PageTransitionsBuilder>{
            TargetPlatform.android: const ZoomPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: const ZoomPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.linux: const ZoomPageTransitionsBuilder(),
          },
        ),
      ),
      home: const AuthGate(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session =
            snapshot.data?.session ??
            Supabase.instance.client.auth.currentSession;
        if (session != null) {
          final role =
              session.user.userMetadata?['role']?.toString().toLowerCase() ??
              'student';
          final isAdmin =
              role == 'admin' || role == 'warden' || role == 'staff';

          if (isAdmin) {
            return const AdminDashboardScreen();
          } else {
            return const StudentDashboardScreen();
          }
        } else {
          return const LoginScreen();
        }
      },
    );
  }
}

// ADMIN UI (Pastel Greens & Pinks Style)
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _supabase = Supabase.instance.client;
  int _occupiedBeds = 0;
  final int _totalBeds = 44;
  String _adminName = 'Admin';

  RealtimeChannel? _adminChannel;

  @override
  void initState() {
    super.initState();
    _fetchOccupancy();
    _fetchProfile();
    _fetchCollections();
    _setupAdminChannel();
  }

  void _setupAdminChannel() {
    _adminChannel = _supabase.channel('admin_actions');
    _adminChannel!
        .onBroadcast(
          event: 'rent_updated',
          callback: (payload) {
            // Whenever rent is updated anywhere, refresh the dashboard stats!
            _fetchCollections();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_adminChannel != null) {
      _supabase.removeChannel(_adminChannel!);
    }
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

  Future<void> _fetchOccupancy() async {
    try {
      final res = await _supabase
          .from('profiles')
          .select()
          .neq('role', 'admin')
          .neq('role', 'warden')
          .not('room_no', 'is', null);
      if (mounted) {
        setState(() {
          _occupiedBeds = (res as List).length;
        });
      }
    } catch (e) {
      debugPrint('Error fetching occupancy: $e');
    }
  }

  int _collectedAmount = 0;
  int _pendingAmount = 0;

  Future<void> _fetchCollections() async {
    try {
      final currentMonthStr = DateFormat('MMMM yyyy').format(TimeService.now());
      final res = await _supabase
          .from('rent_ledger')
          .select()
          .eq('month_year', currentMonthStr);

      int collected = 0;
      int pending = 0;
      for (var invoice in res as List) {
        final amountDue = invoice['amount_due'] as int? ?? 0;
        final status = invoice['status'] as String? ?? '';

        if (status == 'paid') {
          collected += amountDue;
        } else {
          pending += amountDue;
        }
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

  String _formatAmount(int amount) {
    if (amount >= 100000) {
      return '₹${(amount / 100000).toStringAsFixed(1)}L'.replaceAll('.0L', 'L');
    } else if (amount >= 1000) {
      return '₹${(amount / 1000).toStringAsFixed(1)}k'.replaceAll('.0k', 'k');
    }
    return '₹$amount';
  }

  @override
  Widget build(BuildContext context) {
    final int vacantBeds = _totalBeds - _occupiedBeds;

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
    final formattedDate = DateFormat('EEEE, d MMMM yyyy').format(now);

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        title: Row(
          children: [
            const Icon(Icons.apartment, color: AppColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Sabari's Nest",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: AppColors.ink900,
                  ),
                ),
                Text(
                  "Block A • Admin",
                  style: TextStyle(fontSize: 12, color: AppColors.ink500),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(
              Icons.notifications_outlined,
              color: AppColors.ink700,
            ),
            onPressed: () {},
          ),

          Padding(
            padding: const EdgeInsets.only(right: 16.0, left: 4.0),
            child: CircleAvatar(
              backgroundColor: AppColors.brand700,
              radius: 16,
              child: const Icon(Icons.person, color: Colors.white, size: 20),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$greeting, $_adminName!',
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: AppColors.ink900,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              formattedDate,
              style: const TextStyle(fontSize: 14, color: AppColors.ink500),
            ),
            const SizedBox(height: 24),

            // Stats Grid
            GridView.count(
              crossAxisCount: 2,
              crossAxisSpacing: 16.0,
              mainAxisSpacing: 16.0,
              childAspectRatio: 1.0,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildStatCard(
                  title: 'Occupancy',
                  value: '$_occupiedBeds/$_totalBeds',
                  subtitle: '$vacantBeds Vacant',
                  icon: Icons.bed,
                  bgColor: AppColors.mint100,
                  iconColor: AppColors.brand700,
                ),
                _buildStatCard(
                  title: 'Collections',
                  value: _formatAmount(_collectedAmount),
                  subtitle: '${_formatAmount(_pendingAmount)} Pending',
                  icon: Icons.account_balance_wallet,
                  bgColor: AppColors.pink100,
                  iconColor: AppColors.statusDanger,
                ),
                _buildStatCard(
                  title: 'Outpasses',
                  value: '3',
                  subtitle: 'Pending',
                  icon: Icons.badge,
                  bgColor: AppColors.pink100,
                  iconColor: AppColors.statusDanger,
                ),
                BouncingButton(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const MessManagementScreen(),
                      ),
                    );
                  },
                  child: _buildStatCard(
                    title: 'Mess Count',
                    value: 'Manage',
                    subtitle: 'View Opt-outs',
                    icon: Icons.restaurant,
                    bgColor: AppColors.mint100,
                    iconColor: AppColors.brand700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),

            const Text(
              'Operations',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.ink900,
              ),
            ),
            const SizedBox(height: 16),
            _buildActionTile(
              title: 'Room & Bed Matrix',
              subtitle: 'Manage allocations',
              icon: Icons.grid_view,
              bgColor: AppColors.mint100,
              iconColor: AppColors.brand700,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const RoomMatrixScreen()),
              ).then((_) => _fetchOccupancy()),
            ),
            _buildActionTile(
              title: 'Manage Residents',
              subtitle: 'View and delete user accounts',
              icon: Icons.group,
              bgColor: AppColors.mint100,
              iconColor: AppColors.brand700,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ManageUsersScreen()),
              ),
            ),
            _buildActionTile(
              title: 'Rent Ledger',
              subtitle: 'Track payments & generate invoices',
              icon: Icons.receipt_long,
              bgColor: AppColors.mint100,
              iconColor: AppColors.brand700,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const rent.RentLedgerScreen(),
                ),
              ).then((_) => _fetchCollections()),
            ),
            _buildActionTile(
              title: 'Tickets',
              subtitle: '7 Tickets (2 Urgent)',
              icon: Icons.build_circle,
              bgColor: AppColors.warningBg,
              iconColor: AppColors.statusWarning,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color bgColor,
    required Color iconColor,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceContainer),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 22, color: iconColor),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: AppColors.ink900,
                ),
              ),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.ink500,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: iconColor,
                  fontWeight: FontWeight.w600,
                ),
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
    VoidCallback? onTap,
  }) {
    return BouncingButton(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12.0),
        decoration: BoxDecoration(
          color: AppColors.surface0,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.surfaceContainer),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16.0,
            vertical: 8.0,
          ),
          leading: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor),
          ),
          title: Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.ink900,
              fontSize: 16,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: const TextStyle(color: AppColors.ink500, fontSize: 13),
          ),
          trailing: const Icon(
            Icons.arrow_forward_ios_rounded,
            size: 16,
            color: AppColors.ink300,
          ),
        ),
      ),
    );
  }
}
