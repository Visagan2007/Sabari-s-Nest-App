import 'package:flutter/material.dart';
import 'main.dart'; // AppColors

class StudentComplaintsScreen extends StatelessWidget {
  const StudentComplaintsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        title: const Text('Complaints', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        elevation: 1,
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.pink100,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.support_agent, size: 64, color: AppColors.statusDanger),
            ),
            const SizedBox(height: 24),
            const Text('No Complaints Yet', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ink900)),
            const SizedBox(height: 8),
            const Text('Have an issue? Raise a ticket and we will fix it!', style: TextStyle(color: AppColors.ink500)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Complaints backend coming soon!')));
        },
        backgroundColor: AppColors.brand700,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('New Ticket'),
      ),
    );
  }
}
