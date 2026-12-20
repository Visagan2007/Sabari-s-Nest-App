import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_failure.dart';
import '../../core/services/time_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/app_state_widgets.dart'
    show showActionFailure, showAppFailure;
import '../../shared/widgets/bouncing_button.dart';
import 'outpass_actions.dart';
import 'outpass_form_sections.dart';
import 'outpass_ticket_preview.dart';

class NewOutpassRequestForm extends StatefulWidget {
  final Map<String, dynamic>? profile;
  final Map<String, dynamic>? activePass;
  final VoidCallback? onViewActivePass;
  final VoidCallback? onPassCancelled;
  final VoidCallback onSubmitted;
  final bool enabled;
  final SupabaseClient? client;

  /// Optional server-issued `SN2.` pass envelope embedded into `qr_code_data`.
  final String? signedQrToken;

  const NewOutpassRequestForm({
    super.key,
    required this.profile,
    this.activePass,
    this.onViewActivePass,
    this.onPassCancelled,
    required this.onSubmitted,
    this.enabled = true,
    this.client,
    this.signedQrToken,
  });

  @override
  State<NewOutpassRequestForm> createState() => _NewOutpassRequestFormState();
}

class _NewOutpassRequestFormState extends State<NewOutpassRequestForm> {
  final _destinationController = TextEditingController();
  final _purposeController = TextEditingController();

  static final _shortDateFormatter = DateFormat('EEE, dd MMM');
  static final _timeFormatter = DateFormat('h:mm a');

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;

  String _leaveType = 'Day Out';
  DateTime? _departureDate;
  TimeOfDay? _departureTime;
  DateTime? _returnDate;
  TimeOfDay? _returnTime;
  bool _isLoading = false;

  static DateTime _calendarDate(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);

