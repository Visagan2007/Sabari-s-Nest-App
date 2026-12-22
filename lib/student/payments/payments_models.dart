import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../shared/utils/bed_number.dart';
import '../../core/services/time_service.dart';

// =============================================================================
// Formatting
// =============================================================================

/// Currency formatting with Indian digit grouping (₹1,23,456).
///
/// `amount_due` / `amount_paid` are Postgres `NUMERIC`, so paise are preserved
/// instead of being truncated with `toInt()` as the old screen did.
abstract final class Money {
  static final NumberFormat _whole = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );
  static final NumberFormat _paise = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );

  static int toPaise(num value) => (value * 100).round();

  static num fromPaise(int paise) =>
      paise % 100 == 0 ? paise ~/ 100 : paise / 100;

  static String format(num value) {
    if (!value.isFinite) return '₹0';
    final paise = toPaise(value);
    return (paise % 100 == 0 ? _whole : _paise).format(paise / 100);
  }
}

/// Cached date formatters — `DateFormat` construction is not free and the old
/// screen rebuilt them for every receipt row on every frame.
abstract final class PaymentDates {
  static final DateFormat monthYear = DateFormat('MMMM yyyy');
  static final DateFormat dayMonth = DateFormat('dd MMM');
  static final DateFormat full = DateFormat('dd MMM yyyy');
}

num _num(Object? v) => _numOrNull(v) ?? 0;

num? _numOrNull(Object? v) {
  if (v == null) return null;
  final value = v is num ? v : (v is String ? num.tryParse(v.trim()) : null);
  if (value == null || !value.isFinite || value < 0) {
    throw const FormatException('Invalid payment amount.');
  }
  return value == 0 ? 0 : value;
}

final RegExp _nonAlphaNumPattern = RegExp(r'[^a-zA-Z0-9]');
final RegExp _isoCalendarDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final RegExp _isoTimestampPrefixPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?',
);

bool _isValidCalendarDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}

/// Parses Postgres `date` / `timestamptz` strings. `timestamptz` arrives in
/// UTC, so convert to local time — otherwise receipts issued late evening IST
/// show the previous day.
DateTime? _date(Object? v) {
  if (v == null) return null;
  final text = v.toString().trim();
  if (text.isEmpty) return null;
  final dateMatch = _isoCalendarDatePattern.firstMatch(text);
  if (dateMatch != null) {
    final year = int.parse(dateMatch.group(1)!);
    final month = int.parse(dateMatch.group(2)!);
    final day = int.parse(dateMatch.group(3)!);
    if (!_isValidCalendarDate(year, month, day)) return null;
    return DateTime.utc(year, month, day);
  }
  final tsMatch = _isoTimestampPrefixPattern.firstMatch(text);
  if (tsMatch == null) return null;
  final year = int.parse(tsMatch.group(1)!);
  final month = int.parse(tsMatch.group(2)!);
  final day = int.parse(tsMatch.group(3)!);
  final hour = int.parse(tsMatch.group(4)!);
  final minute = int.parse(tsMatch.group(5)!);
  final second = tsMatch.group(6) == null ? 0 : int.parse(tsMatch.group(6)!);
  if (!_isValidCalendarDate(year, month, day) ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    return null;
  }
  return TimeService.parseIst(text);
}

DateTime _dayOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// Whole-day difference that is immune to DST hour shifts.
int _daysBetween(DateTime from, DateTime to) =>
    (_dayOnly(to).difference(_dayOnly(from)).inHours / 24).round();

// =============================================================================
// Rent invoice
// =============================================================================

enum InvoiceStatus {
  paid,
  partial,
  pending,
  overdue;

  static InvoiceStatus parse(Object? raw) {
    switch (raw?.toString().trim().toLowerCase()) {
      case 'paid':
        return InvoiceStatus.paid;
      case 'partial':
        return InvoiceStatus.partial;
      case 'overdue':
        return InvoiceStatus.overdue;
      default:
        return InvoiceStatus.pending;
    }
  }
}

