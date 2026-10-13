import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../main.dart'; // To access AppColors
import 'signup_screen.dart';
import '../shared/bouncing_button.dart';
import 'input_validation.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool isResident = true;
  bool isLoading = false;
  final _submitState = LoadStateController();
  String? _successMessage;
  bool _obscurePassword = true;

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  final _supabase = Supabase.instance.client;

  @override
  void dispose() {
    _submitState.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final roleHeight = (textScaler.scale(14) * 2.5 + 8).clamp(
      48.0,
      double.infinity,
    );
    final buttonHeight = (textScaler.scale(16) * 2.4 + 8).clamp(
      52.0,
      double.infinity,
    );
    return Scaffold(
      backgroundColor: AppColors.surface50,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 32),

              // Logo & Title
              MotionEntrance(
                index: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    HeroMode(
                      enabled: !AppMotion.reducedOf(context),
                      child: Hero(
                        tag: 'auth-brand-logo',
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.asset(
                            'assets/images/logo.png',
                            frameBuilder: MotionImage.frameBuilder,
                            height: 48,
                            width: 48,
                            fit: BoxFit.cover,
                            semanticLabel: "Sabari's Nest logo",
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        "Sabari's Nest",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 22,
                          color: AppColors.brand700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "Ladies PG & Hostel",
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.ink500,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 40),

              // Role Toggle
              MotionEntrance(
                index: 1,
                child: Container(
                  height: roleHeight,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final tabWidth = constraints.maxWidth / 2;
                      return Stack(
                        children: [
                          // Sliding active pill
                          AnimatedPositioned(
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.enter,
                            left: isResident ? 0 : tabWidth,
                            top: 0,
                            bottom: 0,
                            width: tabWidth,
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.brand700,
                                borderRadius: BorderRadius.circular(8),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.1),
                                    blurRadius: 4,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Interactive tabs
                          Row(
                            children: [
                              Expanded(
                                child: BouncingButton(
                                  onTap: isLoading
                                      ? null
                                      : () => setState(() => isResident = true),
                                  child: Center(
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        MotionSwitcher(
                                          child: Icon(
                                            Icons.person,
                                            key: ValueKey(
                                              isResident ? 'res_on' : 'res_off',
                                            ),
                                            color: isResident
                                                ? Colors.white
                                                : AppColors.ink700,
                                            size: 18,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: AnimatedDefaultTextStyle(
                                            curve: AppMotion.enter,

                                            duration: AppMotion.durationOf(
                                              context,
                                              AppMotion.standard,
                                            ),
                                            style: TextStyle(
                                              color: isResident
                                                  ? Colors.white
                                                  : AppColors.ink700,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                              fontFamily: 'Inter',
                                            ),
                                            child: Text('Resident Sign In'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: BouncingButton(
                                  onTap: isLoading
                                      ? null
                                      : () =>
                                            setState(() => isResident = false),
                                  child: Center(
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        MotionSwitcher(
                                          child: Icon(
                                            Icons.admin_panel_settings,
                                            key: ValueKey(
                                              !isResident
                                                  ? 'stf_on'
                                                  : 'stf_off',
                                            ),
                                            color: !isResident
                                                ? Colors.white
                                                : AppColors.ink700,
                                            size: 18,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: AnimatedDefaultTextStyle(
                                            curve: AppMotion.enter,

                                            duration: AppMotion.durationOf(
                                              context,
                                              AppMotion.standard,
                                            ),
                                            style: TextStyle(
                                              color: !isResident
                                                  ? Colors.white
                                                  : AppColors.ink700,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                              fontFamily: 'Inter',
                                            ),
                                            child: Text('Staff & Warden'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 32),

              // Email and Password Input Card
              MotionEntrance(
                index: 2,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface0,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.surfaceContainer),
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
                        'Email Address',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.surfaceContainer),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.person_outline, color: AppColors.ink500),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _emailController,
                                enabled: !isLoading,
                                autofillHints: const [
                                  AutofillHints.username,
                                  AutofillHints.email,
                                ],
                                autocorrect: false,
                                textInputAction: TextInputAction.next,
                                keyboardType: TextInputType.emailAddress,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink900,
                                ),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText: 'Enter your email address',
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
                      const SizedBox(height: 20),

                      Text(
                        'Password',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.surfaceContainer),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock_outline, color: AppColors.ink500),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _passwordController,
                                enabled: !isLoading,
                                autofillHints: const [AutofillHints.password],
                                autocorrect: false,
                                enableSuggestions: false,
                                obscureText: _obscurePassword,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink900,
                                ),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText: 'Enter your password',
                                  hintStyle: TextStyle(
                                    color: AppColors.ink300,
                                    fontWeight: FontWeight.normal,
                                  ),
                                ),
                              ),
                            ),
                            MotionPress(
                              child: IconButton(
                                tooltip: _obscurePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                  color: AppColors.ink500,
                                ),
                                onPressed: () {
                                  setState(
                                    () => _obscurePassword = !_obscurePassword,
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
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
                                    : 'Signing in…',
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
                            onPressed: isLoading
                                ? null
                                : () async {
                                    if (_emailController.text.trim().isEmpty ||
                                        _passwordController.text
                                            .trim()
                                            .isEmpty) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Please fill in both fields',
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
                                                'Please enter a valid email address',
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
                                      await _supabase.auth
                                          .signInWithPassword(
                                            email: _emailController.text.trim(),
                                            password: _passwordController.text,
                                          )
                                          .timeout(const Duration(seconds: 15));
                                      if (mounted) {
                                        _submitState.succeed();
                                        setState(
                                          () => _successMessage =
                                              'Signed in successfully.',
                                        );
                                      }
                                      if (context.mounted) {
                                        Navigator.of(context)
                                            .popUntil((route) => route.isFirst);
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
                                            'Sign In securely',
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(Icons.login, size: 20),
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

              const SizedBox(height: 32),

              // Sign Up Banner
              MotionEntrance(
                index: 4,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface0,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.surfaceContainer),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "New to Sabari's Nest?",
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.ink900,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              "Apply for rooms & food pass",
                              style: TextStyle(
                                color: AppColors.ink500,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      MotionPress(
                        child: ElevatedButton(
                          onPressed: isLoading
                              ? null
                              : () {
                                  Navigator.push(
                                    context,
                                    MotionPageRoute(
                                      builder: (_) => const SignupScreen(),
                                    ),
                                  );
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.pink100,
                            foregroundColor: AppColors.statusDanger,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: Text(
                            'Sign Up',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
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

  // _buildOtpBox removed as we replaced it with a single TextField
}

// Ensure AppColors is available from main.dart
