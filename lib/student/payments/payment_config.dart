/// Hostel collection-account details — single source of truth for UPI deep
/// links, the bank-transfer card, the parent share note and PDF receipts.
///
/// OWNER RELEASE SIGN-OFF REQUIRED: Every placeholder banking / VPA value
/// below must be explicitly verified against the hostel's live collection
/// account before shipping to production (Decision A3).
abstract final class HostelPaymentConfig {
  static final RegExp _whitespacePattern = RegExp(r'\s+');

  /// Display hostel name on receipts and payment notes.
  static const String hostelName = "Sabari's Nest";

  /// Placeholder legal payee name — requires owner release sign-off.
  static const String payeeName = "Sabari's Nest Hostels Pvt Ltd";

  /// Placeholder collection VPA — requires owner release sign-off.
  static const String upiId = 'sabarinest@hdfcbank';

  /// Placeholder bank IFSC — requires owner release sign-off.
  static const String ifsc = 'HDFC0001234';

  /// Placeholder bank branch description — requires owner release sign-off.
  static const String bankBranch = 'HDFC Bank, Anna Nagar, Chennai';

  /// UPI merchant category code (`mc`). Set this once the VPA is a registered
  /// merchant/business account (requires owner release sign-off) — several UPI
  /// apps decline intent payments to plain personal VPAs, and `tr`
  /// (transaction ref) is only sent with `mc`.
  static const String? merchantCode = null;

  /// Per-room virtual account number, or null before a room is allotted
  /// (the old screen silently fell back to room "204").
  static String? virtualAccountFor(String? roomNo) {
    final compact = roomNo?.trim().replaceAll(_whitespacePattern, '');
    if (compact == null || compact.isEmpty) return null;
    return 'NEST${compact}A9840';
  }
}
