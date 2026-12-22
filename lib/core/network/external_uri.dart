final RegExp _controlOrSpacePattern = RegExp(r'[\x00-\x20\x7f]');

/// Accepts absolute HTTPS URLs without embedded credentials or control bytes.
/// Backend and deep-link strings are external input, even after login.
Uri? parseHttpsUri(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  final text = value.trim();
  if (_controlOrSpacePattern.hasMatch(text)) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}
