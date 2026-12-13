import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_theme.dart' show ThemeColors;
import '../../core/theme/motion.dart';
import '../../core/network/app_failure.dart';
import '../../shared/widgets/app_state_widgets.dart'
    show showActionFailure, showAppFailure;
import '../../shared/widgets/bouncing_button.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../core/services/time_service.dart';
import 'outpass_actions.dart';
import 'outpass_format.dart';
import 'outpass_painters.dart';

class NewOutpassRequestForm extends StatefulWidget {
  final Map<String, dynamic>? profile;
  final Map<String, dynamic>? activePass;
  final VoidCallback? onViewActivePass;
  final VoidCallback? onPassCancelled;
  final VoidCallback onSubmitted;
  final bool enabled;

  const NewOutpassRequestForm({
    super.key,
    required this.profile,
    this.activePass,
    this.onViewActivePass,
    this.onPassCancelled,
    required this.onSubmitted,
    this.enabled = true,
  });

  @override
  State<NewOutpassRequestForm> createState() => _NewOutpassRequestFormState();
}

class _LeaveTypeMeta {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  const _LeaveTypeMeta({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });
}

class _NewOutpassRequestFormState extends State<NewOutpassRequestForm> {
  final _supabase = Supabase.instance.client;
  final _destinationController = TextEditingController();
  final _purposeController = TextEditingController();
  static final _dashedPainter = DashedLinePainter();

  // Cached formatters
  static final _shortDateFormatter = DateFormat('EEE, dd MMM');
  static final _timeFormatter = DateFormat('h:mm a');

  String _leaveType = 'Day Out';
  DateTime? _departureDate;
  TimeOfDay? _departureTime;
  DateTime? _returnDate;
  TimeOfDay? _returnTime;
  bool _isLoading = false;

  static const List<_LeaveTypeMeta> _leaveTypes = [
    _LeaveTypeMeta(
      title: 'Day Out',
      subtitle: 'Return same day before 9:00 PM',
      icon: Icons.wb_sunny_rounded,
      color: Color(0xFF10B981),
    ),
    _LeaveTypeMeta(
      title: 'Night Out',
      subtitle: 'Overnight stay outside hostel',
      icon: Icons.nightlight_round,
      color: Color(0xFF6366F1),
    ),
    _LeaveTypeMeta(
      title: 'Weekend',
      subtitle: 'Trip home or multi-day leave',
      icon: Icons.weekend_rounded,
      color: Color(0xFFF59E0B),
    ),
    _LeaveTypeMeta(
      title: 'Emergency',
      subtitle: 'Urgent medical or family need',
      icon: Icons.emergency_rounded,
      color: Color(0xFFEF4444),
    ),
    _LeaveTypeMeta(
      title: 'Late Curfew',
      subtitle: 'Extended entry beyond 9:00 PM',
      icon: Icons.more_time_rounded,
      color: Color(0xFF8B5CF6),
    ),
  ];

  static const List<Map<String, dynamic>> _quickDestinations = [
    {'name': 'Home', 'icon': Icons.home_rounded},
    {'name': 'City Mall', 'icon': Icons.local_mall_rounded},
    {'name': 'Library / Campus', 'icon': Icons.school_rounded},
    {'name': 'Hospital / Clinic', 'icon': Icons.local_hospital_rounded},
    {'name': 'Railway Station', 'icon': Icons.train_rounded},
    {'name': 'Nearby Cafe', 'icon': Icons.local_cafe_rounded},
  ];

  static const List<String> _quickPurposes = [
    'Family Visit',
    'Shopping',
    'Medical Checkup',
    'Project Work',
    'Personal Work',
  ];

  @override
  void initState() {
    super.initState();
    _applySmartDefaults('Day Out');
    _destinationController.addListener(() => setState(() {}));
    _purposeController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _destinationController.dispose();
    _purposeController.dispose();
    super.dispose();
  }

  void _applySmartDefaults(String leaveType) {
    final now = TimeService.now();
    _leaveType = leaveType;

    switch (leaveType) {
      case 'Day Out':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour >= 20) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
          _departureTime = const TimeOfDay(hour: 9, minute: 0);
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        } else {
          final nextHour = (now.minute > 30) ? (now.hour + 1) % 24 : now.hour;
          _departureTime = TimeOfDay(
            hour: nextHour < 8 ? 8 : nextHour,
            minute: (now.minute > 30) ? 0 : 30,
          );
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        }
        break;

