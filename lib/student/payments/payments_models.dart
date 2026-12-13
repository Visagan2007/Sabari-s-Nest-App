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

  static String format(num value) =>
      (value % 1 == 0 ? _whole : _paise).format(value);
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
  return value;
}

/// Parses Postgres `date` / `timestamptz` strings. `timestamptz` arrives in
/// UTC, so convert to local time — otherwise receipts issued late evening IST
/// show the previous day.
DateTime? _date(Object? v) => v == null
    ? null
    : (v.toString().length == 10
          ? DateTime.tryParse('${v}T00:00:00Z')
          : TimeService.parseIst(v));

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

  bool get isPaid => status == InvoiceStatus.paid || amountPaid >= amountDue;

  /// Balance still owed on this invoice.
  num get outstanding => isPaid ? 0 : math.max<num>(amountDue - amountPaid, 0);

  /// Money actually received against this invoice (partials included).
  num get settled => isPaid
      ? math.max<num>(amountPaid, amountDue)
      : math.max<num>(amountPaid, 0);

  /// Amount to show on a receipt row: what was paid, or what is still owed.
  num get displayAmount => isPaid ? settled : outstanding;

  bool get hasBreakdown =>
      roomRent != null &&
      messCharges != null &&
      roomRent! >= 0 &&
      messCharges! >= 0 &&
      (roomRent! + messCharges! - amountDue).abs() < 0.005;

  bool isOverdueOn(DateTime now) {
    if (isPaid) return false;
    if (status == InvoiceStatus.overdue) return true;
    final due = dueDate;
    return due != null && _daysBetween(now, due) < 0;
  }

  String get receiptNumber {
    // This value is also a PDF filename, so never retain path separators or
    // control characters supplied by a malformed external identifier.
    final compact = id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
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
    num due = 0;
    num settled = 0;
    for (final inv in invoices) {
      (inv.isPaid ? paid : unpaid).add(inv);
      due += inv.outstanding;
      settled += inv.settled;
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
        unpaid.every((inv) => inv.hasBreakdown && inv.settled == 0);

    return PaymentsSnapshot._(
      invoices: List.unmodifiable(invoices),
      profile: profile,
      totalDue: _num(totalDue ?? due),
      totalPaid: _num(totalPaid ?? settled),
      paid: List.unmodifiable(paid),
      unpaid: List.unmodifiable(unpaid),
      oldestUnpaid: oldest,
      dueRoomRent: itemised
          ? unpaid.fold<num>(0, (sum, inv) => sum + (inv.roomRent ?? 0))
          : null,
      dueMessCharges: itemised
          ? unpaid.fold<num>(0, (sum, inv) => sum + (inv.messCharges ?? 0))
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
    final ad = a.dueDate ?? a.createdAt;
    final bd = b.dueDate ?? b.createdAt;
    if (ad == null) return false;
    if (bd == null) return true;
    return ad.isBefore(bd);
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

  bool get hasDues => totalDue > 0;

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
    final invoice = oldestUnpaid;
    final due = invoice?.dueDate;
    if (due == null) {
      if (invoice?.status == InvoiceStatus.overdue) {
        return const DueStatus(DueTone.overdue, 'Overdue');
      }
      return const DueStatus(DueTone.noDueDate, 'Payment Pending');
    }
    final diff = _daysBetween(now, due);
    if (diff < 0) return DueStatus(DueTone.overdue, 'Overdue by ${-diff}d');
    if (invoice?.status == InvoiceStatus.overdue) {
      return const DueStatus(DueTone.overdue, 'Overdue');
    }
    if (diff == 0) return const DueStatus(DueTone.dueToday, 'Due Today');
    return DueStatus(
      DueTone.upcoming,
      'Due in ${diff}d (${PaymentDates.dayMonth.format(due)})',
    );
  }
}
