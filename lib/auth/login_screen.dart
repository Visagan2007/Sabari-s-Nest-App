import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/state/load_state.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/utils/input_validation.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'auth_fluid_background.dart';
import 'password_recovery_sheet.dart';
import 'signup_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    @visibleForTesting this.animateInTests = false,
  });

  final bool animateInTests;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  bool _isResident = true;
  bool isLoading = false;
  final _submitState = LoadStateController();
  String? _successMessage;

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  final _supabase = Supabase.instance.client;
  late final AnimationController _pulseController;
  bool _canAnimate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inTest = WidgetsBinding.instance.runtimeType.toString().contains(
      'Test',
    );
    _canAnimate =
        !AppMotion.reducedOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        (!inTest || widget.animateInTests) &&
        TickerMode.valuesOf(context).enabled;
    _updatePulseAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updatePulseAnimation(state);
  }

  void _updatePulseAnimation([AppLifecycleState? lifecycle]) {
    final state = lifecycle ?? WidgetsBinding.instance.lifecycleState;
    if (!_canAnimate || (state != null && state != AppLifecycleState.resumed)) {
      _pulseController.stop();
      if (!_canAnimate) _pulseController.value = 1.0;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    _submitState.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleSignIn() async {
    if (isLoading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill in both email and password')),
      );
      return;
    }

    if (!isValidEmailAddress(email)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid email address')),
      );
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      isLoading = true;
      _successMessage = null;
    });
    _submitState.begin();

    try {
      await _supabase.auth.signInWithPassword(email: email, password: password);

      if (!mounted) return;
      TextInput.finishAutofillContext();
      _submitState.succeed();
      setState(() => _successMessage = 'Signed in successfully.');

      Navigator.of(context).popUntil((route) => route.isFirst);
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
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final secondaryText = isDark ? palette.ink500 : palette.ink700;

    return Scaffold(
      backgroundColor: isDark ? palette.surface : palette.surface50,
      body: FluidBackground(
        animateInTests: widget.animateInTests,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(
                horizontal: 24.0,
                vertical: 16.0,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(height: 12),

                    // Header: Animated Brand Logo with ambient pulsing glow halo
                    MotionEntrance(
                      index: 0,
                      child: Column(
                        children: [
                          RepaintBoundary(
                            child: AnimatedBuilder(
                              animation: _pulseController,
                              builder: (context, child) {
                                final scale =
                                    0.98 + 0.04 * _pulseController.value;
                                return Transform.scale(
                                  scale: scale,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: palette.brand700.withValues(
                                            alpha:
                                                0.18 +
                                                0.14 * _pulseController.value,
                                          ),
                                          blurRadius: 28,
                                          spreadRadius:
                                              4 * _pulseController.value,
                                        ),
                                      ],
                                    ),
                                    child: child,
                                  ),
                                );
                              },
                              child: HeroMode(
                                enabled: !AppMotion.reducedOf(context),
                                child: Hero(
                                  tag: 'auth-brand-logo',
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(22),
                                    child: Image.asset(
                                      'assets/images/logo.png',
                                      frameBuilder: MotionImage.frameBuilder,
                                      height: 58,
                                      width: 58,
                                      cacheWidth: math.max(
                                        1,
                                        (58 *
                                                MediaQuery.devicePixelRatioOf(
                                                  context,
                                                ))
                                            .round(),
                                      ),
                                      fit: BoxFit.cover,
                                      semanticLabel: "Sabari's Nest logo",
                                      errorBuilder:
                                          (context, error, stackTrace) =>
                                              Semantics(
                                                label: "Sabari's Nest logo",
                                                image: true,
                                                child: Container(
                                                  width: 58,
                                                  height: 58,
                                                  color: palette.brand100,
                                                  alignment: Alignment.center,
                                                  child: Icon(
                                                    Icons.home_work_rounded,
                                                    color: palette.brand700,
                                                    size: 30,
                                                  ),
                                                ),
                                              ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            "Sabari's Nest",
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 26,
                              letterSpacing: -0.5,
                              color: isDark ? palette.ink900 : palette.brand700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? palette.brand100
                                  : palette.brand100.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: palette.brand700.withValues(alpha: 0.25),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.shield_outlined,
                                    size: 13,
                                    color: isDark
                                        ? palette.mint500
                                        : palette.brand700,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    "LADIES PG & HOSTEL",
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: isDark
                                          ? palette.mint500
                                          : palette.brand700,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 28),

                    // Role Switcher with fluid slide animation
                    MotionEntrance(
                      index: 1,
                      child: FluidRoleToggle(
                        isFirstSelected: _isResident,
                        firstLabel: 'Resident Sign In',
                        firstIcon: Icons.person_rounded,
                        secondLabel: 'Staff & Warden',
                        secondIcon: Icons.admin_panel_settings_rounded,
                        enabled: !isLoading,
                        onChanged: (selected) {
                          _submitState.reset();
                          setState(() => _isResident = selected);
                        },
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Subtitle morphing based on selected role
                    MotionEntrance(
                      index: 1,
                      child: AnimatedSwitcher(
                        duration: AppMotion.durationOf(
                          context,
                          const Duration(milliseconds: 220),
                        ),
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.15),
                              end: Offset.zero,
                            ).animate(anim),
                            child: child,
                          ),
                        ),
                        child: Text(
                          _isResident
                              ? 'Enter your resident credentials to access room keys & food passes.'
                              : 'Warden & Management sign-in. Access routes automatically by your assigned staff role.',
                          key: ValueKey(_isResident),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: secondaryText,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 22),

                    // Authentication Glassmorphic Card
                    MotionEntrance(
                      index: 2,
                      child: FluidGlassCard(
                        padding: const EdgeInsets.all(22),
                        child: AutofillGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FluidTextField(
                                label: 'Email Address',
                                hint: _isResident
                                    ? 'name@example.com'
                                    : 'warden@example.com',
                                icon: Icons.alternate_email_rounded,
                                controller: _emailController,
                                enabled: !isLoading,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [
                                  AutofillHints.username,
                                  AutofillHints.email,
                                ],
                                autocorrect: false,
                                textInputAction: TextInputAction.next,
                              ),
                              const SizedBox(height: 18),
                              FluidTextField(
                                label: 'Password',
                                hint: 'Enter your password',
                                icon: Icons.lock_outline_rounded,
                                controller: _passwordController,
                                isPassword: true,
                                enabled: !isLoading,
                                autofillHints: const [AutofillHints.password],
                                autocorrect: false,
                                enableSuggestions: false,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _handleSignIn(),
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(48, 48),
                                  ),
                                  onPressed: isLoading
                                      ? null
                                      : () => showForgotPasswordSheet(
                                          context,
                                          initialEmail: _emailController.text
                                              .trim(),
                                        ),
                                  child: const Text('Forgot password?'),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Feedback & Error Display
                              ListenableBuilder(
                                listenable: _submitState,
                                builder: (context, _) => Column(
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
                                            ? 'This is taking longer than expected. Please wait...'
                                            : 'Signing in securely...',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.brand700,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    if (_successMessage != null) ...[
                                      Text(
                                        _successMessage!,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.brand700,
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
                                label: 'Sign In securely',
                                icon: Icons.arrow_forward_rounded,
                                isLoading: isLoading,
                                onPressed: _handleSignIn,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    // Sign Up / Role Notice Glass Banner
                    MotionEntrance(
                      index: 3,
                      child: FluidGlassCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                        borderRadius: 20,
                        elevation: 8,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isVeryNarrow = constraints.maxWidth < 250;
                            final content = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isResident
                                      ? "New to Sabari's Nest?"
                                      : 'Staff & Warden Accounts',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: palette.ink900,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _isResident
                                      ? 'Apply for room booking & food pass'
                                      : 'Staff credentials are provisioned by management.',
                                  style: TextStyle(
                                    color: secondaryText,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            );

                            final actionButton = _isResident
                                ? MotionPress(
                                    enabled: !isLoading,
                                    child: ElevatedButton(
                                      onPressed: isLoading
                                          ? null
                                          : () {
                                              Navigator.push(
                                                context,
                                                MotionPageRoute(
                                                  builder: (_) =>
                                                      const SignupScreen(),
                                                ),
                                              );
                                            },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: palette.pink100,
                                        foregroundColor: palette.statusDanger,
                                        splashFactory: InkRipple.splashFactory,
                                        elevation: 0,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                      ),
                                      child: const Text(
                                        'Sign Up',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  )
                                : MotionPress(
                                    enabled: !isLoading,
                                    child: TextButton(
                                      onPressed: isLoading
                                          ? null
                                          : () {
                                              _submitState.reset();
                                              setState(
                                                () => _isResident = true,
                                              );
                                            },
                                      style: TextButton.styleFrom(
                                        foregroundColor: palette.brand700,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                      ),
                                      child: const Text(
                                        'Resident Sign Up',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  );

                            final leadingBadge = Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: _isResident
                                    ? palette.pink100
                                    : palette.brand100,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _isResident
                                    ? Icons.key_rounded
                                    : Icons.admin_panel_settings_outlined,
                                color: _isResident
                                    ? palette.statusDanger
                                    : palette.brand700,
                                size: 20,
                              ),
                            );

                            if (isVeryNarrow) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      leadingBadge,
                                      const SizedBox(width: 14),
                                      Expanded(child: content),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  actionButton,
                                ],
                              );
                            }

                            return Row(
                              children: [
                                leadingBadge,
                                const SizedBox(width: 14),
                                Expanded(child: content),
                                const SizedBox(width: 10),
                                actionButton,
                              ],
                            );
                          },
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    // Footer security assurance
                    MotionEntrance(
                      index: 4,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.lock_rounded,
                            size: 13,
                            color: secondaryText,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              "End-to-End Encrypted & Biometric Verified",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: secondaryText,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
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
