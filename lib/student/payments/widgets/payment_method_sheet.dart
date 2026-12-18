import 'dart:async';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/app_failure.dart';
import '../../../core/theme/motion.dart';
import '../../../shared/widgets/bouncing_button.dart';
import '../payment_config.dart';
import '../payments_models.dart';
import '../upi_launcher.dart';
import 'payments_theme.dart';

/// Bottom sheet listing UPI apps plus a scannable QR fallback.
///
/// On platforms without UPI intents (desktop / desktop web) the QR is shown
/// up-front so the resident can scan it with their phone.
class PaymentMethodSheet extends StatefulWidget {
  const PaymentMethodSheet._({
    required this.billingLabel,
    required this.request,
    required this.showQrInitially,
    this.onSelect,
  });

  final String billingLabel;
  final UpiPaymentRequest request;
  final ValueChanged<UpiApp>? onSelect;
  final bool showQrInitially;

  static Future<UpiApp?> show(
    BuildContext context, {
    required String billingLabel,
    required UpiPaymentRequest request,
    ValueChanged<UpiApp>? onSelect,
    bool showQr = false,
  }) {
    final palette = PaymentsTheme.of(context);
    return showMotionBottomSheet<UpiApp>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // Re-provide the palette: the sheet lives in a separate overlay route.
      builder: (_) => PaymentsTheme(
        palette: palette,
        child: PaymentMethodSheet._(
          billingLabel: billingLabel,
          request: request,
          onSelect: onSelect,
          showQrInitially: showQr || !UpiLauncher.isSupported,
        ),
      ),
    );
  }

  @override
  State<PaymentMethodSheet> createState() => _PaymentMethodSheetState();
}

class _PaymentMethodSheetState extends State<PaymentMethodSheet> {
  late bool _showQr = widget.showQrInitially;
  bool _chosen = false;

