import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';

import '../../../core/network/app_error_handler.dart';
import '../../../core/network/app_failure.dart';
import '../../../shared/widgets/app_state_widgets.dart';
import '../../../core/state/load_state.dart';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'payments_theme.dart';

/// UPI Autopay opt-in.
///
/// There is no mandate backend yet, so the old toggle (which promised
/// "Debits on 5th of every month" and was lost on restart) was misleading.
/// This version persists the resident's interest locally and says so.
class AutopayCard extends StatefulWidget {
  const AutopayCard({super.key});

  @override
  State<AutopayCard> createState() => _AutopayCardState();
}

class _AutopayCardState extends State<AutopayCard> {
  late final String _prefKey;
  bool _enabled = false;
  bool _saving = false;
  final _state = LoadStateController();
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    final userId = Supabase.instance.client.auth.currentUser?.id ?? 'anonymous';
    _prefKey = 'payments.autopay_interest:$userId';
    _load();
  }

  Future<void> _load() async {
    if (_reading) return;
    _reading = true;
    _state.begin();
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(_prefKey) ?? false;
      if (mounted && value != _enabled) setState(() => _enabled = value);
      if (mounted) _state.succeed();
    } catch (error) {
      reportAppError(error, source: 'payments.autopay_preference_load');
      if (mounted) _state.fail(error);
    } finally {
      _reading = false;
    }
  }

  Future<void> _toggle(bool value) async {
    if (_saving || _state.isLoading || !_state.hasLoaded) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _enabled = value;
      _saving = true;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool(_prefKey, value);
      if (!saved) throw StateError('Preference could not be saved.');
      if (mounted) {
        showPaymentSnack(
          context,
          value
              ? "UPI Autopay isn't live yet — this preference is saved on this device."
              : 'Autopay interest removed from this device.',
        );
      }
    } catch (error) {
      reportAppError(error, source: 'payments.autopay_preference_save');
      if (mounted) {
        setState(() => _enabled = !value);
        showAppFailure(
          context,
          error,
          fallback: "Couldn't save the Autopay preference.",
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final p = PaymentsTheme.of(context);

    return PaymentCard(
      padding: const EdgeInsets.all(14),
      radius: 14,
      child: MotionSize(
        duration: AppMotion.durationOf(context, AppMotion.standard),
        curve: AppMotion.move,
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: p.mint100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.sync_lock_rounded,
                    color: p.brand,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'UPI Autopay',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: p.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _enabled
                            ? 'Saved on this device • mandates are not available yet'
                            : 'Coming soon • no automatic debit is active',
                        style: TextStyle(fontSize: 11, color: p.ink500),
                      ),
                    ],
                  ),
                ),
                MotionSwitcher(
                  retainOutgoing: false,
                  child: _saving
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: MotionProgress(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : Switch(
                          value: _enabled,
                          onChanged: (_state.isLoading || !_state.hasLoaded)
                              ? null
                              : _toggle,
                          activeThumbColor: p.brand,
                        ),
                ),
              ],
            ),
            if (_state.isLoading) ...[
              const SizedBox(height: 8),
              const MotionProgress(child: LinearProgressIndicator()),
              Text(
                _state.isSlow
                    ? 'Still loading your saved preference…'
                    : 'Loading your saved preference…',
              ),
            ],
            if (_state.error case final error?)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppFailure.from(
                        error,
                        fallback: 'Could not read your saved preference.',
                      ).message,
                    ),
                  ),
                  MotionPress(
                    child: TextButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
