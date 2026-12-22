import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../../shared/utils/bed_number.dart';

/// Currency and paise helpers aligned with student payment models without
/// crossing feature-layer boundaries.
abstract final class RentMoney {
  static final NumberFormat _whole = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '\u20B9',
    decimalDigits: 0,
  );
  static final NumberFormat _paise = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '\u20B9',
    decimalDigits: 2,
  );
  static final RegExp _trailingZerosPattern = RegExp(r'0+$');
  static final RegExp _trailingDotPattern = RegExp(r'\.$');

  static int toPaise(num value) => value.isFinite ? (value * 100).round() : 0;

  static num fromPaise(int paise) =>
      paise % 100 == 0 ? paise ~/ 100 : paise / 100;

  static num parseNum(Object? value) => parseNumOrNull(value) ?? 0;

  static num? parseNumOrNull(Object? value) {
    if (value == null) return null;
    final parsed = value is num
        ? value
        : (value is String ? num.tryParse(value.trim()) : null);
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return parsed == 0 ? 0 : parsed;
  }

  static String format(num value) {
    if (!value.isFinite) return '\u20B90';
    final paise = toPaise(value);
    return (paise % 100 == 0 ? _whole : _paise).format(paise / 100);
  }

  static String formatCompact(num amount) {
    if (!amount.isFinite || amount <= 0) return '\u20B90';
    final rounded = amount.round();
    if (rounded >= 99950) {
      final trimmed = (rounded / 100000)
          .toStringAsFixed(2)
          .replaceFirst(_trailingZerosPattern, '')
          .replaceFirst(_trailingDotPattern, '');
      return '\u20B9${trimmed}L';
    }
    if (rounded >= 1000) {
      final formatted = (rounded / 1000).toStringAsFixed(1);
      final trimmed = formatted.endsWith('.0')
          ? formatted.substring(0, formatted.length - 2)
          : formatted;
      return '\u20B9${trimmed}k';
    }
    return '\u20B9$rounded';
  }

  static String inputText(num value) {
    if (!value.isFinite) return '0';
    final paise = toPaise(value);
    if (paise % 100 == 0) return (paise ~/ 100).toString();
    return (paise / 100).toString();
  }
}

/// Computes the canonical DB status (`paid`, `partial`, `pending`) for an invoice.
String computeRentStatus({required num amountDue, required num amountPaid}) {
  final duePaise = math.max(0, RentMoney.toPaise(amountDue));
  final paidPaise = math.max(0, RentMoney.toPaise(amountPaid));
  if (duePaise > 0 && paidPaise >= duePaise) return 'paid';
  if (paidPaise > 0) return 'partial';
  return 'pending';
}

/// Integer-paise invoice metrics matching `RentInvoice.isPaid` parity.
class RentInvoiceMetrics {
  const RentInvoiceMetrics({
    required this.hasInvoice,
    required this.amountDuePaise,
    required this.amountPaidPaise,
    required this.isPaid,
    required this.settledPaise,
    required this.outstandingPaise,
    this.roomRent,
    this.messCharges,
    this.paymentMethod,
    this.upiReference,
  });

  static num? _nullableMoney(Object? value) {
    if (value == null) return null;
    final parsed = value is num ? value : num.tryParse(value.toString().trim());
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return parsed;
  }

  static String? _nonEmptyText(Object? value) {
    final trimmed = value?.toString().trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  factory RentInvoiceMetrics.fromRow(Map<String, dynamic>? invoice) {
    if (invoice == null) {
      return const RentInvoiceMetrics(
        hasInvoice: false,
        amountDuePaise: 0,
        amountPaidPaise: 0,
        isPaid: false,
        settledPaise: 0,
        outstandingPaise: 0,
      );
    }
    final status = (invoice['status']?.toString() ?? '').trim().toLowerCase();
    final duePaise = math.max(
      0,
      RentMoney.toPaise(RentMoney.parseNum(invoice['amount_due'])),
    );
    final paidPaise = math.max(
      0,
      RentMoney.toPaise(RentMoney.parseNum(invoice['amount_paid'])),
    );
    final isPaid = status == 'paid' || paidPaise >= duePaise;
    final settledPaise = isPaid
        ? math.max(paidPaise, duePaise)
        : math.max(paidPaise, 0);
    final outstandingPaise = isPaid ? 0 : math.max(duePaise - paidPaise, 0);
    return RentInvoiceMetrics(
      hasInvoice: true,
      amountDuePaise: duePaise,
      amountPaidPaise: paidPaise,
      isPaid: isPaid,
      settledPaise: settledPaise,
      outstandingPaise: outstandingPaise,
      roomRent: _nullableMoney(invoice['room_rent']),
      messCharges: _nullableMoney(invoice['mess_charges']),
      paymentMethod: _nonEmptyText(invoice['payment_method']),
      upiReference: _nonEmptyText(invoice['upi_reference']),
    );
  }

  final bool hasInvoice;
  final int amountDuePaise;
  final int amountPaidPaise;
  final bool isPaid;
  final int settledPaise;
  final int outstandingPaise;
  final num? roomRent;
  final num? messCharges;
  final String? paymentMethod;
  final String? upiReference;

  bool get isPartial => hasInvoice && !isPaid && amountPaidPaise > 0;
  num get amountDue => RentMoney.fromPaise(amountDuePaise);
  num get amountPaid => RentMoney.fromPaise(amountPaidPaise);
  num get settled => RentMoney.fromPaise(settledPaise);
  num get outstanding => RentMoney.fromPaise(outstandingPaise);
}

/// Summary totals and resident counts scoped strictly to the loaded residents.
class RentLedgerSummary {
  const RentLedgerSummary({
    required this.totalCollectedPaise,
    required this.totalExpectedPaise,
    required this.totalPendingPaise,
    required this.paidResidentsCount,
    required this.pendingResidentsCount,
    required this.missingInvoicesCount,
  });

