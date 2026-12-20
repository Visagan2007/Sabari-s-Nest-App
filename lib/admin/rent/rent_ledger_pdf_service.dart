import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/native/hostel_rust_bridge.dart';
import '../../core/network/app_error_handler.dart';
import 'rent_ledger_models.dart';

/// Monthly rent ledger input bundle entry for multi-month audit PDF exports.
typedef RentLedgerBundleEntry = ({
  String monthLabel,
  RentLedgerSummary summary,
  List<Map<String, dynamic>> residents,
  Map<String, Map<String, dynamic>> invoicesByResidentId,
});

final class _PreparedLedgerSection {
  const _PreparedLedgerSection({
    required this.monthLabel,
    required this.generatedAt,
    required this.summary,
    required this.residentsCount,
    required this.rows,
  });

  final String monthLabel;
  final String generatedAt;
  final RentLedgerSummary summary;
  final int residentsCount;
  final List<List<String>> rows;

  Map<String, dynamic> toJson({required bool includeGeneratedAt}) => {
    'month_label': monthLabel,
    if (includeGeneratedAt) 'generated_at': generatedAt,
    'summary': {
      'collected_display': RentMoney.format(summary.totalCollected),
      'paid_count': summary.paidResidentsCount,
      'pending_display': RentMoney.format(summary.totalPending),
      'pending_count': summary.pendingResidentsCount,
      'expected_display': RentMoney.format(summary.totalExpected),
      'recovery_pct': (summary.collectionRatio * 100).toStringAsFixed(1),
      'residents_count': residentsCount,
      'unbilled_count': summary.missingInvoicesCount,
    },
    'rows': [
      for (final row in rows)
        {
          'room_bed': row[0],
          'resident': row[1],
          'status': row[2],
          'billed': row[3],
          'paid': row[4],
          'balance': row[5],
          'method_ref': row[6],
        },
    ],
  };
}

/// Builds and shares formatted monthly and annual rent ledger report PDFs.
class RentLedgerPdfService {
  RentLedgerPdfService._();

  static const String _hostelTitle = "Sabari's Nest Hostel";

  /// Resident count above which single-month exports delegate to Rust.
  static const int rustBulkThreshold = 100;

  static Uint8List? _regularFontBytes;
  static Uint8List? _boldFontBytes;
  static pw.Font? _regularFont;
  static pw.Font? _boldFont;

  static Future<({Uint8List regular, Uint8List bold})> _loadFontBytes() async {
    if (_regularFontBytes == null) {
      final data = await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
      _regularFontBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
    }
    if (_boldFontBytes == null) {
      final data = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
      _boldFontBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
    }
    return (regular: _regularFontBytes!, bold: _boldFontBytes!);
  }

  static Future<({pw.Font regular, pw.Font bold})> _loadFonts() async {
    final bytes = await _loadFontBytes();
    _regularFont ??= pw.Font.ttf(ByteData.sublistView(bytes.regular));
    _boldFont ??= pw.Font.ttf(ByteData.sublistView(bytes.bold));
    return (regular: _regularFont!, bold: _boldFont!);
  }

  static _PreparedLedgerSection _prepareSection({
    required String monthLabel,
    required RentLedgerSummary summary,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    required String timestamp,
  }) {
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

    return _PreparedLedgerSection(
      monthLabel: monthLabel,
      generatedAt: timestamp,
      summary: summary,
      residentsCount: residents.length,
      rows: rows,
    );
  }

  static Future<Uint8List> build({
    required String monthLabel,
    required RentLedgerSummary summary,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    DateTime? generatedAt,
    @visibleForTesting HostelRustApi? api,
  }) async {
    final timestamp = DateFormat('dd MMM yyyy, hh:mm a')
        .format((generatedAt ?? DateTime.now()).toLocal());
    final section = _prepareSection(
      monthLabel: monthLabel,
      summary: summary,
      residents: residents,
      invoicesByResidentId: invoicesByResidentId,
      timestamp: timestamp,
    );

    final activeApi = api ?? HostelRustBridge.instance;
    if (residents.length > rustBulkThreshold && activeApi.isNativeAvailable) {
      try {
        final fontBytes = await _loadFontBytes();
        final reportJson = jsonEncode({
          'title': _hostelTitle,
          ...section.toJson(includeGeneratedAt: true),
        });
        return await activeApi.buildBulkRentLedgerPdf(
          reportJson: reportJson,
          fontRegularBytes: fontBytes.regular,
          fontBoldBytes: fontBytes.bold,
        );
      } catch (error, stackTrace) {
        reportAppError(
          error,
          source: 'RentLedgerPdfService.build',
          stackTrace: stackTrace,
        );
      }
    }

    return _buildDartPdf([section]);
  }