  static String _nonEmptyText(Object? value, String fallback) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return fallback;
    return text;
  }

  @override
  void initState() {
    super.initState();
    _applySmartDefaults('Day Out');
  }

  @override
  void didUpdateWidget(NewOutpassRequestForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePass != null && widget.activePass == null) {
      _applySmartDefaults(_leaveType);
    }
  }

  @override
  void dispose() {
    _destinationController.dispose();
    _purposeController.dispose();
    super.dispose();
  }

  void _applySmartDefaults(String leaveType) {
    final now = TimeService.now();
    final today = _calendarDate(now);
    _leaveType = leaveType;

    switch (leaveType) {
      case 'Day Out':
        if (now.hour >= 20) {
          _departureDate = today.add(const Duration(days: 1));
          _departureTime = const TimeOfDay(hour: 9, minute: 0);
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        } else {
          final nextHour = (now.minute > 30) ? (now.hour + 1) % 24 : now.hour;
          _departureDate = today;
          _departureTime = TimeOfDay(
            hour: nextHour < 8 ? 8 : nextHour,
            minute: (now.minute > 30) ? 0 : 30,
          );
          _returnDate = _departureDate;
          _returnTime = const TimeOfDay(hour: 21, minute: 0);
        }

      case 'Night Out':
        var depDate = today;
        if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
          depDate = depDate.add(const Duration(days: 1));
        }
        _departureDate = depDate;
        _departureTime = const TimeOfDay(hour: 18, minute: 30);
        _returnDate = depDate.add(const Duration(days: 1));
        _returnTime = const TimeOfDay(hour: 8, minute: 0);

      case 'Weekend':
        var daysUntilSaturday = (DateTime.saturday - now.weekday) % 7;
        if (daysUntilSaturday == 0 && now.hour >= 9) {
          daysUntilSaturday = 7;
        }
        final sat = today.add(Duration(days: daysUntilSaturday));
        final sun = sat.add(const Duration(days: 1));
        _departureDate = sat;
        _departureTime = const TimeOfDay(hour: 9, minute: 0);
        _returnDate = sun;
        _returnTime = const TimeOfDay(hour: 20, minute: 30);

      case 'Emergency':
        final depInstant = TimeService.istWallClock(
          now.year,
          now.month,
          now.day,
          now.hour,
          now.minute,
        ).add(const Duration(minutes: 1));
        final emergencyReturn = depInstant.add(const Duration(hours: 4));
        _departureDate = _calendarDate(depInstant);
        _departureTime = TimeOfDay(
          hour: depInstant.hour,
          minute: depInstant.minute,
        );
        _returnDate = _calendarDate(emergencyReturn);
        _returnTime = TimeOfDay(
          hour: emergencyReturn.hour,
          minute: emergencyReturn.minute,
        );

      case 'Late Curfew':
        var depDate = today;
        if (now.hour >= 19) {
          depDate = depDate.add(const Duration(days: 1));
        }
        _departureDate = depDate;
        _departureTime = const TimeOfDay(hour: 19, minute: 0);
        _returnDate = depDate;
        _returnTime = const TimeOfDay(hour: 22, minute: 30);
    }
  }

  DateTime _roundedQuarterSlot(DateTime now) {
    final remainder = now.minute % 15;
    final extra = (remainder == 0 && now.second == 0) ? 0 : 15 - remainder;
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    ).add(Duration(minutes: extra));
  }

  bool _canUseTodayNinePm(DateTime now) {
    final today = _calendarDate(now);
    final today9Pm = DateTime.utc(today.year, today.month, today.day, 21);
    return _roundedQuarterSlot(now).isBefore(today9Pm);
  }

  void _applyNinePmPreset() {
    final now = TimeService.now();
    final today = _calendarDate(now);
    final start = _roundedQuarterSlot(now);
    final today9Pm = DateTime.utc(today.year, today.month, today.day, 21);

    setState(() {
      if (start.isBefore(today9Pm)) {
        _departureDate = today;
        _departureTime = TimeOfDay(hour: start.hour, minute: start.minute);
        _returnDate = today;
        _returnTime = const TimeOfDay(hour: 21, minute: 0);
      } else {
        final tomorrow = today.add(const Duration(days: 1));
        _departureDate = tomorrow;
        _departureTime = const TimeOfDay(hour: 9, minute: 0);
        _returnDate = tomorrow;
        _returnTime = const TimeOfDay(hour: 21, minute: 0);
      }
    });
  }

  void _applyOvernightPreset() {
    final now = TimeService.now();
    var depDate = _calendarDate(now);
    if (now.hour > 18 || (now.hour == 18 && now.minute >= 30)) {
      depDate = depDate.add(const Duration(days: 1));
    }
    setState(() {
      _departureDate = depDate;
      _departureTime = const TimeOfDay(hour: 18, minute: 30);
      _returnDate = depDate.add(const Duration(days: 1));
      _returnTime = const TimeOfDay(hour: 8, minute: 0);
    });
  }

  void _applyWeekendPreset() {
    final now = TimeService.now();
    final today = _calendarDate(now);
    var daysUntilSat = (DateTime.saturday - now.weekday) % 7;
    if (daysUntilSat == 0 && now.hour >= 9) {
      daysUntilSat = 7;
    }
    final sat = today.add(Duration(days: daysUntilSat));
    final sun = sat.add(const Duration(days: 1));
    setState(() {
      _departureDate = sat;
      _departureTime = const TimeOfDay(hour: 9, minute: 0);
      _returnDate = sun;
      _returnTime = const TimeOfDay(hour: 20, minute: 30);
    });
  }

  String _formatTimeOfDay(TimeOfDay? time) {
    if (time == null) return '—';
    final dt = DateTime.utc(2026, 1, 1, time.hour, time.minute);
    return _timeFormatter.format(dt);
  }

  String _calculateDuration() {
    if (_departureDate == null ||
        _departureTime == null ||
        _returnDate == null ||
        _returnTime == null) {
      return '—';
    }

    final dep = TimeService.utcFromIst(
      _departureDate!.year,
      _departureDate!.month,
      _departureDate!.day,
      _departureTime!.hour,
      _departureTime!.minute,
    );
    final ret = TimeService.utcFromIst(
      _returnDate!.year,
      _returnDate!.month,
      _returnDate!.day,
      _returnTime!.hour,
      _returnTime!.minute,
    );

    if (!ret.isAfter(dep)) return 'Invalid';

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

  ThemeData _pickerTheme(BuildContext dialogContext) {
    final palette = AppPalette.of(dialogContext);
    final theme = Theme.of(dialogContext);
    return theme.copyWith(
      colorScheme: palette.isDark
          ? ColorScheme.dark(
              primary: palette.brand700,
              onPrimary: palette.onBrand,
              surface: palette.surface0,
              onSurface: palette.ink900,
            )
          : ColorScheme.light(
              primary: palette.brand700,
              onPrimary: palette.onBrand,
              surface: palette.surface0,
              onSurface: palette.ink900,
            ),
    );
  }

  Future<void> _pickDate({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final today = _calendarDate(TimeService.now());
    final firstDate = today;
    final lastDate = today.add(const Duration(days: 45));
    final current = isDeparture
        ? (_departureDate ?? today)
        : (_returnDate ?? _departureDate ?? today);
    final normalizedCurrent = _calendarDate(current);
    final initialDate = normalizedCurrent.isBefore(firstDate)
        ? firstDate
        : normalizedCurrent.isAfter(lastDate)
        ? lastDate
        : normalizedCurrent;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (dialogContext, child) =>
          Theme(data: _pickerTheme(dialogContext), child: child!),
    );

    if (picked == null || !mounted) return;
    final normalizedPicked = _calendarDate(picked);
    setState(() {
      if (isDeparture) {
        _departureDate = normalizedPicked;
        if (_returnDate != null && _returnDate!.isBefore(normalizedPicked)) {
          _returnDate = normalizedPicked;
        }
      } else {
        _returnDate = normalizedPicked;
      }
    });
  }

  Future<void> _pickTime({required bool isDeparture}) async {
    if (_isLoading || !widget.enabled) return;
    unawaited(HapticFeedback.selectionClick());
    final now = TimeService.now();
    final initialTime = isDeparture
        ? (_departureTime ?? TimeOfDay(hour: now.hour, minute: now.minute))
        : (_returnTime ?? const TimeOfDay(hour: 21, minute: 0));

    final picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (dialogContext, child) =>
          Theme(data: _pickerTheme(dialogContext), child: child!),
    );

    if (picked == null || !mounted) return;
    setState(() {
      if (isDeparture) {
        _departureTime = picked;
      } else {
        _returnTime = picked;
      }
    });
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

    final explicitSignedToken = widget.signedQrToken?.trim() ?? '';
    final qrPayload = explicitSignedToken.startsWith('SN2.')
        ? explicitSignedToken
        : json.encode({
            'student_id': user.id,
            'student_name': _nonEmptyText(widget.profile?['name'], 'Unknown'),
            'room_no': widget.profile?['room_no']?.toString().trim() ?? '',
            'destination': destination,
            'departure': departure.toIso8601String(),
            'return': returnDt.toIso8601String(),
            'leave_type': leaveType,
            'issued_at': nowUtc.toIso8601String(),
          });

    final palette = AppPalette.of(context);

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

      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != user.id) {
        throw const AppSessionExpiredException();
      }
      if (!widget.enabled) return;

      if (activeCheck.isNotEmpty) {
        unawaited(HapticFeedback.heavyImpact());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'You already have an active outpass. Only one pass is allowed at a time.',
            ),
            backgroundColor: palette.statusDanger,
            behavior: SnackBarBehavior.floating,
          ),
        );
        widget.onSubmitted();
        return;
      }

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
      if (_supabase.auth.currentUser?.id != user.id) {
        throw const AppSessionExpiredException();
      }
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

  Future<void> _confirmWithdrawPass(String? rawPassId) async {
    final passId = rawPassId?.trim() ?? '';
    if (!mounted || _isLoading || !widget.enabled || passId.isEmpty) return;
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
      builder: (ctx) {
        final palette = AppPalette.of(ctx);
        return AlertDialog(
          backgroundColor: palette.isDark
              ? const Color(0xFF1C2721)
              : palette.surface0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Withdraw Request?',
            style: TextStyle(
              color: palette.ink900,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            'Are you sure you want to cancel this pending outpass request? You will be able to submit a new request immediately.',
            style: TextStyle(color: palette.ink700, fontSize: 13),
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('Keep It', style: TextStyle(color: palette.ink700)),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.statusDanger,
                  foregroundColor: palette.isDark
                      ? const Color(0xFF1F0B0D)
                      : Colors.white,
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
        );
      },
    );

    final activeId = widget.activePass?['id']?.toString().trim() ?? '';
    if (confirmed == true &&
        mounted &&
        !_isLoading &&
        widget.enabled &&
        activeId == passId &&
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
        if (_supabase.auth.currentUser?.id != userId) {
          throw const AppSessionExpiredException();
        }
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

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final activePass = widget.activePass;

    if (activePass != null) {
      return Column(
        children: [
          if (_isLoading)
            const MotionProgress(
              child: LinearProgressIndicator(
                semanticsLabel: 'Withdrawing outpass request',
              ),
            ),
          OutpassActiveBlockedCard(
            activePass: activePass,
            isLoading: _isLoading,
            enabled: widget.enabled,
            onViewActivePass: widget.onViewActivePass,
            onWithdraw: _confirmWithdrawPass,
          ),
        ],
      );
    }

    final studentName = _nonEmptyText(
      widget.profile?['name'],
      'Resident Student',
    );
    final roomNo = _nonEmptyText(widget.profile?['room_no'], '—');
    final durationStr = _calculateDuration();
    final isDurationValid = durationStr != 'Invalid';
    final formInteractive = !_isLoading && widget.enabled;

    final depDateStr = _departureDate != null
        ? _shortDateFormatter.format(_departureDate!)
        : 'Select Date';
    final depTimeStr = _formatTimeOfDay(_departureTime);
    final retDateStr = _returnDate != null
        ? _shortDateFormatter.format(_returnDate!)
        : 'Select Date';
    final retTimeStr = _formatTimeOfDay(_returnTime);

    return AbsorbPointer(
      absorbing: !formInteractive,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FrostedGlassCard(
            useBlur: false,
            padding: const EdgeInsets.all(18),
            borderRadius: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OutpassSectionTitle(
                  icon: Icons.category_rounded,
                  title: 'Select Leave Type',
                  badge: _leaveType,
                ),
                const SizedBox(height: 12),
                OutpassLeaveTypeSelector(
                  selectedLeaveType: _leaveType,
                  enabled: formInteractive,
                  onSelected: (title) =>
                      setState(() => _applySmartDefaults(title)),
                ),
                const SizedBox(height: 22),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _destinationController,
                  builder: (context, value, _) => OutpassSectionTitle(
                    icon: Icons.location_on_rounded,
                    title: 'Destination',
                    badge: value.text.trim().isNotEmpty ? 'Set' : null,
                  ),
                ),
                const SizedBox(height: 10),
                OutpassDestinationField(
                  controller: _destinationController,
                  enabled: formInteractive,
                ),
                const SizedBox(height: 10),
                OutpassQuickDestinationChips(
                  controller: _destinationController,
                  enabled: formInteractive,
                ),
                const SizedBox(height: 22),
                OutpassSectionTitle(
                  icon: Icons.calendar_month_rounded,
                  title: 'Travel Schedule',
                  badge: isDurationValid ? null : 'Check Time',
                  badgeColor: palette.statusDanger,
                ),
                const SizedBox(height: 12),
                OutpassItineraryCard(
                  depDateStr: depDateStr,
                  depTimeStr: depTimeStr,
                  retDateStr: retDateStr,
                  retTimeStr: retTimeStr,
                  durationStr: durationStr,
                  isDurationValid: isDurationValid,
                  enabled: formInteractive,
                  onPickDepartureDate: () => _pickDate(isDeparture: true),
                  onPickDepartureTime: () => _pickTime(isDeparture: true),
                  onPickReturnDate: () => _pickDate(isDeparture: false),
                  onPickReturnTime: () => _pickTime(isDeparture: false),
                ),
                const SizedBox(height: 10),
                OutpassTimingPresets(
                  canUseTodayNinePm: _canUseTodayNinePm(TimeService.now()),
                  enabled: formInteractive,
                  onSelectNinePm: _applyNinePmPreset,
                  onSelectOvernight: _applyOvernightPreset,
                  onSelectWeekend: _applyWeekendPreset,
                ),
                const SizedBox(height: 22),
                const OutpassSectionTitle(
                  icon: Icons.edit_note_rounded,
                  title: 'Purpose / Notes',
                  badge: 'Optional',
                ),
                const SizedBox(height: 10),
                OutpassPurposeField(
                  controller: _purposeController,
                  enabled: formInteractive,
                ),
                const SizedBox(height: 10),
                OutpassQuickPurposeTags(
                  controller: _purposeController,
                  enabled: formInteractive,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          MotionEntrance(
            index: 2,
            child: OutpassLiveTicketPreview(
              destinationListenable: _destinationController,
              leaveType: _leaveType,
              studentName: studentName,
              roomNo: roomNo,
              depDateStr: _departureDate != null
                  ? _shortDateFormatter.format(_departureDate!)
                  : '—',
              depTimeStr: depTimeStr,
              retDateStr: _returnDate != null
                  ? _shortDateFormatter.format(_returnDate!)
                  : '—',
              retTimeStr: retTimeStr,
            ),
          ),
          const SizedBox(height: 20),
          MotionEntrance(
            index: 3,
            child: _buildSubmitButton(palette, formInteractive),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSubmitButton(AppPalette palette, bool formInteractive) {
    return BouncingButton(
      semanticLabel: _isLoading
          ? 'Submitting outpass request'
          : 'Submit Outpass Request',
      excludeChildSemantics: true,
      onTap: formInteractive ? _submitOutpass : null,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [palette.brand700, palette.brand600],
          ),
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: palette.brand700.withValues(alpha: 0.3),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          child: _isLoading
              ? SizedBox(
                  height: 22,
                  width: 22,
                  child: MotionProgress(
                    child: CircularProgressIndicator(
                      color: palette.onBrand,
                      strokeWidth: 2.2,
                      semanticsLabel: 'Submitting outpass request',
                    ),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.send_rounded, color: palette.onBrand, size: 19),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Submit Outpass Request',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.onBrand,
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
