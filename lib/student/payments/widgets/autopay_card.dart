import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/network/app_error_handler.dart';
import '../../../core/network/app_failure.dart';
import '../../../core/theme/motion.dart';
import '../../../shared/widgets/app_state_widgets.dart';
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
  static const Duration _slowAfter = Duration(seconds: 4);

  StreamSubscription<AuthState>? _authSub;
  Timer? _slowTimer;
  String _userId = 'anonymous';
  bool _enabled = false;
  bool _saving = false;
  bool _loading = true;
  bool _loaded = false;
  bool _slow = false;
  Object? _error;

  String get _prefKey => 'payments.autopay_interest:$_userId';

  GoTrueClient? _tryAuth() {
    try {
      return Supabase.instance.client.auth;
    } catch (_) {
      return null;
    }
  }

  String _currentUserId() => _tryAuth()?.currentUser?.id ?? 'anonymous';

  @override
  void initState() {
    super.initState();
    _userId = _currentUserId();
    _authSub = _tryAuth()?.onAuthStateChange.listen((_) => _syncAuthUser());
    unawaited(_load(resetState: false));
  }

  void _syncAuthUser() {
    if (!mounted) return;
    final nextUser = _currentUserId();
    if (nextUser == _userId) return;
    setState(() {
      _userId = nextUser;
      _enabled = false;
      _loaded = false;
      _loading = true;
      _slow = false;
      _error = null;
    });
    unawaited(_load(resetState: false));
  }

  Future<void> _load({bool resetState = true}) async {
    final activeKey = _prefKey;
    _slowTimer?.cancel();
    _slowTimer = Timer(_slowAfter, () {
      if (!mounted || !_loading) return;
      setState(() => _slow = true);
    });
    if (resetState) {
      setState(() {
        _loading = true;
        _slow = false;
        _error = null;
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(activeKey) ?? false;
      if (!mounted || activeKey != _prefKey) return;
      setState(() {
        _enabled = value;
        _loading = false;
        _loaded = true;
        _slow = false;
        _error = null;
      });
    } catch (error) {
      reportAppError(error, source: 'payments.autopay_preference_load');
      if (!mounted || activeKey != _prefKey) return;
      setState(() {
        _loading = false;
        _slow = false;
        _error = error;
      });
    } finally {
      _slowTimer?.cancel();
      _slowTimer = null;
    }
  }

  Future<void> _toggle(bool value) async {
    if (_saving || _loading || !_loaded) return;
    final activeKey = _prefKey;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _enabled = value;
      _saving = true;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool(activeKey, value);
      if (!saved) throw StateError('Preference could not be saved.');
      if (!mounted || activeKey != _prefKey) return;
      showPaymentSnack(
        context,
        value
            ? "UPI Autopay isn't live yet — this preference is saved on this device."
            : 'Autopay interest removed from this device.',
      );
    } catch (error) {
      reportAppError(error, source: 'payments.autopay_preference_save');
      if (mounted && activeKey == _prefKey) {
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
    _slowTimer?.cancel();
    _slowTimer = null;
    final cancelSub = _authSub?.cancel();
    _authSub = null;
    if (cancelSub != null) {
      unawaited(
        cancelSub.catchError((Object error, StackTrace stack) {
          reportAppError(
            error,
            source: 'payments.autopay_auth_cancel',
            stackTrace: stack,
          );
        }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
          crossAxisAlignment: CrossAxisAlignment.start,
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
                const SizedBox(width: 8),
                SizedBox(
                  width: 52,
                  height: 48,
                  child: Center(
                    child: MotionSwitcher(
                      retainOutgoing: false,
                      child: _saving
                          ? const SizedBox(
                              key: ValueKey('autopay-saving'),
                              width: 24,
                              height: 24,
                              child: MotionProgress(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : MergeSemantics(
                              key: const ValueKey('autopay-switch'),
                              child: Semantics(
                                label: 'UPI Autopay preference',
                                child: Switch(
                                  value: _enabled,
                                  onChanged: (_loading || !_loaded)
                                      ? null
                                      : _toggle,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
            if (_loading) ...[
              const SizedBox(height: 8),
              const MotionProgress(child: LinearProgressIndicator()),
              const SizedBox(height: 6),
              Text(
                _slow
                    ? 'Still loading your saved preference…'
                    : 'Loading your saved preference…',
                style: TextStyle(fontSize: 12, color: p.ink500),
              ),
            ],
            if (_error case final error?) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppFailure.from(
                        error,
                        fallback: 'Could not read your saved preference.',
                      ).message,
                      style: TextStyle(fontSize: 12, color: p.danger),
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
          ],
        ),
      ),
    );
  }
}
