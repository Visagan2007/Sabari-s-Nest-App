import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MissingPluginException;

import '../../core/native/hostel_rust_bridge.dart';
import '../../shared/utils/csv_export_saver.dart';
import 'rent_ledger_models.dart';

/// Hook signature for writing exported CSV files on the host platform.
typedef CsvFileSaver = Future<String?> Function({
  required String filename,
  required String csvContent,
});

/// Result of exporting and saving a monthly rent ledger CSV.
typedef RentLedgerCsvExportResult = ({
  String csv,
  String filename,
  String? savedPath,
  Object? saveError,
  int rowCount,
});

/// Formats monthly admin rent ledgers into formula-safe, RFC 4180 CSV via Rust
/// (native IO or WebAssembly), falling back to pure Dart only when Rust compute
/// is unavailable or unsupported.
class RentLedgerCsvService {
  RentLedgerCsvService._();

  static const String ledgerCsvHeader =
      'room_no,bed_no,resident_id,resident_name,month_year,status,amount_due,amount_paid,due_date,payment_method,upi_reference';

  static String sanitizedFilename(String monthLabel) {
    final sanitized = monthLabel
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final suffix = sanitized.isEmpty ? 'ledger' : sanitized;
    return 'sabaris_nest_rent_ledger_$suffix.csv';
  }

  /// Builds canonically sorted [LedgerCsvRowInput] records matching the
  /// Postgres/worker ledger export schema.
  static List<LedgerCsvRowInput> buildRows({
    required String monthLabel,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
  }) {
    final sortedResidents = sortRentResidents(residents);
    final normalizedMonth = monthLabel.trim();

    return sortedResidents
        .map((resident) {
          final residentId = (resident['id'] ?? '').toString().trim();
          final roomNo = (resident['room_no'] ?? '').toString().trim();
          final rawBed = (resident['bed_no'] ?? '').toString().trim();
          final bedNo = rawBed.isEmpty ? '' : rentBedLabel(rawBed);
          final residentName = (resident['name'] ?? '').toString();
          final invoice = residentId.isEmpty
              ? null
              : invoicesByResidentId[residentId];
          final metrics = RentInvoiceMetrics.fromRow(invoice);

          final status = !metrics.hasInvoice
              ? 'unbilled'
              : metrics.isPaid
              ? 'paid'
              : metrics.isPartial
              ? 'partial'
              : 'pending';

          final amountDue = metrics.hasInvoice
              ? (metrics.amountDuePaise / 100).toStringAsFixed(2)
              : '';
          final amountPaid = metrics.hasInvoice
              ? (metrics.amountPaidPaise / 100).toStringAsFixed(2)
              : '';
          final dueDate = metrics.hasInvoice
              ? (invoice?['due_date'] ?? '').toString().trim()
              : '';

          return LedgerCsvRowInput(
            roomNo: roomNo,
            bedNo: bedNo,
            residentId: residentId,
            residentName: residentName,
            monthYear: normalizedMonth,
            status: status,
            amountDue: amountDue,
            amountPaid: amountPaid,
            dueDate: dueDate,
            paymentMethod: metrics.paymentMethod ?? '',
            upiReference: metrics.upiReference ?? '',
          );
        })
        .toList(growable: false);
  }

  /// Pure-Dart formula-injection neutralization and RFC 4180 cell escaping
  /// mirroring `rust/hostel_shared/src/lib.rs`.
  static String escapeCsvFieldFallback(String value) {
    final sanitized = value.replaceAll('\u0000', '');
    final trimmed = sanitized.trimLeft();
    final startsRisky =
        sanitized.isNotEmpty &&
        const {'=', '+', '-', '@', '\t', '\r'}.contains(sanitized[0]);
    final trimmedRisky =
        trimmed.isNotEmpty && const {'=', '+', '-', '@'}.contains(trimmed[0]);
    final prefixed = (startsRisky || trimmedRisky) ? "'$sanitized" : sanitized;

    if (prefixed.contains(',') ||
        prefixed.contains('"') ||
        prefixed.contains('\n') ||
        prefixed.contains('\r')) {
      return '"${prefixed.replaceAll('"', '""')}"';
    }
    return prefixed;
  }