  factory RentLedgerSummary.compute({
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoicesByResidentId,
  }) {
    var collectedPaise = 0;
    var expectedPaise = 0;
    var pendingPaise = 0;
    var paidCount = 0;
    var pendingCount = 0;
    var missingCount = 0;

    for (final resident in residents) {
      final residentId = (resident['id'] ?? '').toString().trim();
      final invoice = residentId.isEmpty
          ? null
          : invoicesByResidentId[residentId];
      if (invoice == null) {
        missingCount++;
        continue;
      }
      final metrics = RentInvoiceMetrics.fromRow(invoice);
      expectedPaise += metrics.amountDuePaise;
      collectedPaise += metrics.settledPaise;
      pendingPaise += metrics.outstandingPaise;
      if (metrics.isPaid) {
        paidCount++;
      } else {
        pendingCount++;
      }
    }

    return RentLedgerSummary(
      totalCollectedPaise: collectedPaise,
      totalExpectedPaise: expectedPaise,
      totalPendingPaise: pendingPaise,
      paidResidentsCount: paidCount,
      pendingResidentsCount: pendingCount,
      missingInvoicesCount: missingCount,
    );
  }

  final int totalCollectedPaise;
  final int totalExpectedPaise;
  final int totalPendingPaise;
  final int paidResidentsCount;
  final int pendingResidentsCount;
  final int missingInvoicesCount;

  num get totalCollected => RentMoney.fromPaise(totalCollectedPaise);
  num get totalExpected => RentMoney.fromPaise(totalExpectedPaise);
  num get totalPending => RentMoney.fromPaise(totalPendingPaise);

  double get collectionRatio {
    if (totalExpectedPaise <= 0) return 0.0;
    return (totalCollectedPaise / totalExpectedPaise).clamp(0.0, 1.0);
  }
}

String rentFloorForRoom(String? rawRoom) {
  if (rawRoom == null) return 'Unassigned';
  final room = rawRoom.trim().toUpperCase();
  if (room.isEmpty) return 'Unassigned';
  if (room.startsWith('F') || room.startsWith('1')) return '1st Floor';
  if (room.startsWith('S') || room.startsWith('2')) return '2nd Floor';
  if (room.startsWith('T') || room.startsWith('3')) return '3rd Floor';
  if (room.startsWith('G') || room.startsWith('0')) return 'Ground Floor';
  return 'Room $room';
}

int rentFloorRank(String floor) {
  if (floor.contains('Ground')) return 0;
  if (floor.contains('1')) return 1;
  if (floor.contains('2')) return 2;
  if (floor.contains('3')) return 3;
  if (floor.contains('4')) return 4;
  return 99;
}

String rentBedLabel(Object? rawBed) {
  final trimmed = (rawBed ?? '').toString().trim();
  if (trimmed.isEmpty) return '-';
  return normalizedBedNumber(trimmed);
}

DateTime rentDueDateForMonth(DateTime selectedDate) => DateTime(
  selectedDate.year,
  selectedDate.month,
  1,
).add(const Duration(days: 7));

/// Canonical sort comparator for rent ledger exports (room -> bed -> name).
int compareRentResidents(Map<String, dynamic> a, Map<String, dynamic> b) {
  final roomA = (a['room_no'] ?? '').toString().trim();
  final roomB = (b['room_no'] ?? '').toString().trim();
  final roomCmp = roomA.compareTo(roomB);
  if (roomCmp != 0) return roomCmp;
  final bedA = rentBedLabel(a['bed_no']);
  final bedB = rentBedLabel(b['bed_no']);
  final bedCmp = bedA.compareTo(bedB);
  if (bedCmp != 0) return bedCmp;
  return (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
}

/// Returns a new list of [residents] sorted in canonical ledger export order.
List<Map<String, dynamic>> sortRentResidents(
  Iterable<Map<String, dynamic>> residents,
) => [...residents]..sort(compareRentResidents);
