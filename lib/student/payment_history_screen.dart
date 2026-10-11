import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors, isBlackAndWhiteTheme
import '../shared/bouncing_button.dart';
import '../shared/frosted_glass_card.dart';
import 'payments/payments_models.dart';
import 'payments/widgets/receipt_dialog.dart';

class PaymentHistoryScreen extends StatefulWidget {
  const PaymentHistoryScreen({super.key});

  @override
  State<PaymentHistoryScreen> createState() => _PaymentHistoryScreenState();
}

class _PaymentHistoryScreenState extends State<PaymentHistoryScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  List<Map<String, dynamic>> _invoices = [];
  Map<String, dynamic>? _profile;
  String _activeFilter = 'all';

  @override
  void initState() {
    super.initState();
    _fetchInvoices();
  }

  Future<void> _fetchInvoices() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final user = _supabase.auth.currentUser;
    if (user != null) {
      try {
        final results = await Future.wait([
          _supabase.from('rent_ledger')
              .select('id, status, amount_due, amount_paid, month_year, due_date, created_at')
              .eq('resident_id', user.id)
              .order('created_at', ascending: false),
          _supabase.from('profiles')
              .select('name, room_no, bed_no, deposit_paid, security_deposit')
              .eq('id', user.id)
              .maybeSingle(),
        ]);
            
        if (mounted) {
          final rawInvoices = List<Map<String, dynamic>>.from(results[0] as List? ?? []);
          final profile = results[1] as Map<String, dynamic>?;
          final invoicesList = rawInvoices.map((inv) => {...inv, 'type': 'rent'}).toList();

          if (profile != null && profile['security_deposit'] != null) {
            final depositAmt = (profile['security_deposit'] as num?) ?? 0;
            final isPaid = profile['deposit_paid'] == true;
            invoicesList.add({
              'id': 'DEP-${user.id.substring(0, math.min(8, user.id.length))}',
              'status': isPaid ? 'paid' : 'pending',
              'amount_due': depositAmt,
              'amount_paid': isPaid ? depositAmt : 0,
              'month_year': 'Security Deposit',
              'due_date': null,
              'created_at': null,
              'type': 'deposit',
            });
          }

          setState(() {
            _invoices = invoicesList;
            _profile = profile;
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


  @override
  Widget build(BuildContext context) {
    List<Map<String, dynamic>> filteredInvoices = _invoices;
    if (_activeFilter == 'rent') {
      filteredInvoices = _invoices.where((inv) => inv['type'] != 'deposit').toList();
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
                        final invoice = RentInvoice.fromJson(inv);
                        final bool isPaid = invoice.isPaid;
                        final num dueAmt = invoice.displayAmount;
                        final month = inv['month_year'] ?? 'Unknown';
                        final bool isDeposit = inv['type'] == 'deposit';
                        
                        String dueDateStr = 'Unknown';
                        if (inv['due_date'] != null) {
                          final parsedDate = DateTime.tryParse(inv['due_date'].toString());
                          if (parsedDate != null) {
                            dueDateStr = DateFormat('dd MMM yyyy').format(parsedDate);
                          }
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
                                      Text(isDeposit ? "Security Deposit" : "$month Rent", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900)),
                                      const SizedBox(height: 4),
                                      Text(isPaid ? "Paid" : (isDeposit ? "Refundable Deposit" : "Due: $dueDateStr"), style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(Money.format(dueAmt), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900)),
                                    const SizedBox(height: 6),
                                    BouncingButton(
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        ReceiptDialog.show(
                                          context,
                                          invoice: RentInvoice.fromJson(inv),
                                          profile: ResidentProfile.fromJson(_profile),
                                        );
                                      },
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
