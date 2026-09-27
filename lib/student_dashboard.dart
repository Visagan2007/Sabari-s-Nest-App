import 'package:flutter/material.dart';
import 'main.dart'; // To access AppColors

class StudentDashboardScreen extends StatelessWidget {
  const StudentDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.05),
        title: Row(
          children: [
            const Icon(Icons.home, color: AppColors.brand700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.brand700)),
                const Text("Home", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink900)),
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
                    const Text('Good evening, Ananya! 🌸', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.ink900, letterSpacing: -0.5)),
                    const SizedBox(height: 4),
                    const Text('Room 204 • Bed A (3-Share AC)', style: TextStyle(fontSize: 13, color: AppColors.ink500)),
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
            
            const Text(
              'Quick Services',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink900),
            ),
            const SizedBox(height: 16),
            
            // Quick Actions
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _buildQuickAction('Raise Ticket', Icons.build, AppColors.mint100, AppColors.brand700),
                _buildQuickAction('Gate Pass', Icons.qr_code_scanner, AppColors.pink100, AppColors.statusDanger),
                _buildQuickAction('WiFi Portal', Icons.router, AppColors.surfaceContainer, AppColors.ink700),
                _buildQuickAction('Emergency', Icons.phone_in_talk, AppColors.pink100, AppColors.statusDanger),
              ],
            ),
            const SizedBox(height: 32),
            
            // Today's Mess Menu
            _buildMessMenuCard(),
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

  Widget _buildRentCard(BuildContext context) {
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
                  const Text("November 2026 Rent", style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.pink100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text('Due in 3 days', style: TextStyle(color: AppColors.statusDanger, fontWeight: FontWeight.bold, fontSize: 11)),
              )
            ],
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Text('₹8,500', style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold, letterSpacing: -1)),
              const Padding(
                padding: EdgeInsets.only(bottom: 6.0, left: 4.0),
                child: Text('/ month', style: TextStyle(color: Colors.white70, fontSize: 14)),
              ),
            ],
          ),
          const SizedBox(height: 20),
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
        ],
      ),
    );
  }

  Widget _buildQuickAction(String title, IconData icon, Color bgColor, Color iconColor) {
    return Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(icon, size: 28, color: iconColor),
        ),
        const SizedBox(height: 8),
        Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink900)),
      ],
    );
  }

  Widget _buildMessMenuCard() {
    return Container(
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.restaurant_menu, color: AppColors.brand700, size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Today's Mess Menu", style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                  const Text("Hostel Central Dining Hall", style: TextStyle(fontSize: 12, color: AppColors.ink500)),
                ],
              )
            ],
          ),
          const SizedBox(height: 20),
          
          // Current Meal Highlight
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.mint100.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Dinner • Tonight', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.brand700)),
                    const Text('7:30 - 9:30 PM', style: TextStyle(fontSize: 12, color: AppColors.brand700, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Phulka, Paneer Butter Masala, Jeera Rice & Salad', style: TextStyle(fontSize: 14, color: AppColors.ink900, fontWeight: FontWeight.w500)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          
          // Eco Toggle
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Attending Dinner?', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink900)),
                      const SizedBox(height: 4),
                      const Text('Toggle off if eating outside. Helps reduce food waste.', style: TextStyle(fontSize: 11, color: AppColors.ink500)),
                    ],
                  ),
                ),
                Switch(
                  value: true,
                  activeThumbColor: AppColors.brand700,
                  onChanged: (val) {},
                )
              ],
            ),
          )
        ],
      ),
    );
  }
}
