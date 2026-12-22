import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/utils/phone_utils.dart';

void main() {
  group('phone_utils', () {
    test('extractPhoneDigits keeps only ASCII digits', () {
      expect(extractPhoneDigits(''), '');
      expect(extractPhoneDigits('---'), '');
      expect(extractPhoneDigits('+91 98765-43210'), '919876543210');
      expect(extractPhoneDigits('(044) 2626 1234'), '04426261234');
    });

    test('sanitizeDialPhone strips formatting and rejects digitless input', () {
      expect(sanitizeDialPhone(null), isNull);
      expect(sanitizeDialPhone(''), isNull);
      expect(sanitizeDialPhone('   '), isNull);
      expect(sanitizeDialPhone('---'), isNull);
      expect(sanitizeDialPhone('+++'), isNull);
      expect(sanitizeDialPhone(' +91 98765-43210 '), '+919876543210');
      expect(sanitizeDialPhone('98765 43210'), '9876543210');
    });

    test(
      'formatDialPhone preserves leading + only and returns empty when invalid',
      () {
        expect(formatDialPhone('---'), '');
        expect(formatDialPhone('N/A'), '');
        expect(formatDialPhone(' +91 98765-43210 '), '+919876543210');
        expect(formatDialPhone('98765 43210'), '9876543210');
      },
    );
  });
}
