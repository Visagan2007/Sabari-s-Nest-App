import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/app_failure.dart';
import '../../../core/services/time_service.dart';
import '../../../core/theme/motion.dart';
import '../payment_config.dart';
import '../payments_models.dart';
import '../receipt_pdf_service.dart' deferred as receipt_pdf;
import 'payments_theme.dart';

/// Itemised receipt / invoice dialog with real PDF export.
class ReceiptDialog extends StatefulWidget {
  const ReceiptDialog._({
    required this.invoice,
    required this.profile,
    required this.onSharedChanged,
    this.now,
  });

  final RentInvoice invoice;
  final ResidentProfile profile;
  final ValueChanged<bool> onSharedChanged;
  final DateTime? now;

  static Future<bool> show(
    BuildContext context, {
    required RentInvoice invoice,
    required ResidentProfile profile,
    DateTime? now,
  }) async {
    final palette = PaymentsTheme.of(context);
    var shared = false;
    final popped = await showMotionDialog<bool>(
      context: context,
      builder: (_) => PaymentsTheme(
        palette: palette,
        child: ReceiptDialog._(
          invoice: invoice,
          profile: profile,
          now: now,
          onSharedChanged: (value) => shared = value,
        ),
      ),
    );
    return popped ?? shared;
  }

  @override
  State<ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends State<ReceiptDialog> {
  bool _exporting = false;
  bool _shared = false;
  String? _exportError;

  Future<void> _download() async {
    if (_exporting) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      await receipt_pdf.loadLibrary();
      final shared = await receipt_pdf.ReceiptPdfService.share(
        widget.invoice,
        widget.profile,
      );
      if (mounted) {
        setState(() {
          if (shared) {
            _shared = true;
            widget.onSharedChanged(true);
          }
        });
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[payments] PDF export failed (${e.runtimeType}).');
      }
      if (mounted) {
        setState(() {
          _exportError = AppFailure.from(
            e,
            fallback: "Couldn't generate the PDF. Please try again.",
          ).message;
        });
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final inv = widget.invoice;
    final profile = widget.profile;
    final currentNow = widget.now ?? TimeService.now();
    final paid = inv.isPaid;
    final tone = paid ? p.brand : p.danger;
    final cacheWidth = (28 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(1, 512);

    final String statusLabel;
    if (paid) {
      statusLabel = 'PAID';
    } else if (inv.isOverdueOn(currentNow)) {
      statusLabel = 'OVERDUE';
    } else if (inv.status == InvoiceStatus.partial || inv.settledPaise > 0) {
      statusLabel = 'PARTIAL';
    } else {
      statusLabel = 'DUE';
    }

    return AlertDialog(
      backgroundColor: p.surface0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      contentPadding: const EdgeInsets.all(22),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Image.asset(
                  'assets/images/logo.png',
                  frameBuilder: MotionImage.frameBuilder,
                  semanticLabel: HostelPaymentConfig.hostelName,
                  width: 28,
                  height: 28,
                  cacheWidth: cacheWidth,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.apartment_rounded, color: p.brand),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    HostelPaymentConfig.hostelName,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: p.ink900,
                    ),
                  ),
                ),
                StatusPill(label: statusLabel, color: tone, fontSize: 10),
                const SizedBox(width: 6),
                MotionPress(
                  child: IconButton(
                    tooltip: paid ? 'Close receipt' : 'Close invoice',
                    icon: Icon(Icons.close_rounded, size: 20, color: p.ink500),
                    onPressed: () => Navigator.of(context).pop(_shared),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              paid ? 'Official Rent Receipt' : 'Rent Invoice',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: p.ink700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${paid ? 'Receipt' : 'Invoice'} #: ${inv.receiptNumber}',
              style: TextStyle(fontSize: 11, color: p.ink500),
            ),
            const Divider(height: 20),
            _DetailRow('Resident', profile.name),
            _DetailRow('Room / Bed', profile.roomBedLabel),
            _DetailRow('Billing Cycle', inv.monthYear),
            if (inv.dueDate != null)
              _DetailRow('Due Date', PaymentDates.full.format(inv.dueDate!)),
            if (inv.hasBreakdown) ...[
              if (inv.roomRent != null)
                _DetailRow(
                  'Room Rent & Maintenance',
                  Money.format(inv.roomRent!),
                ),
              if (inv.messCharges != null)
                _DetailRow(
                  'Mess & Nutrition Dues',
                  Money.format(inv.messCharges!),
                ),
            ] else
              _DetailRow('Rent, room & mess', Money.format(inv.amountDue)),
            if (!paid && inv.settledPaise > 0)
              _DetailRow('Amount received', Money.format(inv.settled)),
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text(
                    paid ? 'Amount Paid' : 'Balance Due',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: p.ink900,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    Money.format(inv.displayAmount),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 17,
                      color: p.brand,
                    ),
                  ),
                ),
              ],
            ),
            if (_exportError case final error?) ...[
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.dangerTile(),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.danger.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: p.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(
                            color: p.danger,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: MotionPress(
                enabled: !_exporting,
                child: ElevatedButton.icon(
                  onPressed: _exporting ? null : _download,
                  icon: _exporting
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: MotionProgress(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.onBrand,
                            ),
                          ),
                        )
                      : Icon(
                          Icons.download_rounded,
                          size: 16,
                          color: p.onBrand,
                        ),
                  label: Text(
                    _exporting
                        ? 'Preparing PDF…'
                        : (paid
                              ? 'Download Receipt PDF'
                              : 'Download Invoice PDF'),
                    style: TextStyle(
                      color: p.onBrand,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    backgroundColor: p.brand,
                    foregroundColor: p.onBrand,
                    disabledBackgroundColor: p.brand.withValues(alpha: 0.6),
                    disabledForegroundColor: p.onBrand,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: p.ink500, fontSize: 12)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 12,
                color: p.ink900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
