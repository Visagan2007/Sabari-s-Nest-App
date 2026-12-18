final _nonDigits = RegExp(r'[^0-9]');
final _leadingZeros = RegExp(r'^0+(?=\d)');
const _firstLegacyLetter = 0x41; // A
const _lastLegacyLetter = 0x5A; // Z

/// Converts a single legacy letter (A–Z) to its one-based bed number.
String? legacyBedNumber(String identifier) {
  final letter = identifier.trim().toUpperCase();
  if (letter.length != 1) return null;
  final code = letter.codeUnitAt(0);
  if (code < _firstLegacyLetter || code > _lastLegacyLetter) return null;
  return (code - _firstLegacyLetter + 1).toString();
}

/// Extracts the numeric alias from labels such as "Bed 01".
String? bedNumberDigits(String identifier) {
  final digits = identifier.replaceAll(_nonDigits, '');
  if (digits.isEmpty) return null;
  return digits.replaceFirst(_leadingZeros, '');
}

/// Normalizes recognized identifiers and keeps other labels as stored.
String normalizedBedNumber(String identifier) {
  final trimmed = identifier.trim();
  return legacyBedNumber(trimmed) ?? bedNumberDigits(trimmed) ?? trimmed;
}
