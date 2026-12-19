import 'package:material_ui/material_ui.dart';

import '../utils/input_validation.dart';

@immutable
class EditProfileResult {
  const EditProfileResult({
    required this.name,
    required this.phone,
    this.institution,
    this.guardianName,
    this.guardianPhone,
  });

  final String name;
  final String phone;
  final String? institution;
  final String? guardianName;
  final String? guardianPhone;
}

String? _trimToNull(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Opens a validated dialog allowing residents or staff to edit their permitted
/// self-service profile contact fields.
Future<EditProfileResult?> showEditProfileDialog(
  BuildContext context, {
  required String initialName,
  required String initialPhone,
  String? initialInstitution,
  String? initialGuardianName,
  String? initialGuardianPhone,
  required bool includeResidentFields,
}) {
  return showDialog<EditProfileResult>(
    context: context,
    builder: (_) => _EditProfileDialog(
      initialName: initialName,
      initialPhone: initialPhone,
      initialInstitution: initialInstitution,
      initialGuardianName: initialGuardianName,
      initialGuardianPhone: initialGuardianPhone,
      includeResidentFields: includeResidentFields,
    ),
  );
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({
    required this.initialName,
    required this.initialPhone,
    this.initialInstitution,
    this.initialGuardianName,
    this.initialGuardianPhone,
    required this.includeResidentFields,
  });

  final String initialName;
  final String initialPhone;
  final String? initialInstitution;
  final String? initialGuardianName;
  final String? initialGuardianPhone;
  final bool includeResidentFields;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _institutionCtrl;
  late final TextEditingController _guardianNameCtrl;
  late final TextEditingController _guardianPhoneCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
    _institutionCtrl = TextEditingController(
      text: widget.initialInstitution ?? '',
    );
    _guardianNameCtrl = TextEditingController(
      text: widget.initialGuardianName ?? '',
    );
    _guardianPhoneCtrl = TextEditingController(
      text: widget.initialGuardianPhone ?? '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _institutionCtrl.dispose();
    _guardianNameCtrl.dispose();
    _guardianPhoneCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      EditProfileResult(
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        institution: widget.includeResidentFields
            ? _trimToNull(_institutionCtrl.text)
            : null,
        guardianName: widget.includeResidentFields
            ? _trimToNull(_guardianNameCtrl.text)
            : null,
        guardianPhone: widget.includeResidentFields
            ? _trimToNull(_guardianPhoneCtrl.text)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Profile'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if ((value?.trim() ?? '').isEmpty) {
                      return 'Please enter your name.';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  textInputAction: widget.includeResidentFields
                      ? TextInputAction.next
                      : TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Registered Mobile',
                    hintText: '10-digit mobile number',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    if (!isValidMobileNumber(value ?? '')) {
                      return 'Enter a valid 10-digit mobile number.';
                    }
                    return null;
                  },
                ),
                if (widget.includeResidentFields) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _institutionCtrl,
                    textInputAction: TextInputAction.next,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Campus / Workplace',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _guardianNameCtrl,
                    textInputAction: TextInputAction.next,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Guardian Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _guardianPhoneCtrl,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: 'Guardian Mobile',
                      hintText: 'Optional 10-digit mobile number',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final trimmed = value?.trim() ?? '';
                      if (trimmed.isEmpty) return null;
                      if (!isValidMobileNumber(trimmed)) {
                        return 'Enter a valid 10-digit guardian mobile number.';
                      }
                      return null;
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
