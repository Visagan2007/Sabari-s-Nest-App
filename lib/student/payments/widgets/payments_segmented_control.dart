import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';
import '../../../shared/widgets/bouncing_button.dart';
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
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Container(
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
              Positioned.fill(
                child: AnimatedAlign(
                  duration: AppMotion.durationOf(context, AppMotion.emphasized),
                  curve: AppMotion.move,
                  alignment: selectedIndex == 0
                      ? AlignmentDirectional.centerStart
                      : AlignmentDirectional.centerEnd,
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
                                  colors: [
                                    Color(0xFF26332C),
                                    Color(0xFF1A2420),
                                  ],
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
              ),
              IntrinsicHeight(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _select(int index) {
    if (index == selectedIndex) return;
    unawaited(HapticFeedback.selectionClick());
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
    final semanticLabel = badgeText == null ? title : '$title, $badgeText';

    return Expanded(
      child: BouncingButton(
        onTap: onTap,
        child: Semantics(
          selected: isActive,
          inMutuallyExclusiveGroup: true,
          label: semanticLabel,
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 2,
                  children: [
                    Row(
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
                              color: isActive ? p.brand : p.ink700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: isActive
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              letterSpacing: -0.15,
                              color: isActive
                                  ? (p.isDark ? Colors.white : p.ink900)
                                  : p.ink700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (badgeText != null)
                      _Badge(
                        text: badgeText,
                        isActive: isActive,
                        isDanger: isDanger,
                        isSuccess: isSuccess,
                      ),
                  ],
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
        ? (p.isDark ? const Color(0xFF2A0C0B) : Colors.white)
        : (p.isDark ? const Color(0xFF0F1A13) : Colors.white);

    final Color background;
    if (isActive) {
      background = tone;
    } else if (isDanger) {
      background = p.isDark ? p.pink100 : const Color(0xFFFEE2E2);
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
          color: (isActive ? onActive : tone).withValues(alpha: 0.3),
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
