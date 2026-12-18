import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';
import '../../../shared/widgets/bouncing_button.dart';
import '../payments_models.dart';
import 'payments_theme.dart';

/// Live balance statement: billing cycle, due/overdue countdown, breakdown,
/// resident details and the primary Pay action.
class HeroStatementCard extends StatelessWidget {
  const HeroStatementCard({
    super.key,
    required this.snapshot,
    required this.now,
    required this.onPay,
    required this.onShare,
    required this.onViewInvoice,
    this.hasCurrentBalance = true,
  });

  final PaymentsSnapshot snapshot;
  final DateTime now;
  final VoidCallback onPay;
  final VoidCallback onShare;
  final bool hasCurrentBalance;

  /// Null when the resident has no invoices yet.
  final VoidCallback? onViewInvoice;

  static const Color _mintOnDark = Color(0xFFB9E4C9);

  // The statement keeps its forest ground in both app themes, so its status
  // text also needs a palette intended for a dark surface.
  Color _toneColor(DueTone tone) => switch (tone) {
    DueTone.overdue => const Color(0xFFFFB4AB),
    DueTone.dueToday => const Color(0xFFFFE082),
    DueTone.upcoming || DueTone.cleared || DueTone.noDueDate => _mintOnDark,
  };

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final hasDues = snapshot.hasDues;
    final status = snapshot.dueStatus(now);
    final statusColor = _toneColor(status.tone);
    final profile = snapshot.profile;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: hasDues
              ? (p.isDark
                    ? const [Color(0xFF14241B), Color(0xFF0F1B14)]
                    : const [Color(0xFF264D3F), Color(0xFF1B3B30)])
              : (p.isDark
                    ? const [Color(0xFF121E18), Color(0xFF0D1612)]
                    : const [Color(0xFF2E5E4D), Color(0xFF23493C)]),
        ),
        border: Border.all(
          color: p.isDark
              ? (hasDues ? const Color(0xFF2B4734) : const Color(0xFF1F3827))
              : Colors.white.withValues(alpha: hasDues ? 0.2 : 0.25),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isDark ? 0.45 : 0.18),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Billing cycle + due status
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _GlassChip(
                  icon: Icons.calendar_month_rounded,
                  label: snapshot.billingLabel(now).toUpperCase(),
                ),
                if (hasCurrentBalance)
                  MotionSwitcher(
                    retainOutgoing: false,
                    child: KeyedSubtree(
                      key: ValueKey((status.tone, status.label)),
                      child: _StatusBadge(
                        label: status.label,
                        color: statusColor,
                      ),
                    ),
                  )
                else
                  const _GlassChip(icon: Icons.history, label: 'Saved balance'),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              hasCurrentBalance
                  ? 'Total Payable Balance'
                  : 'Last Known Balance',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Text(
                  Money.format(snapshot.totalDue),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -1,
                  ),
                ),
                if (hasCurrentBalance && !hasDues)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: _mintOnDark.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      child: Text(
                        'Zero Outstanding',
                        style: TextStyle(
                          color: _mintOnDark,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            ExpansionTile(
              key: const PageStorageKey('payment-balance-breakdown'),
              tilePadding: const EdgeInsets.symmetric(horizontal: 4),
              childrenPadding: const EdgeInsets.only(top: 4),
              shape: const Border(),
              collapsedShape: const Border(),
              textColor: Colors.white,
              collapsedTextColor: Colors.white,
              iconColor: Colors.white70,
              collapsedIconColor: Colors.white70,
              expansionAnimationStyle: AnimationStyle(
                duration: AppMotion.durationOf(context, AppMotion.standard),
                reverseDuration: AppMotion.durationOf(context, AppMotion.micro),
                curve: AppMotion.enter,
              ),
              title: const Text(
                'Balance breakdown',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                snapshot.unpaid.length > 1
                    ? '${snapshot.unpaid.length} unpaid months included'
                    : 'Rent, dining and resident details',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              children: [_BreakdownPanel(snapshot: snapshot, profile: profile)],
            ),
            const SizedBox(height: 18),
            if (!hasCurrentBalance)
              const Text(
                'Connect and refresh to confirm your balance and pay.',
                style: TextStyle(color: Colors.white70),
              )
            else if (hasDues)
              _PayButton(amount: snapshot.totalDue, onTap: onPay)
            else
              const _GoodStandingBanner(),
            const SizedBox(height: 12),
            Row(
              children: [
                if (hasCurrentBalance) ...[
                  Expanded(
                    child: _GhostAction(
                      icon: Icons.share_rounded,
                      label: 'Share with Parent',
                      onTap: onShare,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: _GhostAction(
                    icon: Icons.description_outlined,
                    label: 'View Invoice',
                    onTap: onViewInvoice,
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

class _BreakdownPanel extends StatelessWidget {
  const _BreakdownPanel({required this.snapshot, required this.profile});

  final PaymentsSnapshot snapshot;
  final ResidentProfile profile;

  @override
  Widget build(BuildContext context) {
    final hasDues = snapshot.hasDues;
    final room = snapshot.dueRoomRent;
    final mess = snapshot.dueMessCharges;
    final pendingMonths = snapshot.unpaid.length;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          children: [
            if (!hasDues)
              const _BillRow('Room, amenities & mess', 'Paid')
            else if (room != null && mess != null) ...[
              _BillRow('Hostel Room & Amenities', Money.format(room)),
              const SizedBox(height: 6),
              _BillRow('Mess & Dining Plan', Money.format(mess)),
            ] else
              // No itemisation stored on the ledger yet — show the honest
              // consolidated figure instead of an invented split.
              _BillRow(
                'Room, amenities & mess',
                Money.format(snapshot.totalDue),
              ),
            if (pendingMonths > 1) ...[
              const SizedBox(height: 6),
              _BillRow('Months pending', '$pendingMonths'),
            ],
            const Divider(color: Colors.white24, height: 14),
            _BillRow('Resident Name', profile.name, muted: true),
            const SizedBox(height: 4),
            _BillRow('Room / Bed', profile.roomBedLabel, muted: true),
          ],
        ),
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  const _BillRow(this.label, this.value, {this.muted = false});

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: Colors.white70,
              fontSize: muted ? 11.5 : 12.5,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: muted ? Colors.white70 : Colors.white,
              fontSize: muted ? 11.5 : 13,
              fontWeight: muted ? FontWeight.normal : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _GlassChip extends StatelessWidget {
  const _GlassChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: Colors.white70),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: const SizedBox(width: 6, height: 6),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PayButton extends StatelessWidget {
  const _PayButton({required this.amount, required this.onTap});

  final num amount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return BouncingButton(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.flash_on_rounded, color: colors.onPrimary, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Pay ${Money.format(amount)} via UPI',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoodStandingBanner extends StatelessWidget {
  const _GoodStandingBanner();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.verified_rounded, color: Color(0xFF81C784), size: 18),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                'Account in Good Standing',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GhostAction extends StatelessWidget {
  const _GhostAction({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return BouncingButton(
      onTap: onTap,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: Colors.white),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
