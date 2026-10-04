/// Hostel collection-account details — single source of truth for UPI deep
/// links, the bank-transfer card, the parent share note and PDF receipts.
///
/// TODO(owner): verify every value below against the hostel's live account.
/// These were hard-coded in several places in the old screen.
abstract final class HostelPaymentConfig {
  static const String hostelName = "Sabari's Nest";
  static const String payeeName = "Sabari's Nest Hostels Pvt Ltd";
  static const String upiId = 'sabarinest@hdfcbank';
  static const String ifsc = 'HDFC0001234';
  static const String bankBranch = 'HDFC Bank, Anna Nagar, Chennai';

  /// UPI merchant category code (`mc`). Set this once the VPA is a registered
  /// merchant/business account — several UPI apps decline intent payments to
  /// plain personal VPAs, and `tr` (transaction ref) is only sent with `mc`.
  static const String? merchantCode = null;

  /// Per-room virtual account number, or null before a room is allotted
  /// (the old screen silently fell back to room "204").
  static String? virtualAccountFor(String? roomNo) =>
      roomNo == null ? null : 'NEST${roomNo}A9840';
}
