import 'dart:async';
import 'dart:convert';

import 'package:barcode/barcode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_error_handler.dart';
import '../../core/services/time_service.dart';
import 'payment_config.dart';
import 'payments_models.dart';
import 'upi_launcher.dart';

final Barcode _qrBarcode = Barcode.qrCode();

typedef _FontAssetBytes = ({Uint8List regular, Uint8List bold});

@immutable
class _ReceiptPdfPayload {
  const _ReceiptPdfPayload({
    required this.title,
    required this.receiptNumber,
    required this.issued,
    required this.statusLabel,
    required this.isPaid,
    required this.hostelName,
    required this.payeeName,
    required this.upiId,
    required this.ifsc,
    required this.bankBranch,
    required this.residentName,
    required this.roomBedLabel,
    required this.monthYear,
    required this.dueDateText,
    required this.hasBreakdown,
    required this.roomRentText,
    required this.messChargesText,
    required this.consolidatedAmountText,
    required this.amountReceivedText,
    required this.totalLabel,
    required this.totalValueText,
    required this.qrData,
    required this.regularFontBytes,
    required this.boldFontBytes,
  });

  final String title;
  final String receiptNumber;
  final String issued;
  final String statusLabel;
  final bool isPaid;
  final String hostelName;
  final String payeeName;
  final String upiId;
  final String ifsc;
  final String bankBranch;
  final String residentName;
  final String roomBedLabel;
  final String monthYear;
  final String? dueDateText;
  final bool hasBreakdown;
  final String? roomRentText;
  final String? messChargesText;
  final String consolidatedAmountText;
  final String? amountReceivedText;
  final String totalLabel;
  final String totalValueText;
  final String? qrData;
  final Uint8List? regularFontBytes;
  final Uint8List? boldFontBytes;
}

Future<Uint8List> _renderReceiptPdfBytes(_ReceiptPdfPayload data) {
  final pw.ThemeData? theme =
      (data.regularFontBytes != null && data.boldFontBytes != null)
      ? pw.ThemeData.withFont(
          base: pw.Font.ttf(ByteData.sublistView(data.regularFontBytes!)),
          bold: pw.Font.ttf(ByteData.sublistView(data.boldFontBytes!)),
        )
      : null;

  const brand = PdfColor.fromInt(0xFF3A655B);
  const muted = PdfColor.fromInt(0xFF6E7672);
  final statusColor = data.isPaid ? brand : const PdfColor.fromInt(0xFFC76565);

  pw.Widget row(String label, String value, {bool strong = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Text(
                label,
                style: const pw.TextStyle(color: muted, fontSize: 10.5),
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
    title: '${data.title} ${data.receiptNumber}',
    author: data.hostelName,
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      theme: theme,
      margin: const pw.EdgeInsets.all(40),
      footer: (_) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 16),
        child: pw.Text(
          'This is a computer-generated document and does not require a signature.',
          style: const pw.TextStyle(color: muted, fontSize: 8.5),
        ),
      ),
      build: (_) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Text(
                data.hostelName,
                style: const pw.TextStyle(
                  fontSize: 22,
                  fontWeight: pw.FontWeight.bold,
                  color: brand,
                ),
              ),
            ),
            pw.SizedBox(width: 12),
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
                data.statusLabel,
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
          data.payeeName,
          style: const pw.TextStyle(color: muted, fontSize: 10),
        ),
        pw.SizedBox(height: 24),
        pw.Text(
          data.title,
          style: const pw.TextStyle(
            fontSize: 15,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          'No. ${data.receiptNumber}   •   Issued ${data.issued}',
          style: const pw.TextStyle(color: muted, fontSize: 10),
        ),
        pw.Divider(height: 28, color: PdfColors.grey300),
        row('Resident', data.residentName),
        row('Room / Bed', data.roomBedLabel),
        row('Billing cycle', data.monthYear),
        if (data.dueDateText != null) row('Due date', data.dueDateText!),
        pw.Divider(height: 24, color: PdfColors.grey300),
        if (data.hasBreakdown) ...[
          if (data.roomRentText != null)
            row('Room rent & maintenance', data.roomRentText!),
          if (data.messChargesText != null)
            row('Mess & dining', data.messChargesText!),
        ] else
          row('Rent, room & mess (consolidated)', data.consolidatedAmountText),
        if (data.amountReceivedText != null)
          row('Amount received', data.amountReceivedText!),
        pw.Divider(height: 24, color: PdfColors.grey300),
        row(data.totalLabel, data.totalValueText, strong: true),
        if (data.qrData != null) ...[
          pw.SizedBox(height: 28),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.BarcodeWidget(
                barcode: _qrBarcode,
                data: data.qrData!,
                width: 96,
                height: 96,
              ),
              pw.SizedBox(width: 16),
              pw.Expanded(
                child: pw.Text(
                  'Scan with any UPI app to pay.\n'
                  'UPI ID: ${data.upiId}\n'
                  'IFSC: ${data.ifsc}  •  ${data.bankBranch}',
                  style: const pw.TextStyle(color: muted, fontSize: 10),
                ),
              ),
            ],
          ),
        ],
      ],
    ),
  );

  return doc.save(enableEventLoopBalancing: kIsWeb);
}

/// Generates a real receipt / invoice PDF and hands it to the platform:
/// share sheet on Android/iOS (save to Files, Drive, WhatsApp…), browser
/// download on web, save dialog on desktop.
abstract final class ReceiptPdfService {
  static Future<bool> share(
    RentInvoice invoice,
    ResidentProfile profile,
  ) async {
    final bytes = await build(invoice, profile);
    return Printing.sharePdf(
      bytes: bytes,
      filename: '${invoice.receiptNumber}.pdf',
    );
  }