  void _choose(UpiApp app) {
    if (_chosen) return;
    _chosen = true;
    Navigator.of(context).pop(app);
    widget.onSelect?.call(app);
  }

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: p.surface0,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: p.border),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.ink300.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pay Monthly Dues',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: p.ink900,
                          ),
                        ),
                        Text(
                          '${widget.billingLabel} • ${HostelPaymentConfig.hostelName}',
                          style: TextStyle(fontSize: 12, color: p.ink500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      Money.format(widget.request.amount),
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: p.brand,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (UpiLauncher.isSupported) ...[
                Text(
                  'Select Preferred Payment Method',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: p.ink500,
                  ),
                ),
                const SizedBox(height: 12),
                _PayOption(
                  asset: 'assets/images/gpay.png',
                  fallbackIcon: Icons.account_balance_wallet_rounded,
                  title: 'Google Pay',
                  subtitle: 'Instant approval with UPI PIN',
                  onTap: () => _choose(UpiApp.gpay),
                ),
                const SizedBox(height: 8),
                _PayOption(
                  asset: 'assets/images/phonepe.png',
                  fallbackIcon: Icons.contactless_rounded,
                  title: 'PhonePe UPI',
                  subtitle: 'Direct bank debit via PhonePe',
                  onTap: () => _choose(UpiApp.phonePe),
                ),
                const SizedBox(height: 8),
                _PayOption(
                  fallbackIcon: Icons.payments_rounded,
                  title: 'Paytm',
                  subtitle: 'Paytm UPI wallet or linked bank',
                  onTap: () => _choose(UpiApp.paytm),
                ),
                const SizedBox(height: 8),
                _PayOption(
                  fallbackIcon: Icons.apps_rounded,
                  title: 'Any UPI App',
                  subtitle: 'CRED, BHIM, Amazon Pay & more',
                  onTap: () => _choose(UpiApp.any),
                ),
                const SizedBox(height: 8),
                _PayOption(
                  fallbackIcon: Icons.qr_code_2_rounded,
                  title: _showQr ? 'Hide QR code' : 'Show UPI QR code',
                  subtitle: 'Scan from another phone',
                  onTap: () => setState(() => _showQr = !_showQr),
                ),
              ],
              MotionSwitcher(
                animateSize: true,
                child: _showQr
                    ? Padding(
                        key: const ValueKey('sheet-qr-visible'),
                        padding: const EdgeInsets.only(top: 16),
                        child: _QrPanel(request: widget.request),
                      )
                    : const SizedBox(
                        key: ValueKey('sheet-qr-hidden'),
                        width: double.infinity,
                      ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.isDark
                      ? const Color(0xFF1B261F)
                      : const Color(0xFFF1F8F4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: p.isDark
                        ? const Color(0xFF2C4535)
                        : const Color(0xFFD3E7DC),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_rounded, size: 18, color: p.brand),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Payments go directly to the hostel's verified UPI ID. "
                        'Your receipt appears here once the payment is confirmed.',
                        style: TextStyle(fontSize: 11, color: p.ink700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QrPanel extends StatefulWidget {
  const _QrPanel({required this.request});

  final UpiPaymentRequest request;

  @override
  State<_QrPanel> createState() => _QrPanelState();
}

class _QrPanelState extends State<_QrPanel> {
  Timer? _feedbackTimer;
  String? _copyFeedback;
  bool _copyError = false;

  Future<void> _copyUpiId() async {
    _feedbackTimer?.cancel();
    try {
      await Clipboard.setData(
        const ClipboardData(text: HostelPaymentConfig.upiId),
      );
      if (!mounted) return;
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _copyFeedback = 'UPI ID copied';
        _copyError = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _copyFeedback = 'Clipboard is unavailable on this device.';
        _copyError = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _copyFeedback = AppFailure.from(
          error,
          fallback: "Couldn't copy UPI ID. Please try again.",
        ).message;
        _copyError = true;
      });
    }
    _feedbackTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() {
        _copyFeedback = null;
        _copyError = false;
      });
    });
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _feedbackTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final feedback = _copyFeedback;

    return Column(
      children: [
        // QR must stay dark-on-white with a quiet zone to scan reliably,
        // regardless of app theme.
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: UpiQrCode(
            data: widget.request.upiLink,
            size: 184,
            semanticLabel:
                'UPI QR code for ${Money.format(widget.request.amount)}',
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Scan with any UPI app to pay ${Money.format(widget.request.amount)}',
          style: TextStyle(fontSize: 12, color: p.ink700),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        BouncingButton(
          semanticLabel: 'Copy UPI ID ${HostelPaymentConfig.upiId}',
          excludeChildSemantics: true,
          onTap: _copyUpiId,
          child: Container(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: p.brand.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  feedback != null && !_copyError
                      ? Icons.check_rounded
                      : Icons.copy_rounded,
                  size: 14,
                  color: p.brand,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    HostelPaymentConfig.upiId,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: p.brand,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (feedback != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              feedback,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _copyError ? p.danger : p.brand,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PayOption extends StatelessWidget {
  const _PayOption({
    required this.fallbackIcon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.asset,
  });

  final String? asset;
  final IconData fallbackIcon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final fallback = Icon(fallbackIcon, color: p.brand, size: 20);
    final cacheWidth = (24 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 512);

    return BouncingButton(
      semanticLabel: title,
      excludeChildSemantics: true,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: p.surface0,
                borderRadius: BorderRadius.circular(10),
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
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: p.ink900,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: p.ink500),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, size: 14, color: p.ink500),
          ],
        ),
      ),
    );
  }
}

/// Renders a QR code with a single path fill (no seams, one draw call).
class UpiQrCode extends StatelessWidget {
  const UpiQrCode({
    super.key,
    required this.data,
    this.size = 180,
    this.semanticLabel,
  });

  final String data;
  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: semanticLabel ?? 'UPI payment QR code',
      child: RepaintBoundary(
        child: CustomPaint(size: Size.square(size), painter: _QrPainter(data)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data);

  final String data;
  static final Barcode _qr = Barcode.qrCode();
  static final Paint _paint = Paint()
    ..color = const Color(0xFF111111)
    ..isAntiAlias = false;

  Size? _cachedSize;
  Path? _cachedPath;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (_cachedPath == null || _cachedSize != size) {
      final path = Path();
      for (final element in _qr.make(
        data,
        width: size.width,
        height: size.height,
      )) {
        if (element is BarcodeBar && element.black) {
          path.addRect(
            Rect.fromLTWH(
              element.left,
              element.top,
              element.width,
              element.height,
            ),
          );
        }
      }
      _cachedSize = size;
      _cachedPath = path;
    }
    canvas.drawPath(_cachedPath!, _paint);
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.data != data;
}
