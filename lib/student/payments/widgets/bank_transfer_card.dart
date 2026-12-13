import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';

import 'package:flutter/services.dart';

import '../../../shared/widgets/bouncing_button.dart';
import '../payment_config.dart';
import '../payments_models.dart';
import 'payments_theme.dart';

/// Expandable NEFT / IMPS / RTGS details with 1-tap copy.
/// Expansion state is local, so toggling no longer rebuilds the whole screen.
class BankTransferCard extends StatefulWidget {
  const BankTransferCard({super.key, required this.profile});

  final ResidentProfile profile;

  @override
  State<BankTransferCard> createState() => _BankTransferCardState();
}

class _BankTransferCardState extends State<BankTransferCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final virtualAccount = HostelPaymentConfig.virtualAccountFor(
      widget.profile.roomNo,
    );

    return Column(
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: BouncingButton(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _expanded = !_expanded);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: p.surface0,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.account_balance_rounded, color: p.brand, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Direct NEFT / IMPS / RTGS Details',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: p.ink900,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: AppMotion.durationOf(context, AppMotion.micro),
                    curve: AppMotion.enter,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: p.ink500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        MotionSwitcher(
          animateSize: true,
          child: !_expanded
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: PaymentCard(
                    radius: 14,
                    child: Column(
                      children: [
                        const _BankInfoRow(
                          label: 'Beneficiary Name',
                          value: HostelPaymentConfig.payeeName,
                          copyable: true,
                        ),
                        const Divider(height: 16),
                        _BankInfoRow(
                          label: 'Virtual Account No',
                          value:
                              virtualAccount ??
                              'Available after room allotment',
                          copyable: virtualAccount != null,
                        ),
                        const Divider(height: 16),
                        const _BankInfoRow(
                          label: 'IFSC Code',
                          value: HostelPaymentConfig.ifsc,
                          copyable: true,
                        ),
                        const Divider(height: 16),
                        const _BankInfoRow(
                          label: 'Bank & Branch',
                          value: HostelPaymentConfig.bankBranch,
                        ),
                        const Divider(height: 16),
                        const _BankInfoRow(
                          label: 'Hostel Official UPI ID',
                          value: HostelPaymentConfig.upiId,
                          copyable: true,
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _BankInfoRow extends StatelessWidget {
  const _BankInfoRow({
    required this.label,
    required this.value,
    this.copyable = false,
  });

  final String label;
  final String value;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: p.ink500,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: p.ink900,
                  ),
                ),
              ],
            ),
          ),
          if (copyable) ...[
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: 'Copy $label',
              child: BouncingButton(
                onTap: () => copyWithFeedback(context, value, label),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.brand.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: p.brand.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.copy_rounded, size: 12, color: p.brand),
                      const SizedBox(width: 4),
                      Text(
                        'Copy',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: p.brand,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
