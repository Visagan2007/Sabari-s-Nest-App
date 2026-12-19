import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'rent_ledger_models.dart';

/// Builds and shares a formatted monthly rent ledger report PDF.
class RentLedgerPdfService {
  RentLedgerPdfService._();

  static pw.Font? _regularFont;
  static pw.Font? _boldFont;

  static Future<({pw.Font regular, pw.Font bold})> _loadFonts() async {
    _regularFont ??= pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'),
    );
    _boldFont ??= pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'),
    );
    return (regular: _regularFont!, bold: _boldFont!);
  }

  static Future<Uint8List> build({
    required String monthLabel,
    required RentLedgerSummary summary,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    DateTime? generatedAt,
  }) async {
    final fonts = await _loadFonts();
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    );
    final timestamp = DateFormat('dd MMM yyyy, hh:mm a')
        .format((generatedAt ?? DateTime.now()).toLocal());

    final sortedResidents = [...residents]
      ..sort((a, b) {
        final roomA = (a['room_no'] ?? '').toString().trim();
        final roomB = (b['room_no'] ?? '').toString().trim();
        final roomCmp = roomA.compareTo(roomB);
        if (roomCmp != 0) return roomCmp;
        final bedA = rentBedLabel(a['bed_no']);
        final bedB = rentBedLabel(b['bed_no']);
        final bedCmp = bedA.compareTo(bedB);
        if (bedCmp != 0) return bedCmp;
        return (a['name'] ?? '').toString().compareTo(
          (b['name'] ?? '').toString(),
        );
      });

    final rows = sortedResidents
        .map((resident) {
          final residentId = (resident['id'] ?? '').toString().trim();
          final name = (resident['name'] ?? '').toString().trim();
          final room = (resident['room_no'] ?? '').toString().trim();
          final bed = rentBedLabel(resident['bed_no']);
          final invoice = residentId.isEmpty
              ? null
              : invoicesByResidentId[residentId];
          final metrics = RentInvoiceMetrics.fromRow(invoice);

          final statusLabel = !metrics.hasInvoice
              ? 'Unbilled'
              : metrics.isPaid
              ? 'Paid'
              : metrics.isPartial
              ? 'Partial'
              : 'Due';

          final methodParts = <String>[
            if (metrics.paymentMethod != null) metrics.paymentMethod!,
            if (metrics.upiReference != null) metrics.upiReference!,
          ];

          return <String>[
            '${room.isEmpty ? 'Unassigned' : room} / $bed',
            name.isEmpty ? 'Unknown' : name,
            statusLabel,
            metrics.hasInvoice ? RentMoney.format(metrics.amountDue) : '-',
            metrics.hasInvoice ? RentMoney.format(metrics.settled) : '-',
            metrics.hasInvoice ? RentMoney.format(metrics.outstanding) : '-',
            methodParts.isEmpty ? '-' : methodParts.join(' · '),
          ];
        })
        .toList(growable: false);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    "Sabari's Nest Hostel",
                    style: const pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.teal900,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Monthly Rent Ledger — $monthLabel',
                    style: const pw.TextStyle(
                      fontSize: 12,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.Text(
                'Generated $timestamp',
                style: const pw.TextStyle(
                  fontSize: 9,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
              border: pw.Border.all(color: PdfColors.grey300),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _summaryMetric(
                  'Collected',
                  RentMoney.format(summary.totalCollected),
                  '${summary.paidResidentsCount} paid',
                ),
                _summaryMetric(
                  'Pending',
                  RentMoney.format(summary.totalPending),
                  '${summary.pendingResidentsCount} due',
                ),
                _summaryMetric(
                  'Total Expected',
                  RentMoney.format(summary.totalExpected),
                  '${(summary.collectionRatio * 100).toStringAsFixed(1)}% recovery',
                ),
                _summaryMetric(
                  'Residents',
                  '${residents.length}',
                  '${summary.missingInvoicesCount} unbilled',
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          if (rows.isEmpty)
            pw.Text(
              'No enrolled residents for $monthLabel.',
              style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700),
            )
          else
            pw.TableHelper.fromTextArray(
              headerStyle: const pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
              headerDecoration: const pw.BoxDecoration(
                color: PdfColors.teal800,
              ),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 5,
              ),
              headers: const [
                'Room / Bed',
                'Resident',
                'Status',
                'Billed',
                'Paid',
                'Balance',
                'Method / Ref',
              ],
              data: rows,
            ),
        ],
      ),
    );

    return pdf.save();
  }

  static pw.Widget _summaryMetric(String title, String value, String sub) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          title,
          style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: const pw.TextStyle(
            fontSize: 11.5,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.Text(
          sub,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }

  static Future<void> share({
    required String monthLabel,
    required RentLedgerSummary summary,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
  }) async {
    final bytes = await build(
      monthLabel: monthLabel,
      summary: summary,
      residents: residents,
      invoicesByResidentId: invoicesByResidentId,
    );
    final sanitized = monthLabel.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'sabaris_nest_rent_ledger_$sanitized.pdf',
    );
  }
}
