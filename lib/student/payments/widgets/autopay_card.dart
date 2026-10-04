import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const String _prefKey = 'payments.autopay_interest';
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getBool(_prefKey) ?? false;
    if (mounted && value != _enabled) setState(() => _enabled = value);
  }

  Future<void> _toggle(bool value) async {
    HapticFeedback.selectionClick();
    setState(() => _enabled = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, value);
    if (value && mounted) {
      showPaymentSnack(
        context,
        "UPI Autopay isn't live yet — we've saved your preference and will "
        'notify you when mandates are available.',
      );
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
                  'UPI Autopay via Razorpay',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: p.ink900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _enabled
                      ? "Coming soon • We'll notify you when it's live"
                      : 'Coming soon • Auto-debit on the 5th each month',
                  style: TextStyle(fontSize: 11, color: p.ink500),
                ),
              ],
            ),
          ),
          Switch(
            value: _enabled,
            onChanged: _toggle,
            activeThumbColor: p.brand,
          ),
        ],
      ),
    );
  }
}