  /// Builds a multi-month annual rent ledger audit bundle PDF.
  ///
  /// Delegates directly to Rust when native FFI is available and falls back
  /// transparently to a multi-section pure-Dart PDF on Web or native failure.
  static Future<Uint8List> buildAnnualBundle({
    required List<RentLedgerBundleEntry> entries,
    DateTime? generatedAt,
    @visibleForTesting HostelRustApi? api,
  }) async {
    final timestamp = DateFormat('dd MMM yyyy, hh:mm a')
        .format((generatedAt ?? DateTime.now()).toLocal());
    final sections = entries
        .map(
          (entry) => _prepareSection(
            monthLabel: entry.monthLabel,
            summary: entry.summary,
            residents: entry.residents,
            invoicesByResidentId: entry.invoicesByResidentId,
            timestamp: timestamp,
          ),
        )
        .toList(growable: false);

    final activeApi = api ?? HostelRustBridge.instance;
    if (sections.isNotEmpty && activeApi.isNativeAvailable) {
      try {
        final fontBytes = await _loadFontBytes();
        final reportJson = jsonEncode({
          'title': _hostelTitle,
          'generated_at': timestamp,
          'sections': [
            for (final section in sections)
              section.toJson(includeGeneratedAt: false),
          ],
        });
        return await activeApi.buildBulkRentLedgerPdf(
          reportJson: reportJson,
          fontRegularBytes: fontBytes.regular,
          fontBoldBytes: fontBytes.bold,
        );
      } catch (error, stackTrace) {
        reportAppError(
          error,
          source: 'RentLedgerPdfService.buildAnnualBundle',
          stackTrace: stackTrace,
        );
      }
    }

    return _buildDartPdf(sections);
  }

  static Future<Uint8List> _buildDartPdf(
    List<_PreparedLedgerSection> sections,
  ) async {
    final fonts = await _loadFonts();
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold),
    );

    if (sections.isEmpty) {
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => pw.Text(
            'No monthly rent ledger sections to export.',
            style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700),
          ),
        ),
      );
      return pdf.save();
    }

    for (final section in sections) {
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(28),
          build: (_) => _buildSectionWidgets(section),
        ),
      );
    }

    return pdf.save();
  }

  static List<pw.Widget> _buildSectionWidgets(
    _PreparedLedgerSection section,
  ) => [
    pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              _hostelTitle,
              style: const pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.teal900,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              'Monthly Rent Ledger — ${section.monthLabel}',
              style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
            ),
          ],
        ),
        pw.Text(
          'Generated ${section.generatedAt}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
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
            RentMoney.format(section.summary.totalCollected),
            '${section.summary.paidResidentsCount} paid',
          ),
          _summaryMetric(
            'Pending',
            RentMoney.format(section.summary.totalPending),
            '${section.summary.pendingResidentsCount} due',
          ),
          _summaryMetric(
            'Total Expected',
            RentMoney.format(section.summary.totalExpected),
            '${(section.summary.collectionRatio * 100).toStringAsFixed(1)}% recovery',
          ),
          _summaryMetric(
            'Residents',
            '${section.residentsCount}',
            '${section.summary.missingInvoicesCount} unbilled',
          ),
        ],
      ),
    ),
    pw.SizedBox(height: 16),
    if (section.rows.isEmpty)
      pw.Text(
        'No enrolled residents for ${section.monthLabel}.',
        style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700),
      )
    else
      pw.TableHelper.fromTextArray(
        headerStyle: const pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.white,
        ),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.teal800),
        cellStyle: const pw.TextStyle(fontSize: 8.5),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        headers: const [
          'Room / Bed',
          'Resident',
          'Status',
          'Billed',
          'Paid',
          'Balance',
          'Method / Ref',
        ],
        data: section.rows,
      ),
  ];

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
