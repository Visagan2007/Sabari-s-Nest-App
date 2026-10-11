import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart'; // To access AppColors
import '../shared/bouncing_button.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  bool isStudent = true;
  bool isRulesAccepted = true;
  bool isLoading = false;
  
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
    return Scaffold(
      backgroundColor: AppColors.surface50,
      appBar: AppBar(
        backgroundColor: AppColors.surface50,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: AppColors.ink900),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text("Sabari's Nest", style: TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface0,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 4, offset: const Offset(0, 2))],
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset('assets/images/logo.png', width: 48, height: 48, fit: BoxFit.cover),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('Join the Nest Family', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(color: AppColors.pink100, borderRadius: BorderRadius.circular(12)),
                                child: Text('New Joy', style: TextStyle(fontSize: 10, color: AppColors.statusDanger, fontWeight: FontWeight.bold)),
                              )
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text('Create your resident profile', style: TextStyle(fontSize: 12, color: AppColors.ink500)),
                        ],
                      ),
                    )
                  ],
                ),
              ),
              const SizedBox(height: 16),
              
              // Form
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface0,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 2))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('I am joining as a', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.ink700)),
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
                              onTap: () => setState(() => isStudent = true),
                              child: Container(
                                padding: EdgeInsets.symmetric(vertical: 10),
                                decoration: BoxDecoration(
                                  color: isStudent ? AppColors.brand700 : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: isStudent ? [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4, offset: const Offset(0, 2))] : null,
                                ),
                                child: Center(child: Text('Student', style: TextStyle(color: isStudent ? Colors.white : AppColors.ink700, fontWeight: FontWeight.bold, fontSize: 13))),
                              ),
                            ),
                          ),
                          Expanded(
                            child: BouncingButton(
                              onTap: () => setState(() => isStudent = false),
                              child: Container(
                                padding: EdgeInsets.symmetric(vertical: 10),
                                decoration: BoxDecoration(
                                  color: !isStudent ? AppColors.brand700 : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: !isStudent ? [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 4, offset: const Offset(0, 2))] : null,
                                ),
                                child: Center(child: Text('Professional', style: TextStyle(color: !isStudent ? Colors.white : AppColors.ink700, fontWeight: FontWeight.bold, fontSize: 13))),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    
                    _buildTextField('Full Legal Name', Icons.person, 'Enter your full name', _nameController),
                    const SizedBox(height: 16),
                    _buildPhoneField(),
                    const SizedBox(height: 16),
                    _buildTextField('Email Address', Icons.mail, 'name@example.com', _emailController),
                    const SizedBox(height: 16),
                    _buildTextField('Create Password', Icons.lock, 'Minimum 6 characters', _passwordController, isPassword: true),
                    const SizedBox(height: 16),
                    _buildTextField(isStudent ? 'College / University Name' : 'Company / Workplace Name', Icons.work, isStudent ? 'Your institution' : 'Your company', _institutionController),
                    const SizedBox(height: 24),
                    
                    Row(
                      children: [
                        Icon(Icons.family_restroom, color: AppColors.brand700, size: 20),
                        const SizedBox(width: 8),
                        Text('Guardian Contact', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildTextField('Parent / Guardian Name', Icons.person_outline, 'Guardian name', _guardianNameController),
                    const SizedBox(height: 16),
                    _buildTextField('Guardian Contact Number', Icons.phone_enabled, '+91 emergency phone', _guardianPhoneController),
                    const SizedBox(height: 24),
                    
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: isRulesAccepted,
                          onChanged: (val) {
                            setState(() => isRulesAccepted = val ?? false);
                          },
                          activeColor: AppColors.brand700,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10.0),
                            child: Text(
                              "I accept Sabari Nest's resident guidelines, strict 9:30 PM curfew check-in, and biometric safety protocol.",
                              style: TextStyle(fontSize: 12, color: AppColors.ink700),
                            ),
                          ),
                        )
                      ],
                    ),
                    const SizedBox(height: 24),
                    
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: (!isRulesAccepted || isLoading) ? null : () async {
                          if (_emailController.text.trim().isEmpty || _passwordController.text.trim().isEmpty || _nameController.text.trim().isEmpty || _phoneController.text.trim().isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please fill all required fields.')));
                            return;
                          }
                          if (_phoneController.text.trim().length != 10) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a valid 10-digit phone number.')));
                            return;
                          }
                          
                          setState(() => isLoading = true);
                          try {
                            final response = await _supabase.auth.signUp(
                              email: _emailController.text.trim(),
                              password: _passwordController.text,
                              data: {
                                'name': _nameController.text.trim(),
                                'phone': _phoneController.text.trim(),
                                'role': isStudent ? 'student' : 'professional',
                                'institution': _institutionController.text.trim(),
                                'guardian_name': _guardianNameController.text.trim(),
                                'guardian_phone': _guardianPhoneController.text.trim(),
                              },
                            );
                            
                            if (!mounted || !context.mounted) return;
                            if (response.session != null) {
                              Navigator.of(context).popUntil((route) => route.isFirst);
                              return;
                            }
                            if (context.mounted) {
                              showDialog(
                                context: context,
                                builder: (dialogCtx) => AlertDialog(
                                  title: const Text('Verify your email'),
                                  content: const Text('We just sent a confirmation link to your email. You MUST click that link to confirm your account before you can log in!'),
                                  actions: [
                                    TextButton(
                                      onPressed: () {
                                        Navigator.pop(dialogCtx); // Close dialog
                                        if (context.mounted) {
                                          Navigator.pop(context); // Go back to login
                                        }
                                      },
                                      child: const Text('OK, I will check my email'),
                                    )
                                  ],
                                ),
                              );
                            }
                          } on AuthException catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: ${e.toString()}')));
                            }
                          } finally {
                            if (mounted) setState(() => isLoading = false);
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.brand700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                          disabledBackgroundColor: AppColors.brand100,
                        ),
                        child: isLoading
                            ? CircularProgressIndicator(color: Colors.white)
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('Continue to Digital Key', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                                  const SizedBox(width: 8),
                                  Icon(Icons.arrow_forward, size: 18),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              
              // Safety Badge
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.pink100,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: Icon(Icons.security, color: AppColors.statusDanger, size: 24),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Women's Safety First", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.ink900)),
                          const SizedBox(height: 4),
                          Text("24/7 CCTV surveillance and female wardens on every floor.", style: TextStyle(fontSize: 12, color: AppColors.ink700)),
                        ],
                      ),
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

  Widget _buildTextField(String label, IconData icon, String hint, TextEditingController controller, {bool isPassword = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.ink700)),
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
                  obscureText: isPassword,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.ink900),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: hint,
                    hintStyle: TextStyle(color: AppColors.ink300, fontWeight: FontWeight.normal),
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
            Text('Phone Number', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.ink700)),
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
              Text('🇮🇳 +91', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.ink700)),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.ink900),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: 'Mobile number',
                    hintStyle: TextStyle(color: AppColors.ink300, fontWeight: FontWeight.normal),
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
