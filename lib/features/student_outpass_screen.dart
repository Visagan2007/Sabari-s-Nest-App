import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors
import '../shared/frosted_glass_card.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';

class StudentOutpassScreen extends StatefulWidget {
  const StudentOutpassScreen({super.key});

  @override
  State<StudentOutpassScreen> createState() => _StudentOutpassScreenState();
}

class _StudentOutpassScreenState extends State<StudentOutpassScreen> {
  final _supabase = Supabase.instance.client;
  int _selectedTab = 0; // 0 = Active, 1 = New, 2 = Past
  bool _isLoading = true;
  bool _isAdmin = false;

  // M2 Fix: Cache painter to avoid per-build allocation
  static final _dashedLinePainter = DashedLinePainter();

  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _activeOutpass;
  List<Map<String, dynamic>> _allActiveOutpasses = [];
  List<Map<String, dynamic>> _pastOutpasses = [];

  // New request form controllers
  final _destinationController = TextEditingController();
  final _purposeController = TextEditingController();
  String _leaveType = 'Day Out';
  DateTime? _departureDate;
  TimeOfDay? _departureTime;
  DateTime? _returnDate;
  TimeOfDay? _returnTime;

  @override
  void initState() {
    super.initState();
    _fetchData();
  }

  @override
  void dispose() {
    _destinationController.dispose();
    _purposeController.dispose();
    super.dispose();
  }

