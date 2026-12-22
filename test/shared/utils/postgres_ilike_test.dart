import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/shared/utils/postgres_ilike.dart';

void main() {
  group('escapePostgresIlike', () {
    test('leaves ordinary room numbers untouched', () {
      expect(escapePostgresIlike('F1'), 'F1');
      expect(escapePostgresIlike('Room-204'), 'Room-204');
      expect(escapePostgresIlike(''), '');
    });

    test('escapes backslashes, percent signs, and underscores', () {
      expect(escapePostgresIlike(r'a\b'), r'a\\b');
      expect(escapePostgresIlike('100%'), r'100\%');
      expect(escapePostgresIlike('F_1'), r'F\_1');
      expect(escapePostgresIlike(r'100%_A\B'), r'100\%\_A\\B');
    });
  });
}
