final _emailAddressPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _mobileNumberPattern = RegExp(r'^\d{10}$');

/// Checks an email address before sending a request to the auth service.
bool isValidEmailAddress(String value) {
  final email = value.trim();
  return email.length <= 254 && _emailAddressPattern.hasMatch(email);
}

/// Phone fields use the app's existing ten-digit Indian mobile format.
bool isValidMobileNumber(String value) =>
    _mobileNumberPattern.hasMatch(value.trim());
