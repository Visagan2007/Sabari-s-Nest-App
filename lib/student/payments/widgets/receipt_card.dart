import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/bouncing_button.dart';
import '../payments_models.dart';
import 'payments_theme.dart';

class ReceiptCard extends StatelessWidget {
  const ReceiptCard({
    super.key,
    required this.invoice,
    required this.now,
    required this.onOpen,
  });

  final RentInvoice invoice;
  final DateTime now;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final paid = invoice.isPaid;
    final tone = paid ? p.brand : p.danger;
    final created = invoice.createdAt;

    final String statusLabel;
    if (paid) {
      statusLabel = 'PAID';
    } else if (invoice.isOverdueOn(now)) {
      statusLabel = 'OVERDUE';
    } else if (invoice.status == InvoiceStatus.partial ||
        invoice.settledPaise > 0) {
      statusLabel = 'PARTIAL';
    } else {
      statusLabel = 'DUE';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: paid ? p.successTile() : p.dangerTile(),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              paid ? Icons.check_circle_rounded : Icons.pending_actions_rounded,
              color: tone,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${invoice.monthYear} Dues',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: p.ink900,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      created == null
                          ? 'Recently'
                          : PaymentDates.full.format(created),
                      style: TextStyle(color: p.ink500, fontSize: 11.5),
                    ),
                    // The old "PAID • UPI" label was hard-coded; the payment
                    // method is not recorded on the ledger.
                    StatusPill(label: statusLabel, color: tone),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Money.format(invoice.displayAmount),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: p.ink900,
                ),
              ),
              const SizedBox(height: 5),
              BouncingButton(
                semanticLabel:
                    'Open ${paid ? 'receipt' : 'invoice'} for ${invoice.monthYear}',
                excludeChildSemantics: true,
                onTap: onOpen,
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: p.isDark ? const Color(0xFF223328) : p.mint100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.brand.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.receipt_rounded, size: 13, color: p.brand),
                      const SizedBox(width: 5),
                      Text(
                        paid ? 'Receipt' : 'Invoice',
                        style: TextStyle(
                          color: p.brand,
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
