import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart'; // To access AppColors
import 'signup_screen.dart';
import 'bouncing_button.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool isResident = true;
  bool isLoading = false;
  bool _obscurePassword = true;
  
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  
  final _supabase = Supabase.instance.client;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset('assets/images/logo.png', height: 48, width: 48, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: 12),
                  const Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: AppColors.brand700)),
                ],
              ),
              const SizedBox(height: 4),
              Text("Ladies PG & Hostel", style: TextStyle(fontSize: 11, color: AppColors.ink500, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
              const SizedBox(height: 40),
              
              // Role Toggle
              Container(
                height: 48,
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
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOutCubic,
                          left: isResident ? 0 : tabWidth,
                          top: 0,
                          bottom: 0,
                          width: tabWidth,
                          child: Container(
                            decoration: BoxDecoration(
                              color: AppColors.brand700,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4, offset: const Offset(0, 2))
                              ],
                            ),
                          ),
                        ),
                        // Interactive tabs
                        Row(
                          children: [
                            Expanded(
                              child: BouncingButton(
                                onTap: () => setState(() => isResident = true),
                                child: Center(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      AnimatedSwitcher(
                                        duration: const Duration(milliseconds: 250),
                                        child: Icon(Icons.person, key: ValueKey(isResident ? 'res_on' : 'res_off'), color: isResident ? Colors.white : AppColors.ink700, size: 18),
                                      ),
                                      const SizedBox(width: 8),
                                      AnimatedDefaultTextStyle(
                                        duration: const Duration(milliseconds: 250),
                                        style: TextStyle(color: isResident ? Colors.white : AppColors.ink700, fontWeight: FontWeight.bold, fontSize: 14, fontFamily: 'Inter'),
                                        child: const Text('Resident Sign In'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: BouncingButton(
                                onTap: () => setState(() => isResident = false),
                                child: Center(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      AnimatedSwitcher(
                                        duration: const Duration(milliseconds: 250),
                                        child: Icon(Icons.admin_panel_settings, key: ValueKey(!isResident ? 'stf_on' : 'stf_off'), color: !isResident ? Colors.white : AppColors.ink700, size: 18),
                                      ),
                                      const SizedBox(width: 8),
                                      AnimatedDefaultTextStyle(
                                        duration: const Duration(milliseconds: 250),
                                        style: TextStyle(color: !isResident ? Colors.white : AppColors.ink700, fontWeight: FontWeight.bold, fontSize: 14, fontFamily: 'Inter'),
                                        child: const Text('Staff & Warden'),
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
                  }
                ),
              ),
              const SizedBox(height: 32),
              
              // Email and Password Input Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface0,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.surfaceContainer),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 2))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Email or Phone', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
                              keyboardType: TextInputType.emailAddress,
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink900),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText: 'Enter your email or 10-digit phone',
                                hintStyle: TextStyle(color: AppColors.ink300, fontWeight: FontWeight.normal),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    
                    Text('Password', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.ink900)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
                              obscureText: _obscurePassword,
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink900),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText: 'Enter your password',
                                hintStyle: TextStyle(color: AppColors.ink300, fontWeight: FontWeight.normal),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(_obscurePassword ? Icons.visibility_off : Icons.visibility, color: AppColors.ink500),
                            onPressed: () {
                              setState(() => _obscurePassword = !_obscurePassword);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: isLoading ? null : () async {
                          if (_emailController.text.trim().isEmpty || _passwordController.text.trim().isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please fill in both fields')),
                            );
                            return;
                          }
                          
                          setState(() => isLoading = true);
                          try {
                            final input = _emailController.text.trim();
                            final isPhone = RegExp(r'^[0-9]{10}$').hasMatch(input);
                            
                            // To bypass Supabase's disabled Phone Auth, we convert phone numbers into dummy emails
                            final loginEmail = isPhone ? '$input@sabarisnest.admin' : input;
                            
                            final authResponse = await _supabase.auth.signInWithPassword(
                              email: loginEmail,
                              password: _passwordController.text.trim(),
                            );
                            
                            final role = authResponse.user?.userMetadata?['role']?.toString().toLowerCase() ?? 'student';
                            final isUserAdmin = role == 'admin' || role == 'warden' || role == 'staff';

                            if (isResident && isUserAdmin) {
                              await _supabase.auth.signOut();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please use the Staff & Warden login tab.')));
                              }
                              return;
                            } else if (!isResident && !isUserAdmin) {
                              await _supabase.auth.signOut();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please use the Resident Sign In tab.')));
                              }
                              return;
                            }
                            
                            if (context.mounted) {
                              Navigator.of(context).popUntil((route) => route.isFirst);
                            }
                          } on AuthException catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.message)),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Error: ${e.toString()}')),
                              );
                            }
                          } finally {
                            if (mounted) {
                              setState(() => isLoading = false);
                            }
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.brand700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                        child: isLoading
                            ? const CircularProgressIndicator(color: Colors.white)
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('Sign In securely', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                  const SizedBox(width: 8),
                                  Icon(Icons.login, size: 20),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              
              const SizedBox(height: 32),
              
              // Sign Up Banner
              Container(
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
                          Text("New to Sabari's Nest?", style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink900, fontSize: 14)),
                          Text("Apply for rooms & food pass", style: TextStyle(color: AppColors.ink500, fontSize: 12)),
                        ],
                      ),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const SignupScreen()));
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink100,
                        foregroundColor: AppColors.statusDanger,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text('Sign Up', style: TextStyle(fontWeight: FontWeight.bold)),
                    )
                  ],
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
