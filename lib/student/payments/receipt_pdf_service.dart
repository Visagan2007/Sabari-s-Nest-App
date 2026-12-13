import 'dart:async';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/services/time_service.dart';
import 'payment_config.dart';
import 'payments_models.dart';
import 'upi_launcher.dart';

/// Generates a real receipt / invoice PDF and hands it to the platform:
/// share sheet on Android/iOS (save to Files, Drive, WhatsApp…), browser
/// download on web, save dialog on desktop.
abstract final class ReceiptPdfService {
  static Future<void> share(
    RentInvoice invoice,
    ResidentProfile profile,
  ) async {
    final bytes = await build(invoice, profile);
    await Printing.sharePdf(
      bytes: bytes,
      filename: '${invoice.receiptNumber}.pdf',
    );
  }

  static Future<Uint8List> build(
    RentInvoice invoice,
    ResidentProfile profile,
  ) async {
    final theme = await _loadTheme();
    // Built-in Helvetica has no ₹ glyph; fall back to "Rs." when offline.
    String money(num v) => theme != null
        ? Money.format(v)
        : Money.format(v).replaceAll('₹', 'Rs. ');

    final brand = const PdfColor.fromInt(0xFF3A655B);
    final muted = const PdfColor.fromInt(0xFF6E7672);
    final statusColor = invoice.isPaid
        ? brand
        : const PdfColor.fromInt(0xFFC76565);
    final title = invoice.isPaid ? 'Official Rent Receipt' : 'Rent Invoice';
    final issued = PaymentDates.full.format(TimeService.now());

    pw.Widget row(String label, String value, {bool strong = false}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 4),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                child: pw.Text(
                  label,
                  style: pw.TextStyle(color: muted, fontSize: 10.5),
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: pw.Text(
                  value,
                  textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(
                    fontSize: strong ? 13 : 10.5,
                    fontWeight: strong
                        ? pw.FontWeight.bold
                        : pw.FontWeight.normal,
                    color: strong ? brand : PdfColors.black,
                  ),
                ),
              ),
            ],
          ),
        );

    final doc = pw.Document(
      title: '$title ${invoice.receiptNumber}',
      author: HostelPaymentConfig.hostelName,
    );

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        theme: theme,
        margin: const pw.EdgeInsets.all(40),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  HostelPaymentConfig.hostelName,
                  style: pw.TextStyle(
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                    color: brand,
                  ),
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: statusColor),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Text(
                    invoice.isPaid ? 'PAID' : 'DUE',
                    style: pw.TextStyle(
                      color: statusColor,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              HostelPaymentConfig.payeeName,
              style: pw.TextStyle(color: muted, fontSize: 10),
            ),
            pw.SizedBox(height: 24),
            pw.Text(
              title,
              style: const pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'No. ${invoice.receiptNumber}   •   Issued $issued',
              style: pw.TextStyle(color: muted, fontSize: 10),
            ),
            pw.Divider(height: 28, color: PdfColors.grey300),
            row('Resident', profile.name),
            row('Room / Bed', profile.roomBedLabel),
            row('Billing cycle', invoice.monthYear),
            if (invoice.dueDate != null)
              row('Due date', PaymentDates.full.format(invoice.dueDate!)),
            pw.Divider(height: 24, color: PdfColors.grey300),
            if (invoice.hasBreakdown) ...[
              if (invoice.roomRent != null)
                row('Room rent & maintenance', money(invoice.roomRent!)),
              if (invoice.messCharges != null)
                row('Mess & dining', money(invoice.messCharges!)),
            ] else
              row('Rent, room & mess (consolidated)', money(invoice.amountDue)),
            if (invoice.settled > 0)
              row('Amount received', money(invoice.settled)),
            pw.Divider(height: 24, color: PdfColors.grey300),
            row(
              invoice.isPaid ? 'Total paid' : 'Balance due',
              money(invoice.displayAmount),
              strong: true,
            ),
            if (!invoice.isPaid && invoice.outstanding > 0) ...[
              pw.SizedBox(height: 28),
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.BarcodeWidget(
                    barcode: Barcode.qrCode(),
                    data: UpiPaymentRequest(
                      amount: invoice.outstanding,
                      note: 'Rent ${invoice.monthYear}',
                    ).upiLink,
                    width: 96,
                    height: 96,
                  ),
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    child: pw.Text(
                      'Scan with any UPI app to pay.\n'
                      'UPI ID: ${HostelPaymentConfig.upiId}\n'
                      'IFSC: ${HostelPaymentConfig.ifsc}  •  ${HostelPaymentConfig.bankBranch}',
                      style: pw.TextStyle(color: muted, fontSize: 10),
                    ),
                  ),
                ],
              ),
            ],
            pw.Spacer(),
            pw.Text(
              'This is a computer-generated document and does not require a signature.',
              style: pw.TextStyle(color: muted, fontSize: 8.5),
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }

  static Future<pw.ThemeData?>? _themeFuture;

  static Future<pw.ThemeData?> _loadTheme() => _themeFuture ??= _fetchTheme();

  static Future<pw.ThemeData?> _fetchTheme() async {
    // Asset bundles may return SynchronousFuture (including Flutter's test
    // bundle). Normalize callbacks before joining both independent reads.
    Future<ByteData> loadFont(String path) async => await rootBundle.load(path);

    try {
      final fonts = await Future.wait([
        loadFont('assets/fonts/NotoSans-Regular.ttf'),
        loadFont('assets/fonts/NotoSans-Bold.ttf'),
      ]).timeout(const Duration(seconds: 6));
      return pw.ThemeData.withFont(
        base: pw.Font.ttf(fonts[0]),
        bold: pw.Font.ttf(fonts[1]),
      );
    } catch (_) {
      return null; // Offline: render with built-in fonts.
    }
  }
}
