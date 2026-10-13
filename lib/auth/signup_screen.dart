import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../main.dart'; // To access AppColors
import '../shared/bouncing_button.dart';
import 'input_validation.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';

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

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _institutionController = TextEditingController();
  final _guardianNameController = TextEditingController();
  final _guardianPhoneController = TextEditingController();

  final _supabase = Supabase.instance.client;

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

  @override
  Widget build(BuildContext context) {
    final buttonHeight = (MediaQuery.textScalerOf(context).scale(16) * 2.4 + 8)
        .clamp(52.0, double.infinity);
    return Scaffold(
      backgroundColor: AppColors.surface50,
      appBar: AppBar(
        backgroundColor: AppColors.surface50,
        elevation: 0,
        leading: MotionPress(
          child: IconButton(
            icon: Icon(Icons.arrow_back, color: AppColors.ink900),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        title: Text(
          "Sabari's Nest",
          style: TextStyle(
            color: AppColors.brand700,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              MotionEntrance(
                index: 0,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface0,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.02),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      HeroMode(
                        enabled: !AppMotion.reducedOf(context),
                        child: Hero(
                          tag: 'auth-brand-logo',
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Image.asset(
                              'assets/images/logo.png',
                              frameBuilder: MotionImage.frameBuilder,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              semanticLabel: "Sabari's Nest logo",
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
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
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: AppColors.ink900,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.pink100,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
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
                            const SizedBox(height: 2),
                            Text(
                              'Create your resident profile',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.ink500,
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

              // Form
              MotionEntrance(
                index: 1,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface0,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.02),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'I am joining as a',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.ink700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppColors.surface100,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: BouncingButton(
                                onTap: isLoading
                                    ? null
                                    : () => setState(() => isStudent = true),
                                child: Container(
                                  padding: EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: isStudent
                                        ? AppColors.brand700
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    boxShadow: isStudent
                                        ? [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.1,
                                              ),
                                              blurRadius: 4,
                                              offset: const Offset(0, 2),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Student',
                                      style: TextStyle(
                                        color: isStudent
                                            ? Colors.white
                                            : AppColors.ink700,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: BouncingButton(
                                onTap: isLoading
                                    ? null
                                    : () => setState(() => isStudent = false),
                                child: Container(
                                  padding: EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: !isStudent
                                        ? AppColors.brand700
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    boxShadow: !isStudent
                                        ? [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.1,
                                              ),
                                              blurRadius: 4,
                                              offset: const Offset(0, 2),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Professional',
                                      style: TextStyle(
                                        color: !isStudent
                                            ? Colors.white
                                            : AppColors.ink700,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      _buildTextField(
                        'Full Legal Name',
                        Icons.person,
                        'Enter your full name',
                        _nameController,
                      ),
                      const SizedBox(height: 16),
                      _buildPhoneField(),
                      const SizedBox(height: 16),
                      _buildTextField(
                        'Email Address',
                        Icons.mail,
                        'name@example.com',
                        _emailController,
                      ),
                      const SizedBox(height: 16),
                      _buildTextField(
                        'Create Password',
                        Icons.lock,
                        'Minimum 6 characters',
                        _passwordController,
                        isPassword: true,
                      ),
                      const SizedBox(height: 16),
                      _buildTextField(
                        isStudent
                            ? 'College / University Name'
                            : 'Company / Workplace Name',
                        Icons.work,
                        isStudent ? 'Your institution' : 'Your company',
                        _institutionController,
                      ),
                      const SizedBox(height: 24),

                      Row(
                        children: [
                          Icon(
                            Icons.family_restroom,
                            color: AppColors.brand700,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Guardian Contact',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                color: AppColors.ink900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _buildTextField(
                        'Parent / Guardian Name',
                        Icons.person_outline,
                        'Guardian name',
                        _guardianNameController,
                      ),
                      const SizedBox(height: 16),
                      _buildTextField(
                        'Guardian Contact Number',
                        Icons.phone_enabled,
                        '+91 emergency phone',
                        _guardianPhoneController,
                      ),
                      const SizedBox(height: 24),

                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Checkbox(
                            value: isRulesAccepted,
                            onChanged: isLoading
                                ? null
                                : (val) {
                                    setState(
                                      () => isRulesAccepted = val ?? false,
                                    );
                                  },
                            activeColor: AppColors.brand700,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 10.0),
                              child: Text(
                                "I accept Sabari Nest's resident guidelines, strict 9:30 PM curfew check-in, and biometric safety protocol.",
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.ink700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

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
                                    ? 'This is taking longer than expected. Please wait before trying again.'
                                    : 'Creating your account…',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                            ],
                            if (_successMessage != null) ...[
                              Text(
                                _successMessage!,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                            ],
                          ],
                        ),
                      ),

                      SizedBox(
                        width: double.infinity,
                        height: buttonHeight,
                        child: MotionPress(
                          child: ElevatedButton(
                            onPressed:
                                (!isRulesAccepted ||
                                    isLoading ||
                                    _successMessage != null)
                                ? null
                                : () async {
                                    if (_emailController.text.trim().isEmpty ||
                                        _passwordController.text
                                            .trim()
                                            .isEmpty ||
                                        _nameController.text.trim().isEmpty ||
                                        _phoneController.text.trim().isEmpty) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Please fill all required fields.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    if (!isValidEmailAddress(
                                      _emailController.text,
                                    )) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Please enter a valid email address.',
                                              ),
                                            ),
                                          );
                                      return;
                                    }
                                    if (_passwordController.text.length < 6) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Use a password with at least 6 characters.',
                                              ),
                                            ),
                                          );
                                      return;
                                    }
                                    if (!isValidMobileNumber(
                                      _phoneController.text,
                                    )) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Please enter a valid 10-digit phone number.',
                                              ),
                                            ),
                                          );
                                      return;
                                    }
                                    if (_guardianPhoneController.text
                                            .trim()
                                            .isNotEmpty &&
                                        !isValidMobileNumber(
                                          _guardianPhoneController.text,
                                        )) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Please enter a valid 10-digit guardian phone number.',
                                              ),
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
                                            email: _emailController.text.trim(),
                                            password: _passwordController.text,
                                            data: {
                                              'name': _nameController.text
                                                  .trim(),
                                              'phone': _phoneController.text
                                                  .trim(),
                                              'role': isStudent
                                                  ? 'student'
                                                  : 'professional',
                                              'institution':
                                                  _institutionController.text
                                                      .trim(),
                                              'guardian_name':
                                                  _guardianNameController.text
                                                      .trim(),
                                              'guardian_phone':
                                                  _guardianPhoneController.text
                                                      .trim(),
                                            },
                                          )
                                          .timeout(const Duration(seconds: 15));

                                      if (!mounted || !context.mounted) return;
                                      _submitState.succeed();
                                      setState(() {
                                        isLoading = false;
                                        _successMessage =
                                            response.session != null
                                            ? 'Account created successfully.'
                                            : 'Account created. Check your email for the verification link.';
                                      });
                                      if (response.session != null) {
                                        Navigator.of(context)
                                            .popUntil((route) => route.isFirst);
                                        return;
                                      }
                                      if (context.mounted) {
                                        await showMotionDialog<void>(
                                          context: context,
                                          builder: (dialogCtx) => AlertDialog(
                                            title: const Text(
                                              'Verify your email',
                                            ),
                                            content: const Text(
                                              'We just sent a confirmation link to your email. You MUST click that link to confirm your account before you can log in!',
                                            ),
                                            actions: [
                                              MotionPress(
                                                child: TextButton(
                                                  onPressed: () {
                                                    Navigator.pop(
                                                      dialogCtx,
                                                    ); // Close dialog
                                                    if (context.mounted) {
                                                      Navigator.pop(
                                                        context,
                                                      ); // Go back to login
                                                    }
                                                  },
                                                  child: const Text(
                                                    'OK, I will check my email',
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
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.brand700,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              elevation: 0,
                              disabledBackgroundColor: AppColors.brand100,
                            ),
                            child: MotionSwitcher(
                              retainOutgoing: false,
                              child: isLoading
                                  ? MotionProgress(
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                      ),
                                    )
                                  : Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            'Continue to Digital Key',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(Icons.arrow_forward, size: 18),
                                      ],
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Safety Badge
              MotionEntrance(
                index: 4,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.pink100,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.security,
                          color: AppColors.statusDanger,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Women's Safety First",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: AppColors.ink900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "24/7 CCTV surveillance and female wardens on every floor.",
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.ink700,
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
    );
  }

  Widget _buildTextField(
    String label,
    IconData icon,
    String hint,
    TextEditingController controller, {
    bool isPassword = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: AppColors.ink700,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.surface50,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.ink500, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: controller,
                  enabled: !isLoading,
                  obscureText: isPassword,
                  autocorrect: !isPassword && controller != _emailController,
                  enableSuggestions: !isPassword,
                  keyboardType: controller == _emailController
                      ? TextInputType.emailAddress
                      : controller == _guardianPhoneController
                      ? TextInputType.phone
                      : TextInputType.text,
                  inputFormatters: controller == _guardianPhoneController
                      ? [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ]
                      : null,
                  autofillHints: isPassword
                      ? const [AutofillHints.newPassword]
                      : controller == _emailController
                      ? const [AutofillHints.email]
                      : controller == _nameController
                      ? const [AutofillHints.name]
                      : null,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppColors.ink900,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: hint,
                    hintStyle: TextStyle(
                      color: AppColors.ink300,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPhoneField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Phone Number',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppColors.ink700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.surface50,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Text(
                '🇮🇳 +91',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: AppColors.ink700,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _phoneController,
                  enabled: !isLoading,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumberNational],
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(10),
                  ],
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppColors.ink900,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: 'Mobile number',
                    hintStyle: TextStyle(
                      color: AppColors.ink300,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ),
              ),
              Icon(Icons.phone_android, color: AppColors.ink500, size: 18),
            ],
          ),
        ),
      ],
    );
  }
}
