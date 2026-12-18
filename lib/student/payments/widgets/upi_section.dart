import 'package:material_ui/material_ui.dart';

import '../../../core/theme/motion.dart';

import '../../../shared/widgets/bouncing_button.dart';
import '../upi_launcher.dart';
import 'payments_theme.dart';

/// 1-tap UPI app selectors. Each pill launches the app directly with the
/// live outstanding amount pre-filled.
class UPISection extends StatelessWidget {
  const UPISection({super.key, required this.enabled, required this.onPay});

  /// False when nothing is due — the old screen charged a fallback ₹8,500 to
  /// residents with a zero balance.
  final bool enabled;
  final ValueChanged<UpiApp> onPay;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);

    return PaymentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.qr_code_2_rounded, color: p.brand, size: 20),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Instant UPI Pay',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: p.ink900,
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.mint100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        child: Text(
                          enabled ? '0% Surcharge' : 'Nothing due',
                          style: TextStyle(
                            color: p.brand,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          AnimatedOpacity(
            duration: AppMotion.durationOf(context, AppMotion.micro),
            curve: AppMotion.enter,
            opacity: enabled ? 1 : 0.45,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pills = [
                  _UpiPill(
                    app: UpiApp.gpay,
                    asset: 'assets/images/gpay.png',
                    fallbackIcon: Icons.account_balance_wallet_rounded,
                    brandColor: const Color(0xFF1A73E8),
                    onTap: enabled ? () => onPay(UpiApp.gpay) : null,
                  ),
                  _UpiPill(
                    app: UpiApp.phonePe,
                    asset: 'assets/images/phonepe.png',
                    fallbackIcon: Icons.contactless_rounded,
                    brandColor: const Color(0xFF5F259F),
                    onTap: enabled ? () => onPay(UpiApp.phonePe) : null,
                  ),
                  _UpiPill(
                    app: UpiApp.paytm,
                    fallbackIcon: Icons.payments_rounded,
                    brandColor: const Color(0xFF00BAF2),
                    onTap: enabled ? () => onPay(UpiApp.paytm) : null,
                  ),
                  _UpiPill(
                    app: UpiApp.any,
                    fallbackIcon: Icons.qr_code_scanner_rounded,
                    brandColor: const Color(0xFFF59E0B),
                    onTap: enabled ? () => onPay(UpiApp.any) : null,
                  ),
                ];

                final scaledLabelFont = MediaQuery.textScalerOf(context)
                    .scale(11);
                final compactGrid =
                    constraints.maxWidth < 280 || scaledLabelFont > 15;
                if (!compactGrid) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final pill in pills) Expanded(child: pill)],
                  );
                }

                return Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: pills[0]),
                        const SizedBox(width: 8),
                        Expanded(child: pills[1]),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: pills[2]),
                        const SizedBox(width: 8),
                        Expanded(child: pills[3]),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _UpiPill extends StatelessWidget {
  const _UpiPill({
    required this.app,
    required this.fallbackIcon,
    required this.brandColor,
    required this.onTap,
    this.asset,
  });

  final UpiApp app;
  final String? asset;
  final IconData fallbackIcon;
  final Color brandColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final fallback = Icon(fallbackIcon, color: brandColor, size: 24);
    // Decode the logo at its on-screen size instead of full resolution.
    final cacheWidth = (28 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 512);

    return BouncingButton(
      semanticLabel: 'Pay with ${app.label}',
      excludeChildSemantics: true,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.isDark ? const Color(0xFF19251D) : p.surface0,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: p.isDark ? 0.3 : 0.04),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: asset == null
                ? fallback
                : Image.asset(
                    asset!,
                    frameBuilder: MotionImage.frameBuilder,
                    fit: BoxFit.contain,
                    cacheWidth: cacheWidth,
                    errorBuilder: (_, _, _) => fallback,
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            app.shortLabel,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: p.ink700,
            ),
          ),
        ],
      ),
    );
  }
}