  /// Pure-Dart CRLF CSV renderer mirroring `hostel_shared::format_ledger_csv`.
  static String formatLedgerCsvFallback(List<LedgerCsvRowInput> rows) {
    final out = StringBuffer(ledgerCsvHeader)..write('\r\n');
    for (final row in rows) {
      final cells = [
        row.roomNo,
        row.bedNo,
        row.residentId,
        row.residentName,
        row.monthYear,
        row.status,
        row.amountDue,
        row.amountPaid,
        row.dueDate,
        row.paymentMethod,
        row.upiReference,
      ];
      for (var i = 0; i < cells.length; i++) {
        if (i > 0) out.write(',');
        out.write(escapeCsvFieldFallback(cells[i]));
      }
      out.write('\r\n');
    }
    return out.toString();
  }

  static Future<String> _encodeRows(
    List<LedgerCsvRowInput> rows, {
    HostelRustApi? api,
  }) async {
    final activeApi = api ?? HostelRustBridge.instance;
    try {
      if (await activeApi.ensureComputeAvailable()) {
        return await activeApi.exportRentLedgerCsv(rows);
      }
    } on UnsupportedError {
      // Pure-Dart fallback runs only when Rust compute is unavailable or unsupported.
    }
    return formatLedgerCsvFallback(rows);
  }

  /// Builds the formula-safe CSV document for the active month's ledger.
  static Future<String> buildCsv({
    required String monthLabel,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    @visibleForTesting HostelRustApi? api,
  }) {
    final rows = buildRows(
      monthLabel: monthLabel,
      residents: residents,
      invoicesByResidentId: invoicesByResidentId,
    );
    return _encodeRows(rows, api: api);
  }

  /// Builds the formula-safe CSV document, sanitized filename, and row count
  /// without touching disk or clipboard.
  static Future<({String csv, String filename, int rowCount})> prepareCsv({
    required String monthLabel,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    @visibleForTesting HostelRustApi? api,
  }) async {
    final rows = buildRows(
      monthLabel: monthLabel,
      residents: residents,
      invoicesByResidentId: invoicesByResidentId,
    );
    final csv = await _encodeRows(rows, api: api);
    return (
      csv: csv,
      filename: sanitizedFilename(monthLabel),
      rowCount: rows.length,
    );
  }

  /// Attempts to write [csvContent] to disk without throwing on failure,
  /// treating [MissingPluginException] as a platform no-op (`savedPath: null`).
  static Future<({String? savedPath, Object? saveError})> trySaveCsv({
    required String filename,
    required String csvContent,
    CsvFileSaver? fileSaver,
  }) async {
    try {
      final savedPath = await (fileSaver ?? saveCsvExportFile)(
        filename: filename,
        csvContent: csvContent,
      );
      return (savedPath: savedPath, saveError: null);
    } on MissingPluginException {
      // Widget test bindings without path_provider continue with clipboard export.
      return (savedPath: null, saveError: null);
    } catch (error) {
      return (savedPath: null, saveError: error);
    }
  }

  /// Builds the CSV document and attempts to save it to the host's documents
  /// directory on IO platforms (returning `savedPath: null` on Web or missing
  /// plugin, and capturing IO errors in `saveError`).
  static Future<RentLedgerCsvExportResult> exportAndSave({
    required String monthLabel,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
    @visibleForTesting HostelRustApi? api,
    CsvFileSaver? fileSaver,
  }) async {
    final prepared = await prepareCsv(
      monthLabel: monthLabel,
      residents: residents,
      invoicesByResidentId: invoicesByResidentId,
      api: api,
    );
    final saveOutcome = await trySaveCsv(
      filename: prepared.filename,
      csvContent: prepared.csv,
      fileSaver: fileSaver,
    );
    return (
      csv: prepared.csv,
      filename: prepared.filename,
      savedPath: saveOutcome.savedPath,
      saveError: saveOutcome.saveError,
      rowCount: prepared.rowCount,
    );
  }
}
