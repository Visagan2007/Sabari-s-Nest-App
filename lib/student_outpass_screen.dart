import 'package:flutter/material.dart';
import 'main.dart'; // AppColors

class StudentOutpassScreen extends StatelessWidget {
  const StudentOutpassScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        title: const Text('Digital Outpass', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        elevation: 1,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.mint100,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.qr_code_scanner, size: 64, color: AppColors.brand700),
            ),
            const SizedBox(height: 24),
            const Text('No Active Outpass', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ink900)),
            const SizedBox(height: 8),
            const Text('Apply for a gate pass to leave the premises.', style: TextStyle(color: AppColors.ink500)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Outpass backend coming soon!')));
        },
        backgroundColor: AppColors.brand700,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.flight_takeoff),
        label: const Text('Apply'),
      ),
    );
  }
}