  static Future<Uint8List> build(
    RentInvoice invoice,
    ResidentProfile profile, {
    @visibleForTesting HostelRustApi? api,
  }) async {
    final fontBytes = await _loadFontBytes();
    // Built-in Helvetica has no ₹ glyph; fall back to "Rs." when offline.
    String money(num v) => fontBytes != null
        ? Money.format(v)
        : Money.format(v).replaceAll('₹', 'Rs. ');

    final now = TimeService.now();
    final paid = invoice.isPaid;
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

    final title = paid ? 'Official Rent Receipt' : 'Rent Invoice';
    final issued = PaymentDates.full.format(now);
    final dueDateText = invoice.dueDate == null
        ? null
        : PaymentDates.full.format(invoice.dueDate!);
    final roomRentText = invoice.roomRent == null
        ? null
        : money(invoice.roomRent!);
    final messChargesText = invoice.messCharges == null
        ? null
        : money(invoice.messCharges!);
    final consolidatedAmountText = money(invoice.amountDue);
    final amountReceivedText = invoice.settledPaise > 0
        ? money(invoice.settled)
        : null;
    final totalLabel = paid ? 'Total paid' : 'Balance due';
    final totalValueText = money(invoice.displayAmount);
    final qrData = (!paid && invoice.outstandingPaise >= 1)
        ? UpiPaymentRequest(
            amount: invoice.outstanding,
            note: 'Rent ${invoice.monthYear}',
            reference: invoice.receiptNumber,
          ).upiLink
        : null;

    final activeApi = api ?? HostelRustBridge.instance;
    if (fontBytes != null && await activeApi.ensureComputeAvailable()) {
      try {
        final receiptJson = jsonEncode({
          'title': title,
          'receipt_number': invoice.receiptNumber,
          'issued': issued,
          'status_label': statusLabel,
          'is_paid': paid,
          'hostel_name': HostelPaymentConfig.hostelName,
          'payee_name': HostelPaymentConfig.payeeName,
          'upi_id': HostelPaymentConfig.upiId,
          'ifsc': HostelPaymentConfig.ifsc,
          'bank_branch': HostelPaymentConfig.bankBranch,
          'resident_name': profile.name,
          'room_bed_label': profile.roomBedLabel,
          'month_year': invoice.monthYear,
          'due_date_text': dueDateText,
          'has_breakdown': invoice.hasBreakdown,
          'room_rent_text': roomRentText,
          'mess_charges_text': messChargesText,
          'consolidated_amount_text': consolidatedAmountText,
          'amount_received_text': amountReceivedText,
          'total_label': totalLabel,
          'total_value_text': totalValueText,
          'qr_data': qrData,
        });
        return await activeApi.buildReceiptPdf(
          receiptJson: receiptJson,
          fontRegularBytes: fontBytes.regular,
          fontBoldBytes: fontBytes.bold,
        );
      } catch (error, stackTrace) {
        reportAppError(
          error,
          source: 'ReceiptPdfService.build',
          stackTrace: stackTrace,
        );
      }
    }

    final payload = _ReceiptPdfPayload(
      title: title,
      receiptNumber: invoice.receiptNumber,
      issued: issued,
      statusLabel: statusLabel,
      isPaid: paid,
      hostelName: HostelPaymentConfig.hostelName,
      payeeName: HostelPaymentConfig.payeeName,
      upiId: HostelPaymentConfig.upiId,
      ifsc: HostelPaymentConfig.ifsc,
      bankBranch: HostelPaymentConfig.bankBranch,
      residentName: profile.name,
      roomBedLabel: profile.roomBedLabel,
      monthYear: invoice.monthYear,
      dueDateText: dueDateText,
      hasBreakdown: invoice.hasBreakdown,
      roomRentText: roomRentText,
      messChargesText: messChargesText,
      consolidatedAmountText: consolidatedAmountText,
      amountReceivedText: amountReceivedText,
      totalLabel: totalLabel,
      totalValueText: totalValueText,
      qrData: qrData,
      regularFontBytes: fontBytes?.regular,
      boldFontBytes: fontBytes?.bold,
    );

    return compute(_renderReceiptPdfBytes, payload);
  }

  @visibleForTesting
  static Future<ByteData> Function(String path) fontLoader = rootBundle.load;

  static Future<_FontAssetBytes?>? _fontBytesFuture;

  @visibleForTesting
  static void resetForTesting() {
    fontLoader = rootBundle.load;
    _fontBytesFuture = null;
  }

  static Future<_FontAssetBytes?> _loadFontBytes() =>
      _fontBytesFuture ??= _fetchFontBytes();

  static Future<_FontAssetBytes?> _fetchFontBytes() async {
    // Asset bundles may return SynchronousFuture (including Flutter's test
    // bundle). Normalize callbacks before joining both independent reads.
    Future<ByteData> loadFont(String path) async => await fontLoader(path);

    try {
      final fonts = await Future.wait([
        loadFont('assets/fonts/NotoSans-Regular.ttf'),
        loadFont('assets/fonts/NotoSans-Bold.ttf'),
      ]).timeout(const Duration(seconds: 6));
      return (
        regular: Uint8List.fromList(
          fonts[0].buffer.asUint8List(
            fonts[0].offsetInBytes,
            fonts[0].lengthInBytes,
          ),
        ),
        bold: Uint8List.fromList(
          fonts[1].buffer.asUint8List(
            fonts[1].offsetInBytes,
            fonts[1].lengthInBytes,
          ),
        ),
      );
    } catch (_) {
      // Allow subsequent builds to retry font asset loading if this attempt failed.
      _fontBytesFuture = null;
      return null; // Offline: render with built-in fonts.
    }
  }
}
