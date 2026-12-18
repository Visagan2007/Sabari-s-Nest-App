import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';

void main() {
  test('staff roles are explicit and normalized', () {
    expect(isStaffRole('admin'), isTrue);
    expect(isStaffRole('staff'), isTrue);
    expect(isStaffRole('warden'), isTrue);
    expect(isStaffRole(' WARDEN '), isTrue);
    expect(isStaffRole('ADMIN'), isTrue);
    expect(isStaffRole(' Staff '), isTrue);
    expect(isStaffRole('student'), isFalse);
    expect(isStaffRole('professional'), isFalse);
    expect(isStaffRole(''), isFalse);
    expect(isStaffRole('   '), isFalse);
    expect(isStaffRole(123), isFalse);
    expect(isStaffRole(null), isFalse);
  });
}
