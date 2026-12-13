import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';

void main() {
  test('staff roles are explicit and normalized', () {
    expect(isStaffRole(' WARDEN '), isTrue);
    expect(isStaffRole('professional'), isFalse);
    expect(isStaffRole(null), isFalse);
  });
}
