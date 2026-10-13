import 'package:flutter/material.dart';

import '../../../core/motion.dart';
import '../../../shared/bouncing_button.dart';

import 'package:flutter/services.dart';

import '../payments_models.dart';
import 'payments_theme.dart';

class PaymentsSegmentedControl extends StatelessWidget {
  const PaymentsSegmentedControl({
    super.key,
    required this.selectedIndex,
    required this.onChanged,
    this.snapshot,
  });

  final int selectedIndex;
  final ValueChanged<int> onChanged;

  /// Null while the first load is in progress (badges hidden).
  final PaymentsSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final data = snapshot;
    final accent = p.brand;

    return ColoredBox(
      color: p.surface0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0xFF141C18) : p.surface100,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: p.isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05),
            ),
          ),
          child: Stack(
            children: [
              // Sliding selection follows the shared emphasized curve.
              AnimatedAlign(
                duration: AppMotion.durationOf(context, AppMotion.emphasized),
                curve: AppMotion.move,
                alignment: selectedIndex == 0
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: 0.5,
                  heightFactor: 1,
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        gradient: p.isDark
                            ? const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF26332C), Color(0xFF1A2420)],
                              )
                            : null,
                        color: p.isDark ? null : Colors.white,
                        border: Border.all(
                          color: accent.withValues(
                            alpha: p.isDark ? 0.4 : 0.25,
                          ),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: p.isDark ? 0.45 : 0.08,
                            ),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SegmentTab(
                    title: 'Dues & Pay',
                    icon: Icons.payments_rounded,
                    iconTurns: 0.05,
                    isActive: selectedIndex == 0,
                    onTap: () => _select(0),
                    badge: data == null
                        ? null
                        : (data.hasDues
                              ? Money.format(data.totalDue)
                              : 'Cleared'),
                    isDanger: data?.hasDues ?? false,
                    isSuccess: data != null && !data.hasDues,
                  ),
                  _SegmentTab(
                    title: 'History & Receipts',
                    icon: Icons.receipt_long_rounded,
                    iconTurns: -0.25,
                    isActive: selectedIndex == 1,
                    onTap: () => _select(1),
                    badge: (data == null || data.invoices.isEmpty)
                        ? null
                        : '${data.invoices.length}',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _select(int index) {
    if (index == selectedIndex) return;
    HapticFeedback.selectionClick();
    onChanged(index);
  }
}

class _SegmentTab extends StatelessWidget {
  const _SegmentTab({
    required this.title,
    required this.icon,
    required this.iconTurns,
    required this.isActive,
    required this.onTap,
    this.badge,
    this.isDanger = false,
    this.isSuccess = false,
  });

  final String title;
  final IconData icon;
  final double iconTurns;
  final bool isActive;
  final VoidCallback onTap;
  final String? badge;
  final bool isDanger;
  final bool isSuccess;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final badgeText = badge;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: title,
        child: BouncingButton(
          onTap: onTap,
          child: AnimatedOpacity(
            duration: AppMotion.durationOf(context, AppMotion.standard),
            curve: AppMotion.enter,
            opacity: isActive ? 1.0 : 0.6,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: isActive ? iconTurns : 0.0,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.emphasized,
                        ),
                        curve: AppMotion.move,
                        child: AnimatedScale(
                          scale: isActive ? 1.08 : 0.95,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.move,
                          child: Icon(
                            icon,
                            size: 14,
                            color: isActive ? p.brand : p.ink500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        title,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11.5,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.w500,
                          letterSpacing: -0.15,
                          color: isActive
                              ? (p.isDark ? Colors.white : p.ink900)
                              : p.ink500,
                        ),
                      ),
                      if (badgeText != null) ...[
                        const SizedBox(width: 4),
                        _Badge(
                          text: badgeText,
                          isActive: isActive,
                          isDanger: isDanger,
                          isSuccess: isSuccess,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.isActive,
    required this.isDanger,
    required this.isSuccess,
  });

  final String text;
  final bool isActive;
  final bool isDanger;
  final bool isSuccess;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final tone = isDanger ? p.danger : p.brand;
    final onActive = isDanger
        ? Colors.white
        : (p.isDark ? const Color(0xFF0F1A13) : Colors.white);

    final Color background;
    if (isActive) {
      background = tone;
    } else if (isDanger) {
      background = p.isDark
          ? p.danger.withValues(alpha: 0.2)
          : const Color(0xFFFEE2E2);
    } else {
      background = p.isDark ? const Color(0xFF1E2D25) : p.mint100;
    }

    return AnimatedContainer(
      duration: AppMotion.durationOf(context, AppMotion.standard),
      curve: AppMotion.enter,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (isActive ? Colors.white : tone).withValues(alpha: 0.3),
          width: 0.8,
        ),
      ),
      child: Center(
        widthFactor: 1,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isSuccess && isActive) ...[
              Icon(Icons.check, size: 9, color: onActive),
              const SizedBox(width: 2),
            ],
            Text(
              text,
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.bold,
                height: 1.1,
                color: isActive ? onActive : tone,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
