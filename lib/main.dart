import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'student_dashboard.dart';
import 'login_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  await Supabase.initialize(
    url: 'https://kkqeociwezdviwulfybo.supabase.co',
    anonKey: 'sb_publishable_aV_raM1jwTu_fEOtrA1rbw_6Z2f1u0T',
  );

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
  
  static const Color pink100 = Color(0xFFFCE8E9);
  static const Color statusDanger = Color(0xFFC76565);
  static const Color statusWarning = Color(0xFFD59B27);
  static const Color warningBg = Color(0xFFFEF7E8);
  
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
          background: AppColors.surface,
          surface: AppColors.surface0,
          primary: AppColors.brand700,
        ),
      ),
      home: const LoginScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class RoleSwitcher extends StatefulWidget {
  const RoleSwitcher({super.key});

  @override
  State<RoleSwitcher> createState() => _RoleSwitcherState();
}

class _RoleSwitcherState extends State<RoleSwitcher> {
  int _currentIndex = 1; 
  
  final List<Widget> _screens = [
    const AdminDashboardScreen(),
    const StudentDashboardScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _screens[_currentIndex],
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 12,
              offset: const Offset(0, -2),
            )
          ],
        ),
        child: NavigationBar(
          backgroundColor: AppColors.surface0, 
          indicatorColor: AppColors.mint100,
          selectedIndex: _currentIndex,
          onDestinationSelected: (index) {
            setState(() {
              _currentIndex = index;
            });
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.admin_panel_settings_outlined, color: AppColors.ink500),
              selectedIcon: Icon(Icons.admin_panel_settings, color: AppColors.brand700),
              label: 'Admin',
            ),
            NavigationDestination(
              icon: Icon(Icons.school_outlined, color: AppColors.ink500),
              selectedIcon: Icon(Icons.school, color: AppColors.brand700),
              label: 'Student',
            ),
          ],
        ),
      ),
    );
  }
}

// ADMIN UI (Pastel Greens & Pinks Style)
class AdminDashboardScreen extends StatelessWidget {
  const AdminDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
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
                const Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                Text("Block A • Admin", style: TextStyle(fontSize: 12, color: AppColors.ink500)),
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
            padding: const EdgeInsets.only(right: 16.0, left: 8.0),
            child: CircleAvatar(
              backgroundColor: AppColors.brand700,
              radius: 16,
              child: const Icon(Icons.person, color: Colors.white, size: 20),
            ),
          )
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Good morning, Kavitha!',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.ink900, letterSpacing: -0.5),
            ),
            const SizedBox(height: 4),
            const Text(
              'Thursday, 24 October 2026',
              style: TextStyle(fontSize: 14, color: AppColors.ink500),
            ),
            const SizedBox(height: 24),
            
            // Stats Grid
            GridView.count(
              crossAxisCount: 2,
              crossAxisSpacing: 16.0,
              mainAxisSpacing: 16.0,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildStatCard(title: 'Occupancy', value: '86/94', subtitle: '8 Vacant', icon: Icons.bed, bgColor: AppColors.mint100, iconColor: AppColors.brand700),
                _buildStatCard(title: 'Collections', value: '₹1.8L', subtitle: '₹32k Pending', icon: Icons.account_balance_wallet, bgColor: AppColors.pink100, iconColor: AppColors.statusDanger),
                _buildStatCard(title: 'Tickets', value: '7', subtitle: '2 Urgent', icon: Icons.build_circle, bgColor: AppColors.warningBg, iconColor: AppColors.statusWarning),
                _buildStatCard(title: 'Mess Count', value: '81', subtitle: '22 Opt-outs', icon: Icons.restaurant, bgColor: AppColors.mint100, iconColor: AppColors.brand700),
              ],
            ),
            const SizedBox(height: 32),
            
            const Text(
              'Operations',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ink900),
            ),
            const SizedBox(height: 16),
            
            _buildActionTile(title: 'Room & Bed Matrix', subtitle: 'Manage allocations', icon: Icons.grid_view, bgColor: AppColors.mint100, iconColor: AppColors.brand700),
            _buildActionTile(title: 'Rent Ledger', subtitle: 'Track payments & generate invoices', icon: Icons.receipt_long, bgColor: AppColors.mint100, iconColor: AppColors.brand700),
            _buildActionTile(title: 'Digital Outpasses', subtitle: '3 Pending Approvals', icon: Icons.badge, bgColor: AppColors.pink100, iconColor: AppColors.statusDanger),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {},
        icon: const Icon(Icons.add),
        label: const Text('New Resident', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: AppColors.brand700,
        foregroundColor: Colors.white,
      ),
    );
  }

  Widget _buildStatCard({required String title, required String value, required String subtitle, required IconData icon, required Color bgColor, required Color iconColor}) {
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
          )
        ]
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
              Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: AppColors.ink900)),
              Text(title, style: const TextStyle(fontSize: 12, color: AppColors.ink500, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
              const SizedBox(height: 4),
              Text(subtitle, style: TextStyle(fontSize: 12, color: iconColor, fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionTile({required String title, required String subtitle, required IconData icon, required Color bgColor, required Color iconColor}) {
    return Container(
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
          )
        ]
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink900, fontSize: 16)),
        subtitle: Text(subtitle, style: const TextStyle(color: AppColors.ink500, fontSize: 13)),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16, color: AppColors.ink300),
      ),
    );
  }
}
