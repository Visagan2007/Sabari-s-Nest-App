final _nonDigitCharsPattern = RegExp(r'[^0-9]');
final _nonDialCharsPattern = RegExp(r'[^\d+]');

/// Extracts ASCII digits from [phone].
String extractPhoneDigits(String phone) =>
    phone.replaceAll(_nonDigitCharsPattern, '');

/// Strips non-dialable characters from [phone] and returns `null` when no digits remain.
String? sanitizeDialPhone(String? phone) {
  if (phone == null) return null;
  final clean = phone.replaceAll(_nonDialCharsPattern, '');
  if (extractPhoneDigits(clean).isEmpty) return null;
  return clean;
}

/// Formats [phone] for `tel:` links, preserving only a leading `+` and digits.
String formatDialPhone(String phone) {
  final trimmed = phone.trim();
  final digits = extractPhoneDigits(trimmed);
  if (digits.isEmpty) return '';
  return trimmed.startsWith('+') ? '+$digits' : digits;
}