  Future<void> _fetchData() async {
    if (!mounted) return;
    
    // Only show full loading spinner if this is the initial load
    if (_profile == null) {
      setState(() => _isLoading = true);
    }

    final user = _supabase.auth.currentUser;
    if (user == null) return;

    try {
      // 1. Fetch Profile
      final profileFuture = _supabase
          .from('profiles')
          .select('name, room_no, bed_no, avatar_url, role')
          .eq('id', user.id)
          .maybeSingle();

      final profileRes = await profileFuture;
      if (!mounted) return;

      final role = profileRes?['role']?.toString().toLowerCase() ?? 'student';
      final isAdmin = role == 'admin' || role == 'warden' || role == 'staff';

      // 2. Fetch Active Passes & Past Passes Concurrently with pagination/limits
      // This prevents N+1 fetching and unbounded table scans
      var activeQuery = _supabase.from('outpasses')
          .select('id, student_id, status, destination, purpose, leave_type, departure_time, return_time, qr_code_data, created_at, profiles!outpasses_student_id_fkey(name, room_no)')
          .or('status.eq.pending,status.eq.approved');
          
      var pastQuery = _supabase.from('outpasses')
          .select('id, student_id, status, destination, purpose, leave_type, departure_time, return_time, qr_code_data, created_at, profiles!outpasses_student_id_fkey(name, room_no)')
          .or('status.eq.completed,status.eq.rejected,status.eq.expired');

      if (!isAdmin) {
        activeQuery = activeQuery.eq('student_id', user.id);
        pastQuery = pastQuery.eq('student_id', user.id);
      }

      final responses = await Future.wait([
        activeQuery.order('created_at', ascending: false),
        pastQuery.order('created_at', ascending: false).limit(50),
      ]);

      if (!mounted) return;

      final fetchedActive = List<Map<String, dynamic>>.from(responses[0]);
      final fetchedPast = List<Map<String, dynamic>>.from(responses[1]);

      Map<String, dynamic>? active;
      final List<Map<String, dynamic>> allActive = [];
      final now = TimeService.now();

      // Post-process active to move locally expired 'approved' passes to past
      for (var op in fetchedActive) {
        final status = op['status'] as String? ?? '';
        final returnTimeStr = op['return_time'] as String?;
        
        if (returnTimeStr != null) {
          final returnTime = DateTime.parse(returnTimeStr);
          if (status == 'approved' && returnTime.isBefore(now)) {
            // Pass expired locally, move it to history
            op['status'] = 'completed';
            fetchedPast.insert(0, op);
            continue;
          }
        }
        active ??= op; // The most recent active one
        allActive.add(op);
      }

      fetchedPast.sort((a, b) {
        final dateA = DateTime.tryParse(a['created_at'] ?? '') ?? DateTime(2000);
        final dateB = DateTime.tryParse(b['created_at'] ?? '') ?? DateTime(2000);
        return dateB.compareTo(dateA); // Descending order
      });

      setState(() {
        _profile = profileRes;
        _isAdmin = isAdmin;
        _activeOutpass = active;
        _allActiveOutpasses = allActive;
        _pastOutpasses = fetchedPast;
      });
    } catch (e) {
      debugPrint('Error fetching outpass data: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _submitOutpass() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    if (_destinationController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a destination')),
      );
      return;
    }

    if (_departureDate == null || _departureTime == null || _returnDate == null || _returnTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select departure and return date/time')),
      );
      return;
    }

    final departure = DateTime(
      _departureDate!.year, _departureDate!.month, _departureDate!.day,
      _departureTime!.hour, _departureTime!.minute,
    );
    final returnDt = DateTime(
      _returnDate!.year, _returnDate!.month, _returnDate!.day,
      _returnTime!.hour, _returnTime!.minute,
    );

    if (returnDt.isBefore(departure)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Return time must be after departure')),
      );
      return;
    }

    final qrPayload = json.encode({
      'student_id': user.id,
      'student_name': _profile?['name'] ?? 'Unknown',
      'room_no': _profile?['room_no'] ?? '',
      'destination': _destinationController.text.trim(),
      'departure': departure.toIso8601String(),
      'return': returnDt.toIso8601String(),
      'leave_type': _leaveType,
      'issued_at': TimeService.now().toIso8601String(),
    });

    try {
      setState(() => _isLoading = true);
      
      await _supabase.from('outpasses').insert({
        'student_id': user.id,
        'leave_type': _leaveType,
        'destination': _destinationController.text.trim(),
        'purpose': _purposeController.text.trim(),
        'departure_time': departure.toIso8601String(),
        'return_time': returnDt.toIso8601String(),
        'status': 'pending',
        'qr_code_data': qrPayload,
      });

      _destinationController.clear();
      _purposeController.clear();
      _departureDate = null;
      _departureTime = null;
      _returnDate = null;
      _returnTime = null;

      await _fetchData();

      if (!mounted) return;
      setState(() => _selectedTab = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Outpass request submitted!'),
          backgroundColor: ThemeColors.brand700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  Future<void> _updateOutpassStatus(String outpassId, String newStatus) async {
    // OPTIMISTIC UI UPDATE
    // Instantly modify local lists without waiting for network
    final originalAllActive = List<Map<String, dynamic>>.from(_allActiveOutpasses);
    final originalPast = List<Map<String, dynamic>>.from(_pastOutpasses);

    setState(() {
      final index = _allActiveOutpasses.indexWhere((o) => o['id'].toString() == outpassId);
      if (index != -1) {
        final op = _allActiveOutpasses.removeAt(index);
        op['status'] = newStatus;
        if (newStatus == 'rejected' || newStatus == 'completed') {
          _pastOutpasses.insert(0, op);
        } else {
          _allActiveOutpasses.insert(index, op);
        }
      }
    });

    try {
      final userId = _supabase.auth.currentUser!.id;
      await _supabase.from('outpasses').update({
        'status': newStatus,
        'approved_by': userId,
      }).eq('id', outpassId);
      
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Outpass $newStatus successfully'),
          backgroundColor: newStatus == 'approved' ? ThemeColors.brand700 : ThemeColors.statusDanger,
        ),
      );
    } catch (e) {
      // Revert if network call fails
      if (!mounted) return;
      setState(() {
        _allActiveOutpasses = originalAllActive;
        _pastOutpasses = originalPast;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading && _profile == null
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: _buildSegmentedControl(),
                ),
                ..._buildTabSlivers(),
                const SliverToBoxAdapter(child: SizedBox(height: 100)),
              ],
            ),
    );
  }

  Widget _buildSegmentedControl() {
    final activeCount = _isAdmin ? _allActiveOutpasses.length : (_activeOutpass != null ? 1 : 0);
    final tabCount = _isAdmin ? 2 : 3;
    final visualIndex = (_isAdmin && _selectedTab == 2) ? 1 : _selectedTab;

    return Container(
      color: ThemeColors.surface0,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: ThemeColors.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tabWidth = constraints.maxWidth / tabCount;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  left: (visualIndex * tabWidth) + 4,
                  top: 4,
                  bottom: 4,
                  width: tabWidth - 8,
                  child: Container(
                    decoration: BoxDecoration(
                      color: ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1))
                      ],
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTab(0, 'Active Pass ($activeCount)', showDot: activeCount > 0),
                    if (!_isAdmin) _buildTab(1, 'New Request'),
                    _buildTab(2, 'Past History (${_pastOutpasses.length})'),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTab(int index, String title, {bool showDot = false}) {
    final isActive = _selectedTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = index),
        behavior: HitTestBehavior.opaque,
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (showDot)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  margin: const EdgeInsets.only(right: 6),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: isActive ? ThemeColors.brand700 : ThemeColors.ink500,
                    shape: BoxShape.circle,
                  ),
                ),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 300),
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'Inter',
                  fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                  color: isActive ? ThemeColors.brand700 : ThemeColors.ink500,
                ),
                child: Text(title),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTabSlivers() {
    if (_selectedTab == 0) {
      if (_isAdmin) {
        return _buildOutpassSlivers(_allActiveOutpasses, 'ACTIVE PASSES', 'No students have active gate passes.');
      } else {
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: _activeOutpass != null ? _buildActivePass() : _buildNoActivePass(),
            ),
          )
        ];
      }
    } else if (_selectedTab == 1) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: _buildNewRequestForm(),
          ),
        )
      ];
    } else {
      return _buildOutpassSlivers(_pastOutpasses, 'PAST HISTORY', 'No past outpasses yet.');
    }
  }

  Widget _buildNoActivePass() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(24),
      borderRadius: 16,
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            Icon(Icons.badge_outlined, size: 48, color: ThemeColors.ink500.withValues(alpha: 0.5)),
            const SizedBox(height: 12),
            Text('No Active Outpass', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
            const SizedBox(height: 4),
            Text(
              _isAdmin
                  ? 'No students have active gate passes.'
                  : 'Submit a new request to get a gate pass.',
              style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
            ),
            const SizedBox(height: 16),
            if (!_isAdmin)
              BouncingButton(
                onTap: () => setState(() => _selectedTab = 1),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  decoration: BoxDecoration(
                    color: ThemeColors.brand700,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text('Request Outpass', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildActivePass() {
    final op = _activeOutpass!;
    final name = _profile?['name'] ?? 'Resident';
    final roomNo = _profile?['room_no'] ?? '—';
    final bedNo = _profile?['bed_no'] ?? '—';
    final initials = name.split(' ').map((w) => w.isNotEmpty ? w[0] : '').take(2).join().toUpperCase();
    final status = (op['status'] as String? ?? 'pending').toUpperCase();
    final destination = op['destination'] as String? ?? '—';
    final purpose = op['purpose'] as String? ?? '';
    final leaveType = op['leave_type'] as String? ?? 'Day Out';
    final departureStr = op['departure_time'] != null ? DateFormat('EEE, dd MMM • h:mm a').format(DateTime.parse(op['departure_time'])) : '—';
    final returnStr = op['return_time'] != null ? DateFormat('EEE, dd MMM • h:mm a').format(DateTime.parse(op['return_time'])) : '—';
    final returnTime = op['return_time'] != null ? DateTime.parse(op['return_time']) : null;
    
    // Time remaining
    String timeRemaining = '';
    if (returnTime != null) {
      final diff = returnTime.difference(TimeService.now());
      if (diff.isNegative) {
        timeRemaining = 'Expired';
      } else if (diff.inHours > 0) {
        timeRemaining = '${diff.inHours}h ${diff.inMinutes % 60}m left';
      } else {
        timeRemaining = '${diff.inMinutes}m left';
      }
    }

    // Generate outpass token from ID
    final outpassId = op['id']?.toString().substring(0, 8).toUpperCase() ?? '00000000';
    final token = '#OUT-$outpassId';

    return FrostedGlassCard(
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Banner
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: ThemeColors.isDark 
                    ? [const Color(0xFF19221E), const Color(0xFF19221E)] 
                    : [const Color(0xFF3A655B), const Color(0xFF4C786D)],
              ),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.badge, color: ThemeColors.mint100, size: 20),
                        const SizedBox(width: 8),
                        Text('LIVE GATE PASS', style: TextStyle(color: ThemeColors.isDark ? ThemeColors.brand700 : ThemeColors.mint100, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1)),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(token, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, fontFamily: 'monospace')),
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
                          Text('$leaveType Leave', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 2),
                          Text('Hostel Main Gate 1 Biometric Scanner', style: TextStyle(color: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.8) : ThemeColors.mint100.withValues(alpha: 0.9), fontSize: 12, fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(left: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.2) : ThemeColors.mint100,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 2, offset: const Offset(0, 1))],
                      ),
                      child: Row(
                        children: [
                          Container(width: 6, height: 6, decoration: BoxDecoration(color: ThemeColors.isDark ? Colors.white : ThemeColors.brand700, shape: BoxShape.circle)),
                          const SizedBox(width: 4),
                          Text(status, style: TextStyle(color: ThemeColors.isDark ? Colors.white : ThemeColors.brand700, fontSize: 11, fontWeight: FontWeight.bold)),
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
              color: ThemeColors.surface100.withValues(alpha: 0.8),
              border: Border(bottom: BorderSide(color: ThemeColors.borderCard)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: ThemeColors.brand100,
                      backgroundImage: _profile?['avatar_url'] != null ? NetworkImage(_profile!['avatar_url']) : null,
                      child: _profile?['avatar_url'] == null ? Text(initials, style: TextStyle(color: ThemeColors.brand700, fontSize: 12, fontWeight: FontWeight.bold)) : null,
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink900, fontSize: 13)),
                        Text('Room $roomNo • Bed $bedNo', style: TextStyle(color: ThemeColors.ink500, fontSize: 11)),
                      ],
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: ThemeColors.brand100,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('Resident', style: TextStyle(color: ThemeColors.brand700, fontSize: 11, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
          
          // Timer Chip & Details
          Container(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                if (returnTime != null)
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
                        Text('Valid till: $returnStr', style: TextStyle(color: Colors.amber.shade900, fontSize: 12, fontWeight: FontWeight.bold)),
                        Text(' • $timeRemaining', style: TextStyle(color: Colors.amber.shade700, fontSize: 11)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          
          // Perforation Divider
          Row(
            children: [
              Container(width: 10, height: 20, decoration: BoxDecoration(color: ThemeColors.surface, borderRadius: const BorderRadius.horizontal(right: Radius.circular(10)))),
              Expanded(child: CustomPaint(painter: _dashedLinePainter)),
              Container(width: 10, height: 20, decoration: BoxDecoration(color: ThemeColors.surface, borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)))),
            ],
          ),
          
          // Details
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _buildDetailCard('Destination', destination, Icons.location_on, ThemeColors.brand700)),
                    const SizedBox(width: 12),
                    Expanded(child: _buildDetailCard('Purpose', purpose.isNotEmpty ? purpose : '—', Icons.info_outline, ThemeColors.accentYellow)),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _buildDetailCard('Out Time', departureStr, null, null)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: ThemeColors.pink100.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: ThemeColors.pink400.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Return By (Curfew)', style: TextStyle(color: ThemeColors.tertiary, fontSize: 11, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(returnStr, style: TextStyle(color: ThemeColors.tertiary, fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                
                BouncingButton(
                  onTap: () {},
                  child: ElevatedButton(
                    onPressed: null,
                    style: ElevatedButton.styleFrom(
                      disabledBackgroundColor: ThemeColors.brand700,
                      disabledForegroundColor: ThemeColors.isDark ? const Color(0xFF121A18) : Colors.white,
                      minimumSize: const Size(double.infinity, 48),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.qr_code_scanner, size: 20),
                        SizedBox(width: 8),
                        Text('Present at Gate Scanner', style: TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )
        ],
      ),
    );
  }

  Widget _buildDetailCard(String label, String value, IconData? icon, Color? iconColor) {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(10),
      borderRadius: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: ThemeColors.ink500, fontSize: 11, fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: iconColor, size: 14),
                const SizedBox(width: 4),
              ],
              Expanded(child: Text(value, style: TextStyle(color: ThemeColors.ink900, fontSize: 12, fontWeight: FontWeight.bold))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNewRequestForm() {
    final leaveTypes = ['Day Out', 'Weekend', 'Night Out', 'Emergency', 'Late Curfew'];

    return FrostedGlassCard(
      padding: const EdgeInsets.all(20),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.add_card, color: ThemeColors.brand700, size: 22),
              ),
              const SizedBox(width: 12),
              Text('New Outpass Request', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
            ],
          ),
          const SizedBox(height: 24),

          // Leave Type
          Text('Leave Type', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: leaveTypes.map((lt) {
              final isSelected = _leaveType == lt;
              return BouncingButton(
                onTap: () => setState(() => _leaveType = lt),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected ? ThemeColors.brand700 : ThemeColors.surface50,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: isSelected ? ThemeColors.brand700 : ThemeColors.borderCard),
                  ),
                  child: Text(lt, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: isSelected ? Colors.white : ThemeColors.ink700)),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 20),

          // Destination
          Text('Destination', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 8),
          TextField(
            controller: _destinationController,
            decoration: InputDecoration(
              hintText: 'Where are you going?',
              hintStyle: TextStyle(color: ThemeColors.ink300),
              prefixIcon: Icon(Icons.location_on, color: ThemeColors.brand700),
              filled: true,
              fillColor: ThemeColors.surface50,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.brand700, width: 2)),
            ),
          ),
          const SizedBox(height: 20),

          // Purpose
          Text('Purpose (Optional)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 8),
          TextField(
            controller: _purposeController,
            decoration: InputDecoration(
              hintText: 'Reason for leave',
              hintStyle: TextStyle(color: ThemeColors.ink300),
              prefixIcon: Icon(Icons.edit_note, color: ThemeColors.brand700),
              filled: true,
              fillColor: ThemeColors.surface50,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.borderCard)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ThemeColors.brand700, width: 2)),
            ),
          ),
          const SizedBox(height: 20),

          // Departure
          Text('Departure', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildDateTimePicker('Date', _departureDate, (d) => setState(() => _departureDate = d), isDate: true)),
              const SizedBox(width: 12),
              Expanded(child: _buildDateTimePicker('Time', _departureTime, (t) => setState(() => _departureTime = t), isDate: false)),
            ],
          ),
          const SizedBox(height: 20),

          // Return
          Text('Return By', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildDateTimePicker('Date', _returnDate, (d) => setState(() => _returnDate = d), isDate: true)),
              const SizedBox(width: 12),
              Expanded(child: _buildDateTimePicker('Time', _returnTime, (t) => setState(() => _returnTime = t), isDate: false)),
            ],
          ),
          const SizedBox(height: 28),

          // Submit
          BouncingButton(
            onTap: _submitOutpass,
            child: Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: ThemeColors.brand700,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.send, color: Colors.white, size: 20),
                    SizedBox(width: 8),
                    Text('Submit Request', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDateTimePicker(String label, dynamic value, Function(dynamic) onChanged, {required bool isDate}) {
    String displayText = label;
    if (isDate && value is DateTime) {
      displayText = DateFormat('dd MMM yyyy').format(value);
    } else if (!isDate && value is TimeOfDay) {
      displayText = value.format(context);
    }

    return BouncingButton(
      onTap: () async {
        if (isDate) {
          final picked = await showDatePicker(
            context: context,
            initialDate: (value as DateTime?) ?? TimeService.now(),
            firstDate: TimeService.now().subtract(const Duration(days: 1)),
            lastDate: TimeService.now().add(const Duration(days: 30)),
            builder: (context, child) => Theme(
              data: Theme.of(context).copyWith(
                colorScheme: Theme.of(context).colorScheme.copyWith(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  onSurface: ThemeColors.ink900,
                  surface: ThemeColors.surface0,
                ),
              ),
              child: child!,
            ),
          );
          if (picked != null) onChanged(picked);
        } else {
          final picked = await showTimePicker(
            context: context,
            initialTime: (value as TimeOfDay?) ?? TimeOfDay.now(),
            builder: (context, child) => Theme(
              data: Theme.of(context).copyWith(
                colorScheme: Theme.of(context).colorScheme.copyWith(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  onSurface: ThemeColors.ink900,
                  surface: ThemeColors.surface0,
                ),
              ),
              child: child!,
            ),
          );
          if (picked != null) onChanged(picked);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: ThemeColors.surface50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: Row(
          children: [
            Icon(isDate ? Icons.calendar_today : Icons.access_time, size: 18, color: ThemeColors.brand700),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                displayText,
                style: TextStyle(
                  fontSize: 14,
                  color: (isDate ? value is DateTime : value is TimeOfDay) ? ThemeColors.ink900 : ThemeColors.ink300,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildOutpassSlivers(List<Map<String, dynamic>> list, String title, String emptyMsg, {int? limit}) {
    if (list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: FrostedGlassCard(
              padding: const EdgeInsets.all(24),
              borderRadius: 16,
              child: SizedBox(
                width: double.infinity,
                child: Center(
                  child: Text(emptyMsg, style: TextStyle(color: ThemeColors.ink500, fontSize: 14)),
                ),
              ),
            ),
          ),
        )
      ];
    }

    final displayList = (limit != null ? list.take(limit).toList() : list);

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: TextStyle(color: ThemeColors.ink500, fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1)),
              Text('${list.length} records', style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final op = displayList[index];
              final leaveType = op['leave_type'] ?? 'Day Out';
              final destination = op['destination'] ?? '—';
              final studentName = op['profiles']?['name'];
              final roomNo = op['profiles']?['room_no'];
              final status = op['status'] ?? 'pending';
              final departureStr = op['departure_time'] != null
                  ? DateFormat('dd MMM yyyy').format(DateTime.parse(op['departure_time']))
                  : '—';
              final returnStr = op['return_time'] != null
                  ? DateFormat('dd MMM yyyy').format(DateTime.parse(op['return_time']))
                  : '';
              final outpassId = op['id']?.toString().substring(0, 8).toUpperCase();
              
              final titleStr = studentName != null 
                  ? '$studentName (Room $roomNo) • $leaveType' 
                  : '$leaveType • $destination';

              Color statusColor;
              Color statusBg;
              String statusText;

              switch (status) {
                case 'approved':
                  statusColor = ThemeColors.brand700;
                  statusBg = ThemeColors.mint100;
                  statusText = 'Approved';
                  break;
                case 'rejected':
                  statusColor = ThemeColors.statusDanger;
                  statusBg = ThemeColors.pink100;
                  statusText = 'Rejected';
                  break;
                case 'completed':
                  statusColor = ThemeColors.ink700;
                  statusBg = ThemeColors.surface100;
                  statusText = 'Completed';
                  break;
                default:
                  statusColor = ThemeColors.statusWarning;
                  statusBg = ThemeColors.warningBg;
                  statusText = 'Pending';
              }

              Widget? actions;
              if (_isAdmin && status == 'pending' && op['id'] != null) {
                final fullId = op['id'].toString();
                actions = Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => _updateOutpassStatus(fullId, 'rejected'),
                      child: Text('Reject', style: TextStyle(color: ThemeColors.statusDanger, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => _updateOutpassStatus(fullId, 'approved'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: ThemeColors.brand700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                      child: const Text('Approve', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                );
              }

              return _buildHistoryItem(
                titleStr,
                statusText,
                statusColor,
                statusBg,
                returnStr.isNotEmpty ? '$departureStr - $returnStr' : departureStr,
                'Leave Type: $leaveType',
                null,
                outpassId != null ? '#OUT-$outpassId' : null,
                dotColor: statusColor,
                actions: actions,
              );
            },
            childCount: displayList.length,
          ),
        ),
      ),
    ];
  }

  Widget _buildHistoryItem(String title, String status, Color statusColor, Color statusBg, String date, String timeInfo, String? verified, String? token, {Color? dotColor, Widget? actions}) {
    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 12),
      borderRadius: 16,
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
                    Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: ThemeColors.ink900), maxLines: 1, overflow: TextOverflow.ellipsis)),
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
              Text(date, style: TextStyle(color: ThemeColors.ink500, fontSize: 11)),
              Text(timeInfo, style: TextStyle(color: ThemeColors.ink500, fontSize: 11)),
            ],
          ),
          if (token != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Divider(color: ThemeColors.borderCard, height: 1),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('Token: $token', style: TextStyle(color: ThemeColors.ink500, fontSize: 10, fontFamily: 'monospace')),
              ],
            ),
          ],
          if (actions != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: actions,
            ),
          ]
        ],
      ),
    );
  }

}

class DashedLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = ThemeColors.borderCard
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