@immutable
class RentInvoice {
  const RentInvoice({
    required this.id,
    required this.status,
    required this.amountDue,
    required this.amountPaid,
    required this.monthYear,
    this.dueDate,
    this.createdAt,
    this.roomRent,
    this.messCharges,
  });

  factory RentInvoice.fromJson(Map<String, dynamic> json) {
    final month = json['month_year']?.toString().trim() ?? '';
    return RentInvoice(
      id: json['id']?.toString() ?? '',
      status: InvoiceStatus.parse(json['status']),
      amountDue: _num(json['amount_due']),
      amountPaid: _num(json['amount_paid']),
      monthYear: month.isEmpty ? 'Monthly Rent' : month,
      dueDate: _date(json['due_date']),
      createdAt: _date(json['created_at']),
      roomRent: _numOrNull(json['room_rent']),
      messCharges: _numOrNull(json['mess_charges']),
    );
  }

  final String id;
  final InvoiceStatus status;
  final num amountDue;
  final num amountPaid;
  final String monthYear;
  final DateTime? dueDate;
  final DateTime? createdAt;

  /// Optional itemisation. Only populated once the ledger has `room_rent` /
  /// `mess_charges` columns (see the SQL recommendations). The old screen
  /// fabricated an 82 % / 18 % split, which is not acceptable on a receipt.
  final num? roomRent;
  final num? messCharges;

  int get amountDuePaise => Money.toPaise(amountDue);
  int get amountPaidPaise => Money.toPaise(amountPaid);
  int? get roomRentPaise => roomRent == null ? null : Money.toPaise(roomRent!);
  int? get messChargesPaise =>
      messCharges == null ? null : Money.toPaise(messCharges!);

  bool get isPaid =>
      status == InvoiceStatus.paid || amountPaidPaise >= amountDuePaise;

  int get outstandingPaise =>
      isPaid ? 0 : math.max(amountDuePaise - amountPaidPaise, 0);

  int get settledPaise => isPaid
      ? math.max(amountPaidPaise, amountDuePaise)
      : math.max(amountPaidPaise, 0);

  int get displayAmountPaise => isPaid ? settledPaise : outstandingPaise;

  /// Balance still owed on this invoice.
  num get outstanding => Money.fromPaise(outstandingPaise);

  /// Money actually received against this invoice (partials included).
  num get settled => Money.fromPaise(settledPaise);

  /// Amount to show on a receipt row: what was paid, or what is still owed.
  num get displayAmount => Money.fromPaise(displayAmountPaise);

  bool get hasBreakdown {
    final room = roomRentPaise;
    final mess = messChargesPaise;
    return room != null &&
        mess != null &&
        room >= 0 &&
        mess >= 0 &&
        room + mess == amountDuePaise;
  }

  bool isOverdueOn(DateTime now) {
    if (isPaid) return false;
    if (status == InvoiceStatus.overdue) return true;
    final due = dueDate;
    return due != null && _daysBetween(now, due) < 0;
  }

  String get receiptNumber {
    // This value is also a PDF filename, so never retain path separators or
    // control characters supplied by a malformed external identifier.
    final compact = id.replaceAll(_nonAlphaNumPattern, '');
    final short = compact.length >= 8 ? compact.substring(0, 8) : compact;
    return 'INV-${short.isEmpty ? 'UNKNOWN' : short.toUpperCase()}';
  }
}

// =============================================================================
// Resident profile
// =============================================================================

@immutable
class ResidentProfile {
  const ResidentProfile({
    required this.name,
    this.roomNo,
    this.bedNo,
    this.depositPaid = false,
    this.securityDeposit,
  });