      case 'Night Out':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
        }
        _departureTime = const TimeOfDay(hour: 18, minute: 30);
        _returnDate = _departureDate!.add(const Duration(days: 1));
        _returnTime = const TimeOfDay(hour: 8, minute: 0);
        break;

      case 'Weekend':
        int daysUntilSaturday = (DateTime.saturday - now.weekday) % 7;
        if (daysUntilSaturday == 0 && now.hour >= 9) {
          daysUntilSaturday = 7;
        }
        final sat = now.add(Duration(days: daysUntilSaturday));
        final sun = sat.add(const Duration(days: 1));
        _departureDate = DateTime(sat.year, sat.month, sat.day);
        _departureTime = const TimeOfDay(hour: 9, minute: 0);
        _returnDate = DateTime(sun.year, sun.month, sun.day);
        _returnTime = const TimeOfDay(hour: 20, minute: 30);
        break;

      case 'Emergency':
        _departureDate = DateTime(now.year, now.month, now.day);
        _departureTime = TimeOfDay(hour: now.hour, minute: now.minute);
        final emergencyReturn = now.add(const Duration(hours: 4));
        _returnDate = DateTime.utc(
          emergencyReturn.year,
          emergencyReturn.month,
          emergencyReturn.day,
        );
        _returnTime = TimeOfDay(
          hour: emergencyReturn.hour,
          minute: emergencyReturn.minute,
        );
        break;

      case 'Late Curfew':
        _departureDate = DateTime(now.year, now.month, now.day);
        if (now.hour >= 19) {
          _departureDate = _departureDate!.add(const Duration(days: 1));
        }
        _departureTime = const TimeOfDay(hour: 19, minute: 0);
        _returnDate = _departureDate;
        _returnTime = const TimeOfDay(hour: 22, minute: 30);
        break;
    }
  }

  String _formatTimeOfDay(TimeOfDay? time) {
    if (time == null) return '—';
    final dt = DateTime(2026, 1, 1, time.hour, time.minute);
    return _timeFormatter.format(dt);
  }

  String _calculateDuration() {
    if (_departureDate == null ||
        _departureTime == null ||
        _returnDate == null ||
        _returnTime == null) {
      return '—';
    }

    final dep = DateTime(
      _departureDate!.year,
      _departureDate!.month,
      _departureDate!.day,
      _departureTime!.hour,
      _departureTime!.minute,
    );
    final ret = DateTime(
      _returnDate!.year,
      _returnDate!.month,
      _returnDate!.day,
      _returnTime!.hour,
      _returnTime!.minute,
    );

    if (ret.isBefore(dep)) return 'Invalid';

    final diff = ret.difference(dep);
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;

    if (days > 0) {
      if (hours > 0) return '${days}d ${hours}h';
      return '${days}d';
    }
    if (hours > 0) {
      if (minutes > 0) return '${hours}h ${minutes}m';
      return '${hours}h';
    }
    return '${minutes}m';
  }

  Future<void> _pickDate({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final now = TimeService.now();
    final initialDate = isDeparture
        ? (_departureDate ?? now)
        : (_returnDate ?? _departureDate ?? now);
    final firstDate = now.subtract(const Duration(days: 1));
    final lastDate = now.add(const Duration(days: 45));

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate.isBefore(firstDate)
          ? firstDate
          : initialDate.isAfter(lastDate)
          ? lastDate
          : initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ThemeColors.isDark
              ? const ColorScheme.dark(
                  primary: Color(0xFF81C784),
                  onPrimary: Color(0xFF0F1A13),
                  surface: Color(0xFF19241E),
                  onSurface: Colors.white,
                )
              : ColorScheme.light(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  surface: Colors.white,
                  onSurface: ThemeColors.ink900,
                ),
        ),
        child: child!,
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        if (isDeparture) {
          _departureDate = picked;
          if (_returnDate != null && _returnDate!.isBefore(picked)) {
            _returnDate = picked;
          }
        } else {
          _returnDate = picked;
        }
      });
    }
  }

  Future<void> _pickTime({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final initialTime = isDeparture
        ? (_departureTime ?? TimeOfDay.now())
        : (_returnTime ?? const TimeOfDay(hour: 21, minute: 0));

    final picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ThemeColors.isDark
              ? const ColorScheme.dark(
                  primary: Color(0xFF81C784),
                  onPrimary: Color(0xFF0F1A13),
                  surface: Color(0xFF19241E),
                  onSurface: Colors.white,
                )
              : ColorScheme.light(
                  primary: ThemeColors.brand700,
                  onPrimary: Colors.white,
                  surface: Colors.white,
                  onSurface: ThemeColors.ink900,
                ),
        ),
        child: child!,
      ),
    );

    if (picked != null && mounted) {
      setState(() {
        if (isDeparture) {
          _departureTime = picked;
        } else {
          _returnTime = picked;
        }
      });
    }
  }

  Future<void> _submitOutpass() async {
    if (!mounted || _isLoading || !widget.enabled) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to submit an outpass.',
      );
      return;
    }

    final purpose = _purposeController.text.trim();
    final leaveType = _leaveType;
    final destination = _destinationController.text.trim();
    if (destination.isEmpty) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please specify your destination'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (_departureDate == null ||
        _departureTime == null ||
        _returnDate == null ||
        _returnTime == null) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select departure and return times'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final departure = TimeService.utcFromIst(
      _departureDate!.year,
      _departureDate!.month,
      _departureDate!.day,
      _departureTime!.hour,
      _departureTime!.minute,
    );
    final returnDt = TimeService.utcFromIst(
      _returnDate!.year,
      _returnDate!.month,
      _returnDate!.day,
      _returnTime!.hour,
      _returnTime!.minute,
    );

    final nowUtc = TimeService.nowUtc();
    if (!returnDt.isAfter(departure) ||
        !returnDt.isAfter(nowUtc) ||
        departure.isBefore(nowUtc.subtract(const Duration(minutes: 1)))) {
      unawaited(HapticFeedback.heavyImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose a future departure and a later return time'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final qrPayload = json.encode({
      'student_id': user.id,
      'student_name': widget.profile?['name'] ?? 'Unknown',
      'room_no': widget.profile?['room_no'] ?? '',
      'destination': destination,
      'departure': departure.toIso8601String(),
      'return': returnDt.toIso8601String(),
      'leave_type': leaveType,
      'issued_at': TimeService.nowUtc().toIso8601String(),
    });

    try {
      FocusScope.of(context).unfocus();
      setState(() => _isLoading = true);
      unawaited(HapticFeedback.mediumImpact());

      // Guard: Enforce single active pass rule at database query level
      final activeCheck = await _supabase
          .from('outpasses')
          .select('id, status')
          .eq('student_id', user.id)
          .or(
            'status.eq.pending,status.eq.approved,status.eq.Pending,status.eq.Approved',
          )
          .gt('return_time', nowUtc.toIso8601String())
          .limit(1)
          .timeout(const Duration(seconds: 15));

      if (activeCheck.isNotEmpty) {
        unawaited(HapticFeedback.heavyImpact());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'You already have an active outpass. Only one pass is allowed at a time.',
            ),
            backgroundColor: ThemeColors.statusDanger,
            behavior: SnackBarBehavior.floating,
          ),
        );
        widget.onSubmitted();
        return;
      }

      if (!mounted || _supabase.auth.currentUser?.id != user.id) return;
      await _supabase
          .from('outpasses')
          .insert({
            'student_id': user.id,
            'leave_type': leaveType,
            'destination': destination,
            'purpose': purpose,
            'departure_time': departure.toIso8601String(),
            'return_time': returnDt.toIso8601String(),
            'status': 'pending',
            'qr_code_data': qrPayload,
          })
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      _destinationController.clear();
      _purposeController.clear();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Outpass request submitted.')),
      );

      widget.onSubmitted();

      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
    } catch (e) {
      if (!mounted) return;
      showActionFailure(context, e, fallback: 'Could not submit your outpass.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _confirmWithdrawPass(String passId) async {
    if (!mounted || _isLoading || !widget.enabled) return;
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to withdraw an outpass.',
      );
      return;
    }
    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ThemeColors.isDark
            ? const Color(0xFF1C2721)
            : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Withdraw Request?',
          style: TextStyle(
            color: ThemeColors.ink900,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to cancel this pending outpass request? You will be able to submit a new request immediately.',
          style: TextStyle(color: ThemeColors.ink500, fontSize: 13),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Keep It',
                style: TextStyle(color: ThemeColors.ink500),
              ),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: ThemeColors.statusDanger,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Withdraw',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true &&
        mounted &&
        !_isLoading &&
        _supabase.auth.currentUser?.id == userId) {
      try {
        setState(() => _isLoading = true);
        await withdrawPendingOutpass(
          _supabase,
          passId: passId,
          residentId: userId,
        );
        unawaited(HapticFeedback.lightImpact());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Outpass request withdrawn.')),
        );
        widget.onPassCancelled?.call();
      } catch (e) {
        if (!mounted) return;
        showActionFailure(
          context,
          e,
          fallback: 'Could not withdraw this request.',
        );
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Widget _buildActivePassBlockedState(
    bool isDark,
    Map<String, dynamic> activePass,
  ) {
    final status = (activePass['status'] as String? ?? 'pending').toLowerCase();
    final destination = activePass['destination'] as String? ?? '—';
    final leaveType = activePass['leave_type'] as String? ?? 'Day Out';
    final outpassId = shortOutpassId(activePass['id']);
    final token = '#OUT-$outpassId';

    final depRaw = activePass['departure_time'];
    final retRaw = activePass['return_time'];
    final depParsed = depRaw != null
        ? TimeService.parseIst(depRaw.toString())
        : null;
    final retParsed = retRaw != null
        ? TimeService.parseIst(retRaw.toString())
        : null;
    final depStr = depParsed != null
        ? _shortDateFormatter.format(depParsed)
        : '—';
    final retStr = retParsed != null
        ? _shortDateFormatter.format(retParsed)
        : '—';

    final isPending = status == 'pending';

    return FrostedGlassCard(
      useBlur: false,
      padding: const EdgeInsets.all(22),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E2D25) : ThemeColors.mint100,
              shape: BoxShape.circle,
              border: Border.all(
                color: ThemeColors.brand700.withValues(alpha: 0.3),
                width: 1.5,
              ),
            ),
            child: Icon(
              isPending
                  ? Icons.hourglass_top_rounded
                  : Icons.lock_clock_rounded,
              size: 28,
              color: ThemeColors.brand700,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isPending ? 'Request Pending Approval' : 'Active Pass in Progress',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: ThemeColors.ink900,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Only one outpass can be active at a time per hostel policy. Complete or withdraw your current pass to request a new one.',
            style: TextStyle(
              fontSize: 13,
              color: ThemeColors.ink500,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : ThemeColors.borderCard,
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF26332C)
                            : ThemeColors.surface100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        token,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.brand700,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isPending
                            ? (isDark
                                  ? const Color(0xFF332A1C)
                                  : ThemeColors.warningBg)
                            : (isDark
                                  ? const Color(0xFF1E2D25)
                                  : ThemeColors.mint100),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isPending
                                  ? ThemeColors.statusWarning
                                  : ThemeColors.brand700,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isPending ? 'Pending' : 'Approved',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isPending
                                  ? ThemeColors.statusWarning
                                  : ThemeColors.brand700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      Icons.location_on_rounded,
                      size: 14,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        destination,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      leaveType,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: ThemeColors.ink500,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: ThemeColors.ink500,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$depStr ➔ $retStr',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ThemeColors.ink500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          BouncingButton(
            onTap: widget.onViewActivePass,
            child: Container(
              width: double.infinity,
              height: 48,
              decoration: BoxDecoration(
                color: ThemeColors.brand700,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: ThemeColors.brand700.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.badge_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'View Active Gate Pass',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isPending) ...[
            const SizedBox(height: 12),
            MotionPress(
              child: TextButton.icon(
                onPressed: _isLoading || !widget.enabled
                    ? null
                    : () => _confirmWithdrawPass(activePass['id'].toString()),
                icon: Icon(
                  Icons.cancel_outlined,
                  size: 16,
                  color: ThemeColors.statusDanger,
                ),
                label: Text(
                  'Cancel & Withdraw Request',
                  style: TextStyle(
                    color: ThemeColors.statusDanger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeColors.isDark;

    // Guard: If student already has an active pass, show blocked state card
    if (widget.activePass != null) {
      return Column(
        children: [
          if (_isLoading)
            const MotionProgress(child: LinearProgressIndicator()),
          _buildActivePassBlockedState(isDark, widget.activePass!),
        ],
      );
    }

    final studentName =
        widget.profile?['name'] as String? ?? 'Resident Student';
    final roomNo = widget.profile?['room_no'] as String? ?? '—';
    final destinationText = _destinationController.text.trim();
    final durationStr = _calculateDuration();
    final isDurationValid = durationStr != 'Invalid';

    return AbsorbPointer(
      absorbing: _isLoading || !widget.enabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Main Form Card
          FrostedGlassCard(
            useBlur: false,
            padding: const EdgeInsets.all(18),
            borderRadius: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Section Title: Leave Type
                _buildSectionTitle(
                  icon: Icons.category_rounded,
                  title: 'Select Leave Type',
                  badge: _leaveType,
                ),
                const SizedBox(height: 12),

                // Leave Type Visual Grid / Cards
                _buildLeaveTypeSelector(isDark),
                const SizedBox(height: 22),

                // Section Title: Destination
                _buildSectionTitle(
                  icon: Icons.location_on_rounded,
                  title: 'Destination',
                  badge: destinationText.isNotEmpty ? 'Set' : null,
                ),
                const SizedBox(height: 10),

                // Destination Input Field
                _buildDestinationField(isDark),
                const SizedBox(height: 10),

                // Quick Destination Chips
                _buildQuickDestinationChips(isDark),
                const SizedBox(height: 22),

                // Section Title: Travel Schedule
                _buildSectionTitle(
                  icon: Icons.calendar_month_rounded,
                  title: 'Travel Schedule',
                  badge: isDurationValid ? null : 'Check Time',
                  badgeColor: ThemeColors.statusDanger,
                ),
                const SizedBox(height: 12),

                // Unified Travel Itinerary Box
                _buildItineraryCard(isDark, durationStr, isDurationValid),
                const SizedBox(height: 10),

                // Quick Preset Timing Buttons
                _buildTimingPresets(isDark),
                const SizedBox(height: 22),

                // Section Title: Purpose (Optional)
                _buildSectionTitle(
                  icon: Icons.edit_note_rounded,
                  title: 'Purpose / Notes',
                  badge: 'Optional',
                ),
                const SizedBox(height: 10),

                // Purpose Field
                _buildPurposeField(isDark),
                const SizedBox(height: 10),

                // Quick Purpose Tags
                _buildQuickPurposeTags(isDark),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // 2. Live Gate Pass Ticket Preview
          MotionEntrance(
            index: 2,
            child: _buildLiveTicketPreview(
              isDark,
              studentName,
              roomNo,
              destinationText,
            ),
          ),

          const SizedBox(height: 20),

          // 3. Submit Request Button
          MotionEntrance(
            index: 3,
            child: _buildSubmitButton(isDark, destinationText),
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSectionTitle({
    required IconData icon,
    required String title,
    String? badge,
    Color? badgeColor,
  }) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 8,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ThemeColors.brand700),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
            ),
          ],
        ),
        if (badge != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: (badgeColor ?? ThemeColors.brand700).withValues(
                alpha: 0.12,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              badge,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.bold,
                color: badgeColor ?? ThemeColors.brand700,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLeaveTypeSelector(bool isDark) {
    return Column(
      children: _leaveTypes.map((meta) {
        final isSelected = _leaveType == meta.title;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: BouncingButton(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _applySmartDefaults(meta.title));
            },
            child: AnimatedContainer(
              duration: AppMotion.durationOf(context, AppMotion.standard),
              curve: AppMotion.enter,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isSelected
                    ? (isDark
                          ? meta.color.withValues(alpha: 0.18)
                          : meta.color.withValues(alpha: 0.1))
                    : (isDark
                          ? const Color(0xFF141C18)
                          : ThemeColors.surface50),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected
                      ? meta.color.withValues(alpha: 0.8)
                      : (isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : ThemeColors.borderCard),
                  width: isSelected ? 1.4 : 1.0,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: meta.color.withValues(alpha: 0.15),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  // Coordinated selection scale.
                  AnimatedScale(
                    scale: isSelected ? 1.1 : 1.0,
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.move,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: meta.color.withValues(
                          alpha: isSelected ? 0.25 : 0.12,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(meta.icon, size: 18, color: meta.color),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Title & Subtitle
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          meta.title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.w600,
                            color: isSelected
                                ? ThemeColors.ink900
                                : ThemeColors.ink700,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          meta.subtitle,
                          style: TextStyle(
                            fontSize: 11,
                            color: isSelected ? meta.color : ThemeColors.ink500,
                            fontWeight: isSelected
                                ? FontWeight.w500
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Radio Check Indicator
                  AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.enter,
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: isSelected ? meta.color : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected ? meta.color : ThemeColors.ink300,
                        width: isSelected ? 2 : 1.5,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 12, color: Colors.white)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDestinationField(bool isDark) {
    return TextField(
      controller: _destinationController,
      enabled: !_isLoading && widget.enabled,
      style: TextStyle(color: ThemeColors.ink900, fontSize: 14),
      decoration: InputDecoration(
        hintText: 'e.g. Phoenix Marketcity, Home, Apollo Hospital...',
        hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 13),
        prefixIcon: Icon(
          Icons.pin_drop_rounded,
          color: ThemeColors.brand700,
          size: 20,
        ),
        suffixIcon: _destinationController.text.isNotEmpty
            ? MotionPress(
                child: IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  color: ThemeColors.ink500,
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    if (!mounted) return;
                    _destinationController.clear();
                  },
                ),
              )
            : null,
        filled: true,
        fillColor: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ThemeColors.brand700, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildQuickDestinationChips(bool isDark) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: _quickDestinations.map((dest) {
          final isCurrent =
              _destinationController.text.trim().toLowerCase() ==
              dest['name'].toString().toLowerCase();
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: BouncingButton(
              onTap: () {
                HapticFeedback.selectionClick();
                _destinationController.text = dest['name'] as String;
              },
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.micro),
                curve: AppMotion.enter,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? ThemeColors.brand700
                      : (isDark
                            ? const Color(0xFF1A2420)
                            : ThemeColors.surface100),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isCurrent
                        ? ThemeColors.brand700
                        : (isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : ThemeColors.borderCard),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      dest['icon'] as IconData,
                      size: 13,
                      color: isCurrent ? Colors.white : ThemeColors.brand700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      dest['name'] as String,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isCurrent ? Colors.white : ThemeColors.ink700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildItineraryCard(
    bool isDark,
    String durationStr,
    bool isDurationValid,
  ) {
    final depDateStr = _departureDate != null
        ? _shortDateFormatter.format(_departureDate!)
        : 'Select Date';
    final depTimeStr = _formatTimeOfDay(_departureTime);
    final retDateStr = _returnDate != null
        ? _shortDateFormatter.format(_returnDate!)
        : 'Select Date';
    final retTimeStr = _formatTimeOfDay(_returnTime);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDurationValid
              ? (isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : ThemeColors.borderCard)
              : ThemeColors.statusDanger.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. DEPARTURE STEP
          _buildTimelineStep(
            isDark: isDark,
            stepName: 'Departure',
            sublabel: 'Exit Gate',
            icon: Icons.flight_takeoff_rounded,
            iconColor: ThemeColors.brand700,
            dateStr: depDateStr,
            timeStr: depTimeStr,
            onDateTap: () => _pickDate(isDeparture: true),
            onTimeTap: () => _pickTime(isDeparture: true),
          ),

          // Divider between Departure and Return
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              thickness: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : ThemeColors.borderCard,
            ),
          ),

          // 2. RETURN STEP
          _buildTimelineStep(
            isDark: isDark,
            stepName: 'Return Curfew',
            sublabel: 'Hostel Entry',
            icon: Icons.flight_land_rounded,
            iconColor: const Color(0xFFF59E0B),
            dateStr: retDateStr,
            timeStr: retTimeStr,
            onDateTap: () => _pickDate(isDeparture: false),
            onTimeTap: () => _pickTime(isDeparture: false),
          ),

          const SizedBox(height: 12),

          // 3. TRIP DURATION SUMMARY FOOTER
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
            decoration: BoxDecoration(
              color: isDurationValid
                  ? (isDark
                        ? const Color(0xFF1B2820)
                        : ThemeColors.mint100.withValues(alpha: 0.6))
                  : ThemeColors.statusDanger.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDurationValid
                    ? (isDark
                          ? const Color(0xFF81C784).withValues(alpha: 0.25)
                          : ThemeColors.brand700.withValues(alpha: 0.2))
                    : ThemeColors.statusDanger.withValues(alpha: 0.3),
                width: 1,
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isDurationValid
                          ? Icons.timelapse_rounded
                          : Icons.warning_amber_rounded,
                      size: 15,
                      color: isDurationValid
                          ? (isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                          : ThemeColors.statusDanger,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Trip Duration',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? const Color(0xFFB0C4B8)
                              : ThemeColors.ink500,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDurationValid
                        ? (isDark
                              ? const Color(0xFF263D30)
                              : ThemeColors.brand700.withValues(alpha: 0.12))
                        : ThemeColors.statusDanger.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isDurationValid
                        ? durationStr
                        : 'Return must be after departure',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: isDurationValid
                          ? (isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                          : ThemeColors.statusDanger,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineStep({
    required bool isDark,
    required String stepName,
    required String sublabel,
    required IconData icon,
    required Color iconColor,
    required String dateStr,
    required String timeStr,
    required VoidCallback onDateTap,
    required VoidCallback onTimeTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header Row: Icon + Step Name + Subtitle Badge
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: isDark ? 0.2 : 0.12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: iconColor.withValues(alpha: 0.3),
                  width: 1,
                ),
              ),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                stepName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E2822)
                      : ThemeColors.surface100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sublabel,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: ThemeColors.ink500,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Date & Time Buttons Row
        Row(
          children: [
            // Date Picker Button (Flex 3)
            Expanded(
              flex: 3,
              child: BouncingButton(
                onTap: onDateTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1C2721) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : ThemeColors.borderCard,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_rounded,
                        size: 13,
                        color: iconColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          dateStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Time Picker Button (Flex 2)
            Expanded(
              flex: 2,
              child: BouncingButton(
                onTap: onTimeTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8.5,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1C2721) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : ThemeColors.borderCard,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.access_time_rounded,
                        size: 13,
                        color: iconColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          timeStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimingPresets(bool isDark) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _buildPresetChip('⚡ Today 9 PM', () {
            final now = TimeService.now();
            // Round up to the next 15-minute slot (rolls the hour over correctly).
            final extra = (15 - now.minute % 15) % 15;
            final start = DateTime.utc(
              now.year,
              now.month,
              now.day,
              now.hour,
              now.minute,
            ).add(Duration(minutes: extra));
            setState(() {
              _departureDate = DateTime(start.year, start.month, start.day);
              _departureTime = TimeOfDay(
                hour: start.hour,
                minute: start.minute,
              );
              _returnDate = _departureDate;
              _returnTime = const TimeOfDay(hour: 21, minute: 0);
            });
          }),
          const SizedBox(width: 6),
          _buildPresetChip('🌙 Overnight', () {
            final now = TimeService.now();
            setState(() {
              _departureDate = DateTime(now.year, now.month, now.day);
              if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
                _departureDate = _departureDate!.add(const Duration(days: 1));
              }
              _departureTime = const TimeOfDay(hour: 18, minute: 30);
              _returnDate = _departureDate!.add(const Duration(days: 1));
              _returnTime = const TimeOfDay(hour: 8, minute: 0);
            });
          }),
          const SizedBox(width: 6),
          _buildPresetChip('🗓️ Weekend Trip', () {
            final now = TimeService.now();
            int daysUntilSat = (DateTime.saturday - now.weekday) % 7;
            if (daysUntilSat == 0 && now.hour >= 9) {
              daysUntilSat = 7;
            }
            final sat = now.add(Duration(days: daysUntilSat));
            final sun = sat.add(const Duration(days: 1));
            setState(() {
              _departureDate = DateTime(sat.year, sat.month, sat.day);
              _departureTime = const TimeOfDay(hour: 9, minute: 0);
              _returnDate = DateTime(sun.year, sun.month, sun.day);
              _returnTime = const TimeOfDay(hour: 20, minute: 30);
            });
          }),
        ],
      ),
    );
  }

  Widget _buildPresetChip(String label, VoidCallback onTap) {
    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: ThemeColors.isDark
              ? const Color(0xFF1A2420)
              : ThemeColors.surface100,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: ThemeColors.isDark
                ? Colors.white.withValues(alpha: 0.06)
                : ThemeColors.borderCard,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: ThemeColors.ink700,
          ),
        ),
      ),
    );
  }

  Widget _buildPurposeField(bool isDark) {
    return TextField(
      controller: _purposeController,
      enabled: !_isLoading && widget.enabled,
      maxLines: 2,
      style: TextStyle(color: ThemeColors.ink900, fontSize: 13.5),
      decoration: InputDecoration(
        hintText: 'Brief explanation for warden approval (e.g. buying books, family dinner)...',
        hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 12.5),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Icon(
            Icons.edit_note_rounded,
            color: ThemeColors.brand700,
            size: 22,
          ),
        ),
        filled: true,
        fillColor: isDark ? const Color(0xFF141C18) : ThemeColors.surface50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : ThemeColors.borderCard,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ThemeColors.brand700, width: 1.5),
        ),
      ),
    );
  }

  Widget _buildQuickPurposeTags(bool isDark) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: _quickPurposes.map((p) {
        final isCurrent = _purposeController.text.trim() == p;
        return BouncingButton(
          onTap: () {
            HapticFeedback.selectionClick();
            _purposeController.text = p;
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: isCurrent
                  ? ThemeColors.brand700
                  : (isDark ? const Color(0xFF1A2420) : ThemeColors.surface100),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isCurrent
                    ? ThemeColors.brand700
                    : (isDark
                          ? Colors.white.withValues(alpha: 0.06)
                          : ThemeColors.borderCard),
              ),
            ),
            child: Text(
              p,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: isCurrent ? ThemeColors.onBrand : ThemeColors.ink700,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLiveTicketPreview(
    bool isDark,
    String name,
    String roomNo,
    String destination,
  ) {
    final depDateStr = _departureDate != null
        ? _shortDateFormatter.format(_departureDate!)
        : '—';
    final depTimeStr = _formatTimeOfDay(_departureTime);
    final retDateStr = _returnDate != null
        ? _shortDateFormatter.format(_returnDate!)
        : '—';
    final retTimeStr = _formatTimeOfDay(_returnTime);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141C18) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : ThemeColors.borderCard,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          // Banner Top
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1C2721) : const Color(0xFF3A655B),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(15),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.confirmation_number_outlined,
                      color: Colors.white,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'GATE PASS PREVIEW • DRAFT',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _leaveType.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Ticket Body
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: ThemeColors.ink900,
                          ),
                        ),
                        Text(
                          'Room $roomNo • Hostelite',
                          style: TextStyle(
                            fontSize: 11,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF332A1C)
                            : ThemeColors.warningBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: ThemeColors.statusWarning.withValues(
                            alpha: 0.3,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: ThemeColors.statusWarning,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Draft / Pending',
                              style: TextStyle(
                                color: ThemeColors.statusWarning,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Route Row
                Row(
                  children: [
                    Icon(
                      Icons.radio_button_checked,
                      size: 13,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'Hostel Gate',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: ThemeColors.ink700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: CustomPaint(painter: _dashedPainter),
                      ),
                    ),
                    const Icon(
                      Icons.location_on,
                      size: 13,
                      color: Color(0xFFEF4444),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        destination.isEmpty ? 'Your Destination' : destination,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: destination.isEmpty
                              ? ThemeColors.ink500
                              : ThemeColors.ink900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Timings Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Out: $depDateStr • $depTimeStr',
                        style: TextStyle(
                          fontSize: 11,
                          color: ThemeColors.ink500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'In: $retDateStr • $retTimeStr',
                        style: TextStyle(
                          fontSize: 11,
                          color: ThemeColors.tertiary,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Perforated Divider
          Row(
            children: [
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: ThemeColors.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(10),
                  ),
                ),
              ),
              Expanded(child: CustomPaint(painter: _dashedPainter)),
              Container(
                width: 10,
                height: 18,
                decoration: BoxDecoration(
                  color: ThemeColors.surface0,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(10),
                  ),
                ),
              ),
            ],
          ),

          // Ticket Footer
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'TOKEN: #OUT-DRAFT',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    color: ThemeColors.ink500,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Verified by Security on Gate Exit',
                  style: TextStyle(fontSize: 10, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmitButton(bool isDark, String destination) {
    return BouncingButton(
      onTap: _isLoading || !widget.enabled ? null : _submitOutpass,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [const Color(0xFF4CAF50), const Color(0xFF2E7D32)]
                : [ThemeColors.brand700, const Color(0xFF235547)],
          ),
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: (isDark ? const Color(0xFF4CAF50) : ThemeColors.brand700)
                  .withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          child: _isLoading
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: MotionProgress(
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.2,
                    ),
                  ),
                )
              : const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.send_rounded, color: Colors.white, size: 19),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Submit Outpass Request',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
