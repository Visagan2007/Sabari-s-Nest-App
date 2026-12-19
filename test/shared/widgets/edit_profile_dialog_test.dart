import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/auth/input_validation.dart' as auth_validation;
import 'package:hostel_admin/shared/utils/input_validation.dart';
import 'package:hostel_admin/shared/widgets/edit_profile_dialog.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('shared input validators validate emails and phone numbers cleanly', () {
    expect(isValidEmailAddress('resident@hostel.edu'), isTrue);
    expect(isValidEmailAddress('not-an-email'), isFalse);
    expect(isValidMobileNumber('9876543210'), isTrue);
    expect(isValidMobileNumber('12345'), isFalse);
    expect(
      identical(auth_validation.isValidEmailAddress, isValidEmailAddress),
      isTrue,
    );
    expect(
      identical(auth_validation.isValidMobileNumber, isValidMobileNumber),
      isTrue,
    );
  });

  testWidgets(
    'showEditProfileDialog validates resident fields and returns trimmed values',
    (tester) async {
      EditProfileResult? result;
      var dismissed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEditProfileDialog(
                    context,
                    initialName: 'Ananya',
                    initialPhone: '9876543210',
                    initialInstitution: 'NIT Trichy',
                    initialGuardianName: 'Suresh',
                    initialGuardianPhone: '9123456789',
                    includeResidentFields: true,
                  );
                  dismissed = true;
                },
                child: const Text('Open Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Campus / Workplace'), findsOneWidget);
      expect(find.text('Guardian Name'), findsOneWidget);
      expect(find.text('Guardian Mobile'), findsOneWidget);

      // Clear name & enter bad phone -> blocked with validation text.
      await tester.enterText(find.byType(TextFormField).at(0), '   ');
      await tester.enterText(find.byType(TextFormField).at(1), '123');
      await tester.enterText(find.byType(TextFormField).at(4), '99');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(dismissed, isFalse);
      expect(find.textContaining('name'), findsWidgets);
      expect(find.textContaining('valid'), findsWidgets);

      // Fix fields and save.
      await tester.enterText(find.byType(TextFormField).at(0), '  Ananya R  ');
      await tester.enterText(find.byType(TextFormField).at(1), ' 9876500000 ');
      await tester.enterText(
        find.byType(TextFormField).at(2),
        ' CEG Anna Univ ',
      );
      await tester.enterText(find.byType(TextFormField).at(3), ' Suresh K ');
      await tester.enterText(find.byType(TextFormField).at(4), ' 9123450000 ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(dismissed, isTrue);
      expect(result, isNotNull);
      expect(result!.name, 'Ananya R');
      expect(result!.phone, '9876500000');
      expect(result!.institution, 'CEG Anna Univ');
      expect(result!.guardianName, 'Suresh K');
      expect(result!.guardianPhone, '9123450000');
    },
  );

  testWidgets(
    'showEditProfileDialog hides resident-only fields for staff accounts and handles cancel',
    (tester) async {
      EditProfileResult? result = const EditProfileResult(
        name: 'sentinel',
        phone: '9999999999',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEditProfileDialog(
                    context,
                    initialName: 'Warden Rao',
                    initialPhone: '9876543210',
                    includeResidentFields: false,
                  );
                },
                child: const Text('Open Staff Edit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Staff Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Campus / Workplace'), findsNothing);
      expect(find.text('Guardian Name'), findsNothing);
      expect(find.text('Guardian Mobile'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    },
  );
}
