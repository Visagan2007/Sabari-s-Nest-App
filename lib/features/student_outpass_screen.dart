import 'package:flutter/material.dart';
import 'main.dart'; // AppColors

class StudentOutpassScreen extends StatefulWidget {
  const StudentOutpassScreen({super.key});

  @override
  State<StudentOutpassScreen> createState() => _StudentOutpassScreenState();
}

class _StudentOutpassScreenState extends State<StudentOutpassScreen> {
  int _selectedTab = 0; // 0 = Active, 1 = New, 2 = Past

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface50,
      body: Column(
        children: [
          _buildSegmentedControl(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_selectedTab == 0) _buildActivePass(),
                  if (_selectedTab == 0) const SizedBox(height: 24),
                  if (_selectedTab == 0 || _selectedTab == 2) _buildRecentHistory(),
                  const SizedBox(height: 24),
                  _buildEmergencyBanner(),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedControl() {
    return Container(
      color: AppColors.surface0,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borderCard),
        ),
        child: Row(
          children: [
            _buildTab(0, 'Active Pass (1)', showDot: true),
            _buildTab(1, 'New Request'),
            _buildTab(2, 'Past History (4)'),
          ],
        ),
      ),
    );
  }

  Widget _buildTab(int index, String title, {bool showDot = false}) {
    final isActive = _selectedTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        child: Container(
          margin: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: isActive ? AppColors.surface0 : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isActive ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1))] : null,
          ),
          child: Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (showDot)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: isActive ? AppColors.brand700 : AppColors.ink500,
                      shape: BoxShape.circle,
                    ),
                  ),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                    color: isActive ? AppColors.brand700 : AppColors.ink500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActivePass() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderCard),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 4, offset: const Offset(0, 2))
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Banner
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [AppColors.brand700, AppColors.brand600]),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: const [
                        Icon(Icons.badge, color: AppColors.mint100, size: 20),
                        SizedBox(width: 8),
                        Text('LIVE GATE PASS', style: TextStyle(color: AppColors.mint100, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Text('#OUT-8492-BLR', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, fontFamily: 'monospace')),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Weekend Hometown Leave', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 2),
                          Text('Hostel Main Gate 1 Biometric Scanner', style: TextStyle(color: AppColors.mint100.withValues(alpha: 0.9), fontSize: 12, fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(left: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.mint100,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 2, offset: const Offset(0, 1))],
                      ),
                      child: Row(
                        children: [
                          Container(width: 6, height: 6, decoration: const BoxDecoration(color: AppColors.brand700, shape: BoxShape.circle)),
                          const SizedBox(width: 4),
                          const Text('APPROVED', style: TextStyle(color: AppColors.brand700, fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          
          // Profile Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surface100.withValues(alpha: 0.8),
              border: const Border(bottom: BorderSide(color: AppColors.borderCard)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: AppColors.brand100,
                      child: const Text('AS', style: TextStyle(color: AppColors.brand700, fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Text('Ananya Sharma', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink900, fontSize: 13)),
                        Text('Room 204 • Bed A (Block Jasmine)', style: TextStyle(color: AppColors.ink500, fontSize: 11)),
                      ],
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.brand100,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('Resident', style: TextStyle(color: AppColors.brand700, fontSize: 11, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          
          // QR Body
          Container(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                // Timer Chip
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    border: Border.all(color: Colors.amber.shade200),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.schedule, color: Colors.amber.shade700, size: 16),
                      const SizedBox(width: 6),
                      Text('Valid till: 27 Oct, 9:30 PM', style: TextStyle(color: Colors.amber.shade900, fontSize: 12, fontWeight: FontWeight.bold)),
                      Text(' • 3h 45m left', style: TextStyle(color: Colors.amber.shade700, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          
          // Perforation Divider
          Row(
            children: [
              Container(width: 10, height: 20, decoration: const BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.horizontal(right: Radius.circular(10)))),
              Expanded(
                child: CustomPaint(
                  painter: DashedLinePainter(),
                ),
              ),
              Container(width: 10, height: 20, decoration: const BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.horizontal(left: Radius.circular(10)))),
            ],
          ),
          
          // Details
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _buildDetailCard('Destination', 'Coimbatore (Home)', Icons.location_on, AppColors.brand700)),
                    const SizedBox(width: 12),
                    Expanded(child: _buildDetailCard('Purpose', 'Diwali Family Trip', Icons.celebration, AppColors.accentYellow)),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _buildDetailCard('Out Time', 'Fri, 25 Oct • 5:00 PM', null, null)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.pink100.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.pink400.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: const [
                            Text('Return By (Curfew)', style: TextStyle(color: AppColors.tertiary, fontSize: 11, fontWeight: FontWeight.w600)),
                            SizedBox(height: 4),
                            Text('Sun, 27 Oct • 8:30 PM', style: TextStyle(color: AppColors.tertiary, fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                
                // Checkpoints
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.mint100.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.mint500.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.check_circle, color: AppColors.brand700, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RichText(
                              text: const TextSpan(
                                style: TextStyle(color: AppColors.ink700, fontSize: 12, fontFamily: 'Inter'),
                                children: [
                                  TextSpan(text: 'Parent Consent: ', style: TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold)),
                                  TextSpan(text: 'Verified via SMS & IVR (+91 98401 23456)'),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.check_circle, color: AppColors.brand700, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: RichText(
                              text: const TextSpan(
                                style: TextStyle(color: AppColors.ink700, fontSize: 12, fontFamily: 'Inter'),
                                children: [
                                  TextSpan(text: 'Warden Approval: ', style: TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold)),
                                  TextSpan(text: 'Digitally approved by Warden Kavitha R.'),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                
                // Actions
                ElevatedButton(
                  onPressed: () {},
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brand700,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Icon(Icons.qr_code_scanner, size: 20),
                      SizedBox(width: 8),
                      Text('Present at Gate Scanner', style: TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {},
                        icon: const Icon(Icons.download, size: 16),
                        label: const Text('Download Pass'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink700,
                          side: const BorderSide(color: AppColors.borderCard),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {},
                        icon: const Icon(Icons.share, size: 16),
                        label: const Text('Share WhatsApp'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink700,
                          side: const BorderSide(color: AppColors.borderCard),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                )
              ],
            ),
          )
        ],
      ),
    );
  }

  Widget _buildDetailCard(String label, String value, IconData? icon, Color? iconColor) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: AppColors.ink500, fontSize: 11, fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: iconColor, size: 14),
                const SizedBox(width: 4),
              ],
              Expanded(child: Text(value, style: const TextStyle(color: AppColors.ink900, fontSize: 12, fontWeight: FontWeight.bold))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRecentHistory() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('RECENT GATE HISTORY', style: TextStyle(color: AppColors.ink500, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1)),
            TextButton(
              onPressed: () {},
              child: const Text('View All (4)', style: TextStyle(color: AppColors.brand700, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildHistoryItem(
          'Late Curfew • Office Hackathon',
          'Checked In (On Time)',
          AppColors.brand700,
          AppColors.mint100,
          '18 Oct 2024',
          'Return Scanned: 11:15 PM',
          'Verified: Biometric Gate 1',
          '#OUT-8120',
        ),
        const SizedBox(height: 12),
        _buildHistoryItem(
          "Night Out • Sister's Residence (Velachery)",
          'Completed',
          AppColors.ink700,
          AppColors.surface100,
          '05 Oct - 06 Oct 2024',
          'Approved by Warden Kavitha',
          null,
          null,
          dotColor: AppColors.ink500,
        ),
      ],
    );
  }

  Widget _buildHistoryItem(String title, String status, Color statusColor, Color statusBg, String date, String timeInfo, String? verified, String? token, {Color dotColor = AppColors.brand700}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderCard),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 4, offset: const Offset(0, 2))],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.ink900), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: statusBg, borderRadius: BorderRadius.circular(12)),
                child: Text(status, style: TextStyle(color: statusColor, fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(date, style: const TextStyle(color: AppColors.ink500, fontSize: 11)),
              Text(timeInfo, style: const TextStyle(color: AppColors.ink500, fontSize: 11)),
            ],
          ),
          if (verified != null) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8.0),
              child: Divider(color: AppColors.borderCard, height: 1),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(verified, style: const TextStyle(color: AppColors.ink700, fontSize: 11)),
                if (token != null) Text('Token: $token', style: const TextStyle(color: AppColors.ink500, fontSize: 10, fontFamily: 'monospace')),
              ],
            ),
          ]
        ],
      ),
    );
  }

  Widget _buildEmergencyBanner() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [AppColors.pink100, AppColors.surface0]),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.pink400.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: AppColors.pink400.withValues(alpha: 0.3), shape: BoxShape.circle),
            child: const Icon(Icons.phone_in_talk, color: AppColors.tertiary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text('Delayed or Transit Emergency?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.ink900)),
                SizedBox(height: 2),
                Text('Warden Desk 24/7: +91 94440 98765', style: TextStyle(fontSize: 11, color: AppColors.ink700)),
              ],
            ),
          ),
          ElevatedButton.icon(
            onPressed: () {},
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.tertiary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(0, 32),
            ),
            icon: const Text('Call', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            label: const Icon(Icons.call, size: 14),
          )
        ],
      ),
    );
  }
}

class DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = AppColors.borderCard
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
      
    double dashWidth = 5;
    double dashSpace = 3;
    double startX = 0;
    while (startX < size.width) {
      canvas.drawLine(Offset(startX, size.height / 2), Offset(startX + dashWidth, size.height / 2), paint);
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}
