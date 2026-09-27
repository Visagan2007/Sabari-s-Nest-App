import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'main.dart'; // AppColors
import 'bouncing_button.dart';
import 'time_service.dart';

class StudentPaymentsScreen extends StatefulWidget {
  const StudentPaymentsScreen({super.key});

  @override
  State<StudentPaymentsScreen> createState() => _StudentPaymentsScreenState();
}

class _StudentPaymentsScreenState extends State<StudentPaymentsScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _invoices = [];
  
  int _totalDue = 0;
  bool _showBankDetails = false;
  bool _autopayEnabled = false;
  String _activeFilter = 'all';

  @override
  void initState() {
    super.initState();
    _fetchInvoices();
  }

  Future<void> _fetchInvoices() async {
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;
    if (user != null) {
      try {
        final res = await _supabase.from('rent_ledger')
            .select()
            .eq('resident_id', user.id)
            .order('created_at', ascending: false);
            
        if (mounted) {
          setState(() {
            _invoices = List<Map<String, dynamic>>.from(res);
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
      }
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface50,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        title: const Text('Payments', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
        iconTheme: const IconThemeData(color: AppColors.ink900),
        elevation: 1,
      ),
      body: _isLoading 
        ? const Center(child: CircularProgressIndicator(color: AppColors.brand700))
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
                _buildPaymentHistory(),
                const SizedBox(height: 40),
              ],
            ),
          ),
    );
  }

  Widget _buildResidentBanner() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 1),
          )
        ]
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: AppColors.mint100,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.person, color: AppColors.brand700),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Resident', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(12)),
                        child: const Text('Active', style: TextStyle(color: AppColors.brand700, fontSize: 11, fontWeight: FontWeight.bold)),
                      )
                    ],
                  ),
                  const Text('Security Deposit Locked', style: TextStyle(color: AppColors.ink500, fontSize: 12)),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: const [
              Text('DEPOSIT HELD', style: TextStyle(color: AppColors.ink500, fontSize: 10, fontWeight: FontWeight.bold)),
              Text('₹10,000', style: TextStyle(color: AppColors.brand700, fontSize: 16, fontWeight: FontWeight.bold)),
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
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.brand700, AppColors.brand600],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: AppColors.brand700.withValues(alpha: 0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              )
            ]
          ),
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
                      const Text('MONTHLY DUES • CYCLE', style: TextStyle(color: AppColors.mint100, fontSize: 11, fontWeight: FontWeight.bold)),
                      Text(monthStr, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.accentYellow.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Container(width: 6, height: 6, decoration: const BoxDecoration(color: AppColors.accentYellow, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        const Text('Due soon', style: TextStyle(color: AppColors.accentYellow, fontSize: 11, fontWeight: FontWeight.bold)),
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
                      Text('Total Payable Amount', style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13)),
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
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _totalDue > 0 ? () => _showToast('Redirecting to secure Razorpay UPI gateway...') : null,
                  icon: const Icon(Icons.bolt, color: AppColors.brand700),
                  label: const Text('Pay Now via UPI / GPay / PhonePe', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.brand700,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _showToast('Link copied to share with parents!'),
                      icon: const Icon(Icons.share, size: 16),
                      label: const Text('Send to Parent', style: TextStyle(fontSize: 12)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.1),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _showToast('Generating invoice...'),
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('Invoice PDF', style: TextStyle(fontSize: 12)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.1),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8)]
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Row(
                children: [
                  Icon(Icons.account_balance_wallet, color: AppColors.brand700, size: 20),
                  SizedBox(width: 8),
                  Text('Instant UPI Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                ],
              ),
              Text('Zero Surcharge', style: TextStyle(color: AppColors.mint500, fontSize: 12, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildUPIAppBtn(Icons.payments, 'GPay', AppColors.statusInfo, assetPath: 'assets/images/gpay.png'),
              _buildUPIAppBtn(Icons.contactless, 'PhonePe', AppColors.secondary, assetPath: 'assets/images/phonepe.png'),
              _buildUPIAppBtn(Icons.account_balance, 'Paytm', AppColors.statusInfo),
              _buildUPIAppBtn(Icons.qr_code_scanner, 'Any UPI', AppColors.accentYellow),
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
                color: AppColors.surface0,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)]
              ),
              child: assetPath != null 
                  ? Padding(padding: const EdgeInsets.all(8), child: Image.asset(assetPath))
                  : Icon(icon, color: color),
            ),
            const SizedBox(height: 8),
            Text(name, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.ink900)),
          ],
        ),
      ),
    );
  }

  Widget _buildAutopayCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface50, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(8)),
                child: const Icon(Icons.verified_user, color: AppColors.brand700, size: 16),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text('UPI Autopay via Razorpay', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.ink900)),
                  Text('Auto-debit on 5th • Never miss rent', style: TextStyle(fontSize: 11, color: AppColors.ink500)),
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
            activeThumbColor: AppColors.brand700,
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
                  children: const [
                    Icon(Icons.account_balance, color: AppColors.ink500, size: 18),
                    SizedBox(width: 8),
                    Text('Need Direct NEFT / RTGS Bank Details?', style: TextStyle(color: AppColors.ink700, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
                Icon(_showBankDetails ? Icons.expand_less : Icons.expand_more, color: AppColors.ink500),
              ],
            ),
          ),
        ),
        if (_showBankDetails)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: AppColors.surface100, borderRadius: BorderRadius.circular(12)),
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
          Text(label, style: const TextStyle(color: AppColors.ink500, fontSize: 13)),
          Row(
            children: [
              Text(val, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.ink900)),
              if (isCopy) ...[
                const SizedBox(width: 8),
                BouncingButton(
                  onTap: () => _showToast('Copied to clipboard'),
                  child: const Icon(Icons.content_copy, size: 16, color: AppColors.brand700),
                )
              ]
            ],
          )
        ],
      ),
    );
  }

  Widget _buildPaymentHistory() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface0,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8)]
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: const [
                  Icon(Icons.history, color: AppColors.brand700, size: 20),
                  SizedBox(width: 8),
                  Text('Payment History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink900)),
                ],
              ),
              Text('${_invoices.length} Receipts', style: const TextStyle(color: AppColors.ink500, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterTab('all', 'All'),
                const SizedBox(width: 8),
                _buildFilterTab('rent', 'Rent & Mess'),
                const SizedBox(width: 8),
                _buildFilterTab('deposit', 'Security Deposit'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_invoices.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: Center(child: Text('No invoices yet', style: TextStyle(color: AppColors.ink500))),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _invoices.length,
              itemBuilder: (context, index) {
                final inv = _invoices[index];
                final bool isPaid = inv['status'] == 'paid';
                final dueAmt = inv['amount_due'];
                final month = inv['month_year'];
                
                String dueDateStr = 'Unknown';
                if (inv['due_date'] != null) {
                  dueDateStr = DateFormat('dd MMM yyyy').format(DateTime.parse(inv['due_date']));
                }

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: isPaid ? AppColors.mint100 : AppColors.pink100,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isPaid ? Icons.check_circle : Icons.warning_rounded, 
                          color: isPaid ? AppColors.brand700 : AppColors.statusDanger,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("$month Rent", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.ink900)),
                            const SizedBox(height: 2),
                            Text(isPaid ? "Paid via UPI" : "Due: $dueDateStr", style: const TextStyle(color: AppColors.ink500, fontSize: 11)),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text("₹$dueAmt", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppColors.ink900)),
                          const SizedBox(height: 4),
                          BouncingButton(
                            onTap: () => _showToast('Downloading receipt...'),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(color: AppColors.surface0, borderRadius: BorderRadius.circular(6), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 2)]),
                              child: Row(
                                children: const [
                                  Icon(Icons.receipt_long, size: 12, color: AppColors.brand700),
                                  SizedBox(width: 4),
                                  Text('PDF', style: TextStyle(color: AppColors.brand700, fontSize: 10, fontWeight: FontWeight.bold))
                                ],
                              ),
                            ),
                          )
                        ],
                      )
                    ],
                  ),
                );
              },
            )
        ],
      ),
    );
  }

  Widget _buildFilterTab(String id, String label) {
    bool isActive = _activeFilter == id;
    return BouncingButton(
      onTap: () => setState(() => _activeFilter = id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? AppColors.brand700 : AppColors.surface100,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isActive ? Colors.white : AppColors.ink700,
            fontWeight: isActive ? FontWeight.bold : FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}
