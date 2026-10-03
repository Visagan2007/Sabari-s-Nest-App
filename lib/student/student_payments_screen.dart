import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../shared/frosted_glass_card.dart';
import 'payment_history_screen.dart';

class StudentPaymentsScreen extends StatefulWidget {
  const StudentPaymentsScreen({super.key});

  @override
  State<StudentPaymentsScreen> createState() => _StudentPaymentsScreenState();
}

class _StudentPaymentsScreenState extends State<StudentPaymentsScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _invoices = [];
  Map<String, dynamic>? _profile;
  
  int _totalDue = 0;
  bool _showBankDetails = false;
  bool _autopayEnabled = false;

  @override
  void initState() {
    super.initState();
    _fetchInvoices();
  }

  Future<void> _fetchInvoices() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    try {
      // Was sequential (2x RTT) — now concurrent
      final results = await Future.wait([
        _supabase.from('rent_ledger')
            .select('status, amount_due, amount_paid, month_year, due_date, created_at')
            .eq('resident_id', user.id)
            .order('created_at', ascending: false),
        _supabase.from('profiles').select('deposit_paid, security_deposit').eq('id', user.id).maybeSingle(),
      ]);
      final res = results[0] as List;
      final profileRes = results[1] as Map<String, dynamic>?;

      if (mounted) {
        setState(() {
          _invoices = List<Map<String, dynamic>>.from(res);
          _profile = profileRes;
          _totalDue = 0;
          for (var inv in _invoices) {
            if (inv['status'] != 'paid') {
              _totalDue += ((inv['amount_due'] as num?)?.toInt() ?? 0) - ((inv['amount_paid'] as num?)?.toInt() ?? 0);
            }
          }
        });
      }
    } catch (e) {
      debugPrint('Error fetching invoices: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading 
        ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
        : SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            physics: const BouncingScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildResidentBanner(),
                const SizedBox(height: 16),
                _buildOutstandingCard(),
                const SizedBox(height: 16),
                _buildUPIApps(),
                const SizedBox(height: 16),
                _buildAutopayCard(),
                const SizedBox(height: 16),
                _buildBankTransfer(),
                const SizedBox(height: 16),
                _buildPaymentHistoryButton(),
                const SizedBox(height: 120),
              ],
            ),
          ),
    );
  }

  Widget _buildResidentBanner() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: ThemeColors.cardColor,
                  shape: BoxShape.circle,
                  image: DecorationImage(image: AssetImage('assets/images/logo.png'), fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Sabari's Nest", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                  const SizedBox(height: 4),
                  Text((_profile?['deposit_paid'] == true) ? 'Security Deposit Locked' : 'Security Deposit Unpaid', style: TextStyle(color: (_profile?['deposit_paid'] == true) ? ThemeColors.ink500 : ThemeColors.statusDanger, fontSize: 12)),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text((_profile?['deposit_paid'] == true) ? 'DEPOSIT HELD' : 'DEPOSIT PENDING', style: TextStyle(color: (_profile?['deposit_paid'] == true) ? ThemeColors.ink500 : ThemeColors.statusDanger, fontSize: 10, fontWeight: FontWeight.bold)),
              Text('₹${_profile?['security_deposit'] ?? 10000}', style: TextStyle(color: (_profile?['deposit_paid'] == true) ? ThemeColors.brand700 : ThemeColors.statusDanger, fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildOutstandingCard() {
    final pendingInvoices = _invoices.where((i) => i['status'] != 'paid').toList();
    final latestPending = pendingInvoices.isNotEmpty ? pendingInvoices.first : null;
    final monthStr = latestPending != null ? latestPending['month_year'] : DateFormat('MMMM yyyy').format(TimeService.now());
    
    return Column(
      children: [
        FrostedGlassCard(
          padding: const EdgeInsets.all(20),
          borderRadius: 16,
          gradient: LinearGradient(
            colors: ThemeColors.isDark 
                ? [const Color(0xFF19221E), const Color(0xFF19221E)] 
                : [const Color(0xFF3A655B).withValues(alpha: 0.88), const Color(0xFF4C786D).withValues(alpha: 0.88)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(
            color: ThemeColors.isDark ? const Color(0xFF283630) : Colors.white.withValues(alpha: 0.25),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: ThemeColors.isDark ? Colors.black.withValues(alpha: 0.5) : const Color(0xFF3A655B).withValues(alpha: 0.3),
              blurRadius: 16,
              offset: const Offset(0, 6),
            )
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('MONTHLY DUES • CYCLE', style: TextStyle(color: ThemeColors.isDark ? ThemeColors.brand700 : ThemeColors.mint100, fontSize: 11, fontWeight: FontWeight.bold)),
                      Text(monthStr, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: ThemeColors.accentYellow.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Container(width: 6, height: 6, decoration: BoxDecoration(color: ThemeColors.accentYellow, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Text('Due soon', style: TextStyle(color: ThemeColors.accentYellow, fontSize: 11, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  )
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Total Payable Amount', style: TextStyle(color: Colors.white70, fontSize: 13)),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text('₹$_totalDue', style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold, letterSpacing: -1)),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(4)),
                            child: const Text('Grace Period', style: TextStyle(color: Colors.white, fontSize: 10)),
                          )
                        ],
                      )
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              BouncingButton(
                onTap: _totalDue > 0 ? () => _showToast('Redirecting to secure Razorpay UPI gateway...') : null,
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: null,
                    icon: _totalDue > 0 
                        ? Icon(Icons.bolt, color: ThemeColors.statusWarning)
                        : Icon(Icons.check_circle, color: ThemeColors.isDark ? Colors.white54 : ThemeColors.brand700.withValues(alpha: 0.5)),
                    label: Text(
                      _totalDue > 0 ? 'Pay via UPI / GPay' : 'Payment Successful', 
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)
                    ),
                    style: ElevatedButton.styleFrom(
                      disabledBackgroundColor: _totalDue > 0 
                          ? (ThemeColors.isDark ? ThemeColors.brand700 : Colors.white)
                          : (ThemeColors.isDark ? Colors.white.withValues(alpha: 0.1) : ThemeColors.surface100),
                      disabledForegroundColor: _totalDue > 0
                          ? (ThemeColors.isDark ? const Color(0xFF121A18) : const Color(0xFF3A655B))
                          : (ThemeColors.isDark ? Colors.white54 : ThemeColors.brand700.withValues(alpha: 0.5)),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: BouncingButton(
                      onTap: () => _showToast('Link copied to share with parents!'),
                      child: ElevatedButton.icon(
                        onPressed: null,
                        icon: Icon(Icons.share, size: 16),
                        label: Text('Send to Parent', style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
                          disabledForegroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: BouncingButton(
                      onTap: () => _showToast('Generating invoice...'),
                      child: ElevatedButton.icon(
                        onPressed: null,
                        icon: Icon(Icons.download, size: 16),
                        label: Text('Invoice PDF', style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
                          disabledForegroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            ],
          ),
        ),
      ],
    );
  }


  Widget _buildUPIApps() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.account_balance_wallet, color: ThemeColors.brand700, size: 20),
                  SizedBox(width: 8),
                  Text('Instant UPI Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                ],
              ),
              Text('Zero Surcharge', style: TextStyle(color: ThemeColors.mint500, fontSize: 12, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildUPIAppBtn(Icons.payments, 'GPay', ThemeColors.statusInfo, assetPath: 'assets/images/gpay.png'),
              _buildUPIAppBtn(Icons.contactless, 'PhonePe', ThemeColors.secondary, assetPath: 'assets/images/phonepe.png'),
              _buildUPIAppBtn(Icons.account_balance, 'Paytm', ThemeColors.statusInfo),
              _buildUPIAppBtn(Icons.qr_code_scanner, 'Any UPI', ThemeColors.accentYellow),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildUPIAppBtn(IconData icon, String name, Color color, {String? assetPath}) {
    return BouncingButton(
      onTap: () => _showToast('Opening $name...'),
      child: Container(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: ThemeColors.surface0,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)]
              ),
              child: assetPath != null 
                  ? Padding(padding: const EdgeInsets.all(8), child: Image.asset(assetPath))
                  : Icon(icon, color: color),
            ),
            const SizedBox(height: 8),
            Text(name, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
          ],
        ),
      ),
    );
  }

  Widget _buildAutopayCard() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(12),
      borderRadius: 12,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(8)),
                child: Icon(Icons.verified_user, color: ThemeColors.brand700, size: 16),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('UPI Autopay via Razorpay', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: ThemeColors.ink900)),
                  Text('Auto-debit on 5th • Never miss rent', style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                ],
              )
            ],
          ),
          Switch(
            value: _autopayEnabled,
            onChanged: (val) {
              setState(() => _autopayEnabled = val);
              _showToast(val ? 'Autopay enabled!' : 'Autopay disabled');
            },
            activeThumbColor: ThemeColors.brand700,
          )
        ],
      ),
    );
  }

  Widget _buildBankTransfer() {
    return Column(
      children: [
        BouncingButton(
          onTap: () => setState(() => _showBankDetails = !_showBankDetails),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.account_balance, color: ThemeColors.ink500, size: 18),
                    SizedBox(width: 8),
                    Text('Need Direct NEFT / RTGS Bank Details?', style: TextStyle(color: ThemeColors.ink700, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
                Icon(_showBankDetails ? Icons.expand_less : Icons.expand_more, color: ThemeColors.ink500),
              ],
            ),
          ),
        ),
        if (_showBankDetails)
          FrostedGlassCard(
            padding: const EdgeInsets.all(16),
            borderRadius: 12,
            child: Column(
              children: [
                _buildBankRow('Account Name:', 'Sabari Hostels Pvt Ltd'),
                _buildBankRow('Virtual A/C Number:', 'NEST204A9840', isCopy: true),
                _buildBankRow('IFSC Code:', 'HDFC0001234', isCopy: true),
                _buildBankRow('Bank & Branch:', 'HDFC Bank, Anna Nagar'),
              ],
            ),
          )
      ],
    );
  }

  Widget _buildBankRow(String label, String val, {bool isCopy = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: ThemeColors.ink500, fontSize: 13)),
          Row(
            children: [
              Text(val, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: ThemeColors.ink900)),
              if (isCopy) ...[
                SizedBox(width: 8),
                BouncingButton(
                  onTap: () => _showToast('Copied to clipboard'),
                  child: Icon(Icons.content_copy, size: 16, color: ThemeColors.brand700),
                )
              ]
            ],
          )
        ],
      ),
    );
  }

  Widget _buildPaymentHistoryButton() {
    return BouncingButton(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const PaymentHistoryScreen()),
        );
      },
      child: FrostedGlassCard(
        padding: const EdgeInsets.all(16),
        borderRadius: 16,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.history, color: ThemeColors.brand700, size: 24),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Payment History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                    const SizedBox(height: 2),
                    Text('View all past receipts', style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                  ],
                ),
              ],
            ),
            Icon(Icons.chevron_right, color: ThemeColors.ink500),
          ],
        ),
      ),
    );
  }
}