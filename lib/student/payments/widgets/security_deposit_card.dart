import 'package:material_ui/material_ui.dart';

import '../payments_models.dart';
import 'payments_theme.dart';

class SecurityDepositCard extends StatelessWidget {
  const SecurityDepositCard({super.key, required this.profile});

  final ResidentProfile profile;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final paid = profile.depositPaid;
    final tone = paid ? p.brand : p.danger;
    final amount = profile.securityDeposit;

    return PaymentCard(
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: paid ? p.successTile() : p.dangerTile(),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              paid ? Icons.shield_rounded : Icons.gpp_maybe_rounded,
              color: tone,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Caution / Security Deposit',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: p.ink900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  paid
                      ? 'Held in Escrow • 100% Refundable'
                      : 'Deposit Balance Pending',
                  style: TextStyle(
                    color: paid ? p.ink500 : p.danger,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                // Unknown amounts render as "—" instead of a made-up ₹10,000.
                amount == null ? '—' : Money.format(amount),
                semanticsLabel: amount == null ? 'Not recorded' : null,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: tone,
                ),
              ),
              const SizedBox(height: 2),
              StatusPill(
                label: paid ? 'SECURED' : 'UNPAID',
                color: tone,
                fontSize: 9,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
