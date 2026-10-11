import 'package:flutter/material.dart';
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
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final userId = Supabase.instance.client.auth.currentUser?.id ?? 'anonymous';
    _prefKey = 'payments.autopay_interest:$userId';
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(_prefKey) ?? false;
      if (mounted && value != _enabled) setState(() => _enabled = value);
    } catch (error) {
      debugPrint('[payments] failed to load Autopay preference: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle(bool value) async {
    if (_saving || _loading) return;
    HapticFeedback.selectionClick();
    setState(() {
      _enabled = value;
      _saving = true;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool(_prefKey, value);
      if (!saved) throw StateError('Preference could not be saved.');
      if (value && mounted) {
        showPaymentSnack(
          context,
          "UPI Autopay isn't live yet — this preference is saved on this device.",
        );
      }
    } catch (error) {
      debugPrint('[payments] failed to save Autopay preference: $error');
      if (mounted) {
        setState(() => _enabled = !value);
        showPaymentSnack(context, "Couldn't save the Autopay preference.");
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);

    return PaymentCard(
      padding: const EdgeInsets.all(14),
      radius: 14,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: p.mint100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.sync_lock_rounded, color: p.brand, size: 18),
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
          Switch(
            value: _enabled,
            onChanged: (_saving || _loading) ? null : _toggle,
            activeThumbColor: p.brand,
          ),
        ],
      ),
    );
  }
}