  factory ResidentProfile.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    final name = json['name']?.toString().trim() ?? '';
    final deposit = json['deposit_paid'];
    return ResidentProfile(
      name: name.isEmpty ? 'Student' : name,
      roomNo: _blankToNull(json['room_no']),
      bedNo: _blankToNull(json['bed_no']),
      depositPaid:
          deposit == true || deposit?.toString().toLowerCase() == 'true',
      securityDeposit: _numOrNull(json['security_deposit']),
    );
  }

  static const ResidentProfile empty = ResidentProfile(name: 'Student');

  static String? _blankToNull(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  final String name;
  final String? roomNo;
  final String? bedNo;
  final bool depositPaid;
  final num? securityDeposit;

  String get roomBedLabel =>
      '${roomNo ?? '-'} / Bed ${bedNo == null ? '-' : normalizedBedNumber(bedNo!)}';
}

// =============================================================================
// Due status
// =============================================================================

enum DueTone { cleared, noDueDate, upcoming, dueToday, overdue }

@immutable
class DueStatus {
  const DueStatus(this.tone, this.label);
  final DueTone tone;
  final String label;
}

// =============================================================================
// Snapshot — everything the screen renders, derived once per fetch
// =============================================================================

@immutable
class PaymentsSnapshot {
  const PaymentsSnapshot._({
    required this.invoices,
    required this.profile,
    required this.totalDue,
    required this.totalPaid,
    required this.paid,
    required this.unpaid,
    required this.oldestUnpaid,
    required this.dueRoomRent,
    required this.dueMessCharges,
  });

  /// Builds a snapshot. [totalDue] / [totalPaid] come from the server RPC when
  /// available; otherwise they are derived with the exact same rules.
  factory PaymentsSnapshot.compute({
    required List<RentInvoice> invoices,
    required ResidentProfile profile,
    num? totalDue,
    num? totalPaid,
  }) {
    final paid = <RentInvoice>[];
    final unpaid = <RentInvoice>[];
    var duePaise = 0;
    var settledPaise = 0;
    for (final inv in invoices) {
      (inv.isPaid ? paid : unpaid).add(inv);
      duePaise += inv.outstandingPaise;
      settledPaise += inv.settledPaise;
    }

    // The *oldest* unpaid invoice drives the overdue badge. The old screen used
    // the newest one, so "September overdue by 28 days" was hidden behind
    // "October due in 3 days".
    RentInvoice? oldest;
    for (final inv in unpaid) {
      if (oldest == null || _isOlder(inv, oldest)) oldest = inv;
    }

    final itemised =
        unpaid.isNotEmpty &&
        unpaid.every((inv) => inv.hasBreakdown && inv.settledPaise == 0);

    final resolvedDuePaise = totalDue == null
        ? duePaise
        : Money.toPaise(_num(totalDue));
    final resolvedPaidPaise = totalPaid == null
        ? settledPaise
        : Money.toPaise(_num(totalPaid));

    return PaymentsSnapshot._(
      invoices: List.unmodifiable(invoices),
      profile: profile,
      totalDue: Money.fromPaise(resolvedDuePaise),
      totalPaid: Money.fromPaise(resolvedPaidPaise),
      paid: List.unmodifiable(paid),
      unpaid: List.unmodifiable(unpaid),
      oldestUnpaid: oldest,
      dueRoomRent: itemised
          ? Money.fromPaise(
              unpaid.fold<int>(0, (sum, inv) => sum + (inv.roomRentPaise ?? 0)),
            )
          : null,
      dueMessCharges: itemised
          ? Money.fromPaise(
              unpaid.fold<int>(
                0,
                (sum, inv) => sum + (inv.messChargesPaise ?? 0),
              ),
            )
          : null,
    );
  }

  /// Parses the `get_my_payment_summary()` RPC response.
  factory PaymentsSnapshot.fromSummaryJson(Map<String, dynamic> json) {
    final rawInvoices = json['invoices'];
    final profile = json['profile'];
    if (rawInvoices is! List ||
        rawInvoices.any((row) => row is! Map || row['amount_due'] == null)) {
      throw const FormatException('Invalid payment summary.');
    }
    if (profile != null && profile is! Map) {
      throw const FormatException('Invalid resident profile.');
    }
    return PaymentsSnapshot.compute(
      invoices: rawInvoices
          .map((m) => RentInvoice.fromJson(Map<String, dynamic>.from(m as Map)))
          .toList(growable: false),
      profile: ResidentProfile.fromJson(
        profile is Map ? Map<String, dynamic>.from(profile) : null,
      ),
      totalDue: _numOrNull(json['total_due']),
      totalPaid: _numOrNull(json['total_paid']),
    );
  }

  static bool _isOlder(RentInvoice a, RentInvoice b) {
    final aDue = a.dueDate;
    final bDue = b.dueDate;
    if (aDue != null && bDue != null) {
      if (!aDue.isAtSameMomentAs(bDue)) return aDue.isBefore(bDue);
    } else if (aDue != null || bDue != null) {
      return aDue != null;
    }
    final aOverdue = a.status == InvoiceStatus.overdue;
    final bOverdue = b.status == InvoiceStatus.overdue;
    if (aOverdue != bOverdue) return aOverdue;
    final aCreated = a.createdAt;
    final bCreated = b.createdAt;
    if (aCreated != null && bCreated != null) {
      if (!aCreated.isAtSameMomentAs(bCreated)) {
        return aCreated.isBefore(bCreated);
      }
      return false;
    }
    return aCreated != null && bCreated == null;
  }

  /// All invoices, newest first.
  final List<RentInvoice> invoices;
  final List<RentInvoice> paid;
  final List<RentInvoice> unpaid;
  final ResidentProfile profile;
  final num totalDue;
  final num totalPaid;
  final RentInvoice? oldestUnpaid;

  /// Non-null only when every unpaid invoice is itemised.
  final num? dueRoomRent;
  final num? dueMessCharges;

  int get totalDuePaise => Money.toPaise(totalDue);

  bool get hasDues => totalDuePaise > 0;

  /// Invoice to open from the hero card's "View Invoice" button.
  RentInvoice? get primaryInvoice =>
      oldestUnpaid ?? (invoices.isEmpty ? null : invoices.first);

  String billingLabel(DateTime now) {
    final oldest = oldestUnpaid;
    if (oldest == null) return PaymentDates.monthYear.format(now);
    final extra = unpaid.length - 1;
    return extra > 0 ? '${oldest.monthYear} +$extra more' : oldest.monthYear;
  }

  DueStatus dueStatus(DateTime now) {
    if (!hasDues) return const DueStatus(DueTone.cleared, 'All Cleared ✨');
    RentInvoice? mostOverdueDated;
    var hasExplicitOverdue = false;
    RentInvoice? earliestDated;
    for (final inv in unpaid) {
      if (inv.status == InvoiceStatus.overdue) hasExplicitOverdue = true;
      final due = inv.dueDate;
      if (due == null) continue;
      if (earliestDated == null || due.isBefore(earliestDated.dueDate!)) {
        earliestDated = inv;
      }
      if (_daysBetween(now, due) < 0 &&
          (mostOverdueDated == null ||
              due.isBefore(mostOverdueDated.dueDate!))) {
        mostOverdueDated = inv;
      }
    }
    if (mostOverdueDated != null) {
      final diff = _daysBetween(now, mostOverdueDated.dueDate!);
      return DueStatus(DueTone.overdue, 'Overdue by ${-diff}d');
    }
    if (hasExplicitOverdue) {
      return const DueStatus(DueTone.overdue, 'Overdue');
    }
    if (earliestDated != null) {
      final due = earliestDated.dueDate!;
      final diff = _daysBetween(now, due);
      if (diff == 0) return const DueStatus(DueTone.dueToday, 'Due Today');
      return DueStatus(
        DueTone.upcoming,
        'Due in ${diff}d (${PaymentDates.dayMonth.format(due)})',
      );
    }
    return const DueStatus(DueTone.noDueDate, 'Payment Pending');
  }
}
