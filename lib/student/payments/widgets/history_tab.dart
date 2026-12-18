import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';

import '../../../shared/widgets/bouncing_button.dart';
import '../payments_models.dart';
import 'payments_theme.dart';
import 'receipt_card.dart';

enum HistoryFilter {
  all('All'),
  paid('Paid'),
  pending('Pending');

  const HistoryFilter(this.label);
  final String label;
}

/// History & Receipts tab.
///
/// Uses a single `CustomScrollView` with a lazily-built `SliverList`, so only
/// the receipts on screen (plus cache extent) are built, laid out and kept in
/// memory. The old `ListView(shrinkWrap: true, NeverScrollableScrollPhysics)`
/// nested in a `SingleChildScrollView` built and laid out every receipt ever
/// issued on every rebuild.
class HistoryTab extends StatefulWidget {
  const HistoryTab({
    super.key,
    required this.snapshot,
    required this.now,
    required this.onOpenReceipt,
  });

  final PaymentsSnapshot snapshot;
  final DateTime now;
  final ValueChanged<RentInvoice> onOpenReceipt;

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  HistoryFilter _filter = HistoryFilter.all;

  List<RentInvoice> _itemsFor(HistoryFilter f) => switch (f) {
    HistoryFilter.all => widget.snapshot.invoices,
    HistoryFilter.paid => widget.snapshot.paid,
    HistoryFilter.pending => widget.snapshot.unpaid,
  };

  List<({String key, RentInvoice invoice})> _keyedItems(
    List<RentInvoice> items,
  ) {
    final counts = <String, int>{};
    return [
      for (final inv in items)
        () {
          final base = inv.id.isEmpty ? '_anon' : inv.id;
          final n = counts.update(base, (v) => v + 1, ifAbsent: () => 0);
          return (key: n == 0 ? base : '$base#$n', invoice: inv);
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final items = _itemsFor(_filter);
    final keyedItems = _keyedItems(items);
    final bottomPadding = (MediaQuery.paddingOf(context).bottom + 16)
        .clamp(100.0, double.infinity)
        .toDouble();
    final sliverBottomPadding = (bottomPadding - 10)
        .clamp(0.0, double.infinity)
        .toDouble();

    return CustomScrollView(
      key: const PageStorageKey('payments-history'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          sliver: SliverToBoxAdapter(
            child: MotionEntrance(
              child: _StatsRibbon(snapshot: widget.snapshot),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          sliver: SliverToBoxAdapter(
            child: MotionEntrance(
              index: 1,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in HistoryFilter.values)
                    _FilterChip(
                      label: '${f.label} (${_itemsFor(f).length})',
                      selected: f == _filter,
                      onTap: () {
                        if (f == _filter) return;
                        unawaited(HapticFeedback.selectionClick());
                        setState(() => _filter = f);
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, sliverBottomPadding),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: MotionSwitcher(
                  animateSize: true,
                  child: keyedItems.isEmpty
                      ? const Padding(
                          key: ValueKey('empty-receipts'),
                          padding: EdgeInsets.only(top: 14),
                          child: _EmptyState(),
                        )
                      : const SizedBox.shrink(key: ValueKey('has-receipts')),
                ),
              ),
              MotionSliverList<({String key, RentInvoice invoice})>(
                items: keyedItems,
                itemKey: (entry) => entry.key,
                itemBuilder: (context, entry, _) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ReceiptCard(
                    invoice: entry.invoice,
                    now: widget.now,
                    onOpen: () => widget.onOpenReceipt(entry.invoice),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatsRibbon extends StatelessWidget {
  const _StatsRibbon({required this.snapshot});

  final PaymentsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    Widget divider() => Container(width: 1, height: 32, color: p.border);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      decoration: BoxDecoration(
        color: p.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          _StatItem(
            label: 'Total Paid',
            value: Money.format(snapshot.totalPaid),
            icon: Icons.account_balance_wallet_rounded,
            color: p.brand,
          ),
          divider(),
          _StatItem(
            label: 'Receipts',
            value: '${snapshot.paid.length} of ${snapshot.invoices.length}',
            icon: Icons.receipt_long_rounded,
            color: p.info,
          ),
          divider(),
          _StatItem(
            label: 'Pending',
            value: Money.format(snapshot.totalDue),
            icon: Icons.pending_actions_rounded,
            color: snapshot.hasDues ? p.danger : p.mint500,
          ),
        ],
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: p.ink900,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.ink500, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return BouncingButton(
      onTap: onTap,
      child: Semantics(
        selected: selected,
        child: AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.micro),
          curve: AppMotion.enter,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? (p.isDark ? p.brand.withValues(alpha: 0.15) : p.mint100)
                : p.surface0,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? p.brand : p.border,
              width: 1.2,
            ),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? p.brand : p.ink700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: p.surface0,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border),
      ),
      child: Column(
        children: [
          Icon(Icons.receipt_outlined, size: 48, color: p.ink500),
          const SizedBox(height: 12),
          Text(
            'No receipts match filter',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 15,
              color: p.ink900,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            'All generated payment receipts will show up here.',
            style: TextStyle(color: p.ink500, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
