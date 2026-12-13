import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import 'input_validation.dart';
import '../core/state/load_state.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'auth_fluid_background.dart';

/// Shows field-specific feedback after leaving a field or attempting submit.
/// The input remains mounted so editing, autofill and selection are preserved.
class _SignupFieldValidation extends StatefulWidget {
  const _SignupFieldValidation({
    required this.controller,
    required this.validate,
    required this.showErrors,
    required this.child,
  });

  final TextEditingController controller;
  final String? Function(String) validate;
  final bool showErrors;
  final Widget child;

  @override
  State<_SignupFieldValidation> createState() => _SignupFieldValidationState();
}

class _SignupFieldValidationState extends State<_SignupFieldValidation> {
  bool _visited = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused && !_visited) setState(() => _visited = true);
    },
    child: ListenableBuilder(
      listenable: widget.controller,
      builder: (context, child) {
        final error = _visited || widget.showErrors
            ? widget.validate(widget.controller.text)
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            child!,
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: widget.child,
    ),
  );
}

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  bool isStudent = true;
  bool isRulesAccepted = true;
  bool isLoading = false;
  final _submitState = LoadStateController();
  String? _successMessage;
  bool _showValidation = false;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _institutionController = TextEditingController();
  final _guardianNameController = TextEditingController();
  final _guardianPhoneController = TextEditingController();

  final _supabase = Supabase.instance.client;

  late final _progressChanges = Listenable.merge([
    _nameController,
    _phoneController,
    _emailController,
    _passwordController,
  ]);

  int get _completedRequiredFields => [
    _nameController.text.trim().isNotEmpty,
    isValidMobileNumber(_phoneController.text.trim()),
    isValidEmailAddress(_emailController.text.trim()),
    _passwordController.text.length >= 6,
  ].where((complete) => complete).length;

  Widget _validatedField({
    required TextEditingController controller,
    required String? Function(String) validate,
    required Widget child,
  }) => _SignupFieldValidation(
    controller: controller,
    validate: validate,
    showErrors: _showValidation,
    child: child,
  );

  @override
  void dispose() {
    _submitState.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    _institutionController.dispose();
    _guardianNameController.dispose();
    _guardianPhoneController.dispose();
    super.dispose();
  }

  Future<void> _handleSignUp() async {
    if (isLoading || _successMessage != null) return;
    setState(() => _showValidation = true);
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    final guardianName = _guardianNameController.text.trim();
    final guardianPhone = _guardianPhoneController.text.trim();

    if (email.isEmpty || password.isEmpty || name.isEmpty || phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please fill all required personal fields.'),
        ),
      );
      return;
    }

    if (!isValidEmailAddress(email)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid email address.')),
      );
      return;
    }

    if (password.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Use at least 6 characters for your password.'),
        ),
      );
      return;
    }

    if (!isValidMobileNumber(phone)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid 10-digit phone number.'),
        ),
      );
      return;
    }

    if (guardianPhone.isNotEmpty && !isValidMobileNumber(guardianPhone)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid 10-digit guardian phone number.'),
        ),
      );
      return;
    }

    if (!isRulesAccepted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the resident guidelines to proceed.'),
        ),
      );
      return;
    }

    if (isLoading) return;
    FocusScope.of(context).unfocus();

    setState(() {
      isLoading = true;
      _successMessage = null;
    });
    _submitState.begin();

    try {
      final response = await _supabase.auth
          .signUp(
            email: email,
            password: password,
            data: {
              'name': name,
              'phone': phone,
              'role': isStudent ? 'student' : 'professional',
              'institution': _institutionController.text.trim(),
              'guardian_name': guardianName,
              'guardian_phone': guardianPhone,
              'is_approved': false,
            },
          )
          .timeout(const Duration(seconds: 15));

      if (!mounted || !context.mounted) return;
      _submitState.succeed();

      setState(() {
        isLoading = false;
        _successMessage = response.session != null
            ? 'Account created successfully.'
            : 'Account created. Check your email for the verification link.';
      });

      if (response.session != null) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }

      if (context.mounted) {
        await showMotionDialog<void>(
          context: context,
          builder: (dialogCtx) => AlertDialog(
            scrollable: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: AppColors.brand100,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.mark_email_read_rounded,
                    color: AppColors.brand700,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Text('Verify your email')),
              ],
            ),
            content: const Text(
              'We just sent a confirmation link to your email. You MUST click that link to confirm your account before you can log in!',
            ),
            actions: [
              MotionPress(
                child: TextButton(
                  onPressed: () {
                    Navigator.pop(dialogCtx); // Close dialog
                    if (context.mounted) {
                      Navigator.pop(context); // Go back to login
                    }
                  },
                  child: const Text(
                    'OK, I will check my email',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.brand700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) _submitState.fail(e);
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF141716) : AppColors.surface50,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: MotionPress(
          child: Container(
            margin: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (isDark ? const Color(0xFF222927) : Colors.white)
                  .withValues(alpha: 0.8),
              shape: BoxShape.circle,
              border: Border.all(
                color: (isDark ? Colors.white24 : Colors.black12),
              ),
            ),
            child: IconButton(
              icon: Icon(
                Icons.arrow_back_rounded,
                color: isDark ? Colors.white : AppColors.ink900,
                size: 20,
              ),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ),
        title: Text(
          "Sabari's Nest",
          style: TextStyle(
            color: isDark ? Colors.white : AppColors.brand700,
            fontWeight: FontWeight.bold,
            fontSize: 17,
          ),
        ),
        centerTitle: true,
      ),
      body: FluidBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(
                horizontal: 20.0,
                vertical: 12.0,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header Banner
                    MotionEntrance(
                      index: 0,
                      child: FluidGlassCard(
                        padding: const EdgeInsets.all(16),
                        borderRadius: 20,
                        elevation: 8,
                        child: Row(
                          children: [
                            HeroMode(
                              enabled: !AppMotion.reducedOf(context),
                              child: Hero(
                                tag: 'auth-brand-logo',
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: Image.asset(
                                    'assets/images/logo.png',
                                    frameBuilder: MotionImage.frameBuilder,
                                    width: 46,
                                    height: 46,
                                    fit: BoxFit.cover,
                                    semanticLabel: "Sabari's Nest logo",
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          'Join the Nest Family',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16,
                                            color: isDark
                                                ? Colors.white
                                                : AppColors.ink900,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.pink100,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: const Text(
                                          'New Joy',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: AppColors.statusDanger,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Create your resident profile & room pass',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white60
                                          : AppColors.ink500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    ListenableBuilder(
                      listenable: _progressChanges,
                      builder: (context, _) {
                        final completed = _completedRequiredFields;
                        return Semantics(
                          label:
                              'Resident details, $completed of 4 required fields complete',
                          child: FluidGlassCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Resident details · $completed of 4 ready',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white
                                        : AppColors.ink900,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TweenAnimationBuilder<double>(
                                  tween: Tween(end: completed / 4),
                                  duration: AppMotion.durationOf(
                                    context,
                                    AppMotion.standard,
                                  ),
                                  builder: (context, value, _) =>
                                      LinearProgressIndicator(
                                        value: value,
                                        minHeight: 5,
                                        borderRadius: BorderRadius.circular(8),
                                        color: AppColors.brand700,
                                      ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Add your details, then review the emergency contact and resident guidelines.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? Colors.white70
                                        : AppColors.ink500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    // Main Form Card
                    MotionEntrance(
                      index: 1,
                      child: FluidGlassCard(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'I am joining as a',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? const Color(0xFFCAD4D0)
                                    : AppColors.ink700,
                              ),
                            ),
                            const SizedBox(height: 10),

                            // Role Switcher
                            FluidRoleToggle(
                              isFirstSelected: isStudent,
                              firstLabel: 'Student',
                              firstIcon: Icons.school_rounded,
                              secondLabel: 'Professional',
                              secondIcon: Icons.business_center_rounded,
                              enabled: !isLoading,
                              onChanged: (selected) {
                                setState(() => isStudent = selected);
                              },
                            ),

                            const SizedBox(height: 22),

                            // Form Fields
                            _validatedField(
                              controller: _nameController,
                              validate: (value) => value.trim().isEmpty
                                  ? 'Enter your full name.'
                                  : null,
                              child: FluidTextField(
                                label: 'Full Legal Name',
                                hint: 'Enter your legal full name',
                                icon: Icons.person_rounded,
                                controller: _nameController,
                                enabled: !isLoading,
                                autofillHints: const [AutofillHints.name],
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Phone Field with +91 indicator
                            _validatedField(
                              controller: _phoneController,
                              validate: (value) =>
                                  isValidMobileNumber(value.trim())
                                  ? null
                                  : 'Enter a valid 10-digit phone number.',
                              child: FluidTextField(
                                label: 'Mobile Phone Number',
                                hint: '10-digit mobile number',
                                icon: Icons.phone_iphone_rounded,
                                controller: _phoneController,
                                enabled: !isLoading,
                                keyboardType: TextInputType.phone,
                                autofillHints: const [
                                  AutofillHints.telephoneNumberNational,
                                ],
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(10),
                                ],
                                prefixWidget: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF2A3430)
                                        : AppColors.surface100,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '+91',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white
                                          : AppColors.brand700,
                                    ),
                                  ),
                                ),
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(height: 16),

                            _validatedField(
                              controller: _emailController,
                              validate: (value) =>
                                  isValidEmailAddress(value.trim())
                                  ? null
                                  : 'Enter a valid email address.',
                              child: FluidTextField(
                                label: 'Email Address',
                                hint: 'name@example.com',
                                icon: Icons.alternate_email_rounded,
                                controller: _emailController,
                                enabled: !isLoading,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [AutofillHints.email],
                                autocorrect: false,
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(height: 16),

                            _validatedField(
                              controller: _passwordController,
                              validate: (value) => value.length >= 6
                                  ? null
                                  : 'Use at least 6 characters.',
                              child: FluidTextField(
                                label: 'Create Password',
                                hint: 'Minimum 6 characters',
                                icon: Icons.lock_outline_rounded,
                                controller: _passwordController,
                                isPassword: true,
                                enabled: !isLoading,
                                autofillHints: const [
                                  AutofillHints.newPassword,
                                ],
                                autocorrect: false,
                                enableSuggestions: false,
                                textInputAction: TextInputAction.next,
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Dynamic Institution / Workplace Field
                            FluidTextField(
                              label: isStudent
                                  ? 'College / University Name'
                                  : 'Company / Workplace Name',
                              hint: isStudent
                                  ? 'Your college or campus name'
                                  : 'Your company or workplace name',
                              icon: isStudent
                                  ? Icons.account_balance_rounded
                                  : Icons.apartment_rounded,
                              controller: _institutionController,
                              enabled: !isLoading,
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 26),

                            // Guardian Section Header
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: AppColors.brand100,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(
                                    Icons.family_restroom_rounded,
                                    color: AppColors.brand700,
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Emergency Contact (optional)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: isDark
                                          ? Colors.white
                                          : AppColors.ink900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            FluidTextField(
                              label: 'Parent / Guardian Name',
                              hint: 'Full guardian name',
                              icon: Icons.person_outline_rounded,
                              controller: _guardianNameController,
                              enabled: !isLoading,
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 16),

                            _validatedField(
                              controller: _guardianPhoneController,
                              validate: (value) =>
                                  value.trim().isEmpty ||
                                      isValidMobileNumber(value.trim())
                                  ? null
                                  : 'Enter a valid 10-digit guardian phone number.',
                              child: FluidTextField(
                                label: 'Guardian Contact Number',
                                hint: '10-digit emergency number',
                                icon: Icons.phone_enabled_rounded,
                                controller: _guardianPhoneController,
                                enabled: !isLoading,
                                keyboardType: TextInputType.phone,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(10),
                                ],
                                textInputAction: TextInputAction.done,
                              ),
                            ),
                            const SizedBox(height: 22),

                            // Rules & Curfew Acceptance Tile
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF222927)
                                    : AppColors.surface100.withValues(
                                        alpha: 0.6,
                                      ),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isRulesAccepted
                                      ? AppColors.brand700.withValues(
                                          alpha: 0.3,
                                        )
                                      : Colors.transparent,
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Checkbox(
                                    value: isRulesAccepted,
                                    onChanged: isLoading
                                        ? null
                                        : (val) {
                                            setState(
                                              () => isRulesAccepted =
                                                  val ?? false,
                                            );
                                          },
                                    activeColor: AppColors.brand700,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 8.0),
                                      child: Text(
                                        "I accept Sabari Nest's resident guidelines, strict 9:30 PM curfew check-in, and biometric safety protocol.",
                                        style: TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
                                          color: isDark
                                              ? Colors.white70
                                              : AppColors.ink700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 22),

                            // Status / Error Messages
                            ListenableBuilder(
                              listenable: _submitState,
                              builder: (context, child) => Column(
                                children: [
                                  if (_submitState.error != null) ...[
                                    AppFailureView(
                                      error: _submitState.error!,
                                      fallback: 'Could not complete this request. Please try again.',
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  if (isLoading) ...[
                                    Text(
                                      _submitState.isSlow
                                          ? 'Creating account... This is taking a bit longer.'
                                          : 'Creating your resident account...',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.brand700,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                  if (_successMessage != null) ...[
                                    Text(
                                      _successMessage!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.brand700,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                  ],
                                ],
                              ),
                            ),

                            // Submit Button
                            FluidSubmitButton(
                              label: 'Continue to Digital Key',
                              icon: Icons.arrow_forward_rounded,
                              isLoading: isLoading,
                              onPressed:
                                  (!isRulesAccepted ||
                                      isLoading ||
                                      _successMessage != null)
                                  ? null
                                  : _handleSignUp,
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Women's Safety Badge
                    MotionEntrance(
                      index: 2,
                      child: FluidGlassCard(
                        padding: const EdgeInsets.all(16),
                        borderRadius: 18,
                        elevation: 6,
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: const BoxDecoration(
                                color: AppColors.pink100,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.shield_rounded,
                                color: AppColors.statusDanger,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "Women's Safety First",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                      color: isDark
                                          ? Colors.white
                                          : AppColors.ink900,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    "24/7 CCTV surveillance, biometric gate locks & female wardens on every floor.",
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: isDark
                                          ? Colors.white60
                                          : AppColors.ink700,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
