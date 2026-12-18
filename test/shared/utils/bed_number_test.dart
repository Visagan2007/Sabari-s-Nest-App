import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/utils/bed_number.dart';

void main() {
  group('bed_number normalization', () {
    test('legacyBedNumber maps single letters A-Z and trims whitespace', () {
      expect(legacyBedNumber('A'), '1');
      expect(legacyBedNumber('a'), '1');
      expect(legacyBedNumber(' b '), '2');
      expect(legacyBedNumber('Z'), '26');
      expect(legacyBedNumber('AA'), isNull);
      expect(legacyBedNumber('1'), isNull);
      expect(legacyBedNumber(''), isNull);
    });

    test('bedNumberDigits extracts digits and normalizes leading zeros', () {
      expect(bedNumberDigits('Bed 01'), '1');
      expect(bedNumberDigits('01'), '1');
      expect(bedNumberDigits('007'), '7');
      expect(bedNumberDigits('Bed 12'), '12');
      expect(bedNumberDigits('0'), '0');
      expect(bedNumberDigits('000'), '0');
      expect(bedNumberDigits('A'), isNull);
      expect(bedNumberDigits('Upper'), isNull);
    });

    test(
      'normalizedBedNumber normalizes legacy letters and padded numbers',
      () {
        expect(normalizedBedNumber('A'), '1');
        expect(normalizedBedNumber(' c '), '3');
        expect(normalizedBedNumber('Bed 01'), '1');
        expect(normalizedBedNumber('01'), '1');
        expect(normalizedBedNumber('Upper'), 'Upper');
      },
    );
  });
}
