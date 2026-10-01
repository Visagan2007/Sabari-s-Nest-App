import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors, isBlackAndWhiteTheme
import '../shared/bouncing_button.dart';
import '../shared/frosted_glass_card.dart';

class PaymentHistoryScreen extends StatefulWidget {
  const PaymentHistoryScreen({super.key});

  @override
  State<PaymentHistoryScreen> createState() => _PaymentHistoryScreenState();
}

class _PaymentHistoryScreenState extends State<PaymentHistoryScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _invoices = [];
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
            .select('status, amount_due, amount_paid, month_year, due_date, created_at')
            .eq('resident_id', user.id)
            .order('created_at', ascending: false);
            
        if (mounted) {
          setState(() {
            _invoices = List<Map<String, dynamic>>.from(res);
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
    List<Map<String, dynamic>> filteredInvoices = _invoices;
    if (_activeFilter == 'rent') {
      filteredInvoices = _invoices.where((inv) => inv['type'] != 'deposit').toList(); // Assuming rent/mess is not deposit
    } else if (_activeFilter == 'deposit') {
      filteredInvoices = _invoices.where((inv) => inv['type'] == 'deposit').toList();
    }

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 1,
        shadowColor: Colors.black.withValues(alpha: 0.2),
        iconTheme: IconThemeData(color: ThemeColors.brand700),
        title: Text('Payment History', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: ThemeColors.ink900)),
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('All Transactions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                      Text('${filteredInvoices.length} Receipts', style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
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
                  const SizedBox(height: 24),
                  if (filteredInvoices.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32.0),
                      child: Center(
                        child: Text('No invoices found', style: TextStyle(color: ThemeColors.ink500, fontSize: 14)),
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filteredInvoices.length,
                      itemBuilder: (context, index) {
                        final inv = filteredInvoices[index];
                        final bool isPaid = inv['status'] == 'paid';
                        final dueAmt = inv['amount_due'];
                        final month = inv['month_year'] ?? 'Unknown';
                        
                        String dueDateStr = 'Unknown';
                        if (inv['due_date'] != null) {
                          dueDateStr = DateFormat('dd MMM yyyy').format(DateTime.parse(inv['due_date']));
                        }

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: FrostedGlassCard(
                            padding: const EdgeInsets.all(16),
                            borderRadius: 16,
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: isPaid ? ThemeColors.mint100.withValues(alpha: ThemeColors.isDark ? 0.2 : 1.0) : ThemeColors.pink100.withValues(alpha: ThemeColors.isDark ? 0.2 : 1.0),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    isPaid ? Icons.check_circle : Icons.warning_rounded, 
                                    color: isPaid ? (ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700) : ThemeColors.statusDanger,
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text("$month Rent", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900)),
                                      const SizedBox(height: 4),
                                      Text(isPaid ? "Paid via UPI" : "Due: $dueDateStr", style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text("₹$dueAmt", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                                    const SizedBox(height: 6),
                                    BouncingButton(
                                      onTap: () => _showToast('Downloading receipt...'),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.1) : ThemeColors.surface0, 
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: ThemeColors.isDark ? Colors.white.withValues(alpha: 0.2) : Colors.transparent),
                                          boxShadow: ThemeColors.isDark ? [] : [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)]
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(Icons.receipt_long, size: 14, color: ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700),
                                            SizedBox(width: 6),
                                            Text('PDF', style: TextStyle(color: ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700, fontSize: 11, fontWeight: FontWeight.bold))
                                          ],
                                        ),
                                      ),
                                    )
                                  ],
                                )
                              ],
                            ),
                          ),
                        );
                      },
                    )
                ],
              ),
            ),
    );
  }

  Widget _buildFilterTab(String id, String label) {
    bool isActive = _activeFilter == id;
    return BouncingButton(
      onTap: () => setState(() => _activeFilter = id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: isActive 
              ? (ThemeColors.isDark ? ThemeColors.mint500 : ThemeColors.brand700) 
              : (ThemeColors.isDark ? Colors.white.withValues(alpha: 0.1) : ThemeColors.surface100),
          borderRadius: BorderRadius.circular(20),
          border: ThemeColors.isDark && !isActive ? Border.all(color: Colors.white.withValues(alpha: 0.2)) : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isActive 
                ? (ThemeColors.isDark ? Colors.black : Colors.white) 
                : ThemeColors.ink700,
            fontWeight: isActive ? FontWeight.bold : FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
