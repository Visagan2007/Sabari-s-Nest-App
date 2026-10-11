import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart'; // AppColors
import '../shared/admin_actions_bus.dart';
import '../shared/time_service.dart';
import '../shared/bouncing_button.dart';
import '../shared/refresh_coordinator.dart';

class RentLedgerScreen extends StatefulWidget {
  const RentLedgerScreen({super.key});

  @override
  State<RentLedgerScreen> createState() => _RentLedgerScreenState();
}

class _RentLedgerScreenState extends State<RentLedgerScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  late final _refresh = RefreshCoordinator(_loadData);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;
  
  List<Map<String, dynamic>> _residents = [];
  final Map<String, Map<String, dynamic>> _currentMonthInvoices = {};
  late String _currentMonthStr;
  
  @override
  void initState() {
    super.initState();
    _currentMonthStr = DateFormat('MMMM yyyy').format(TimeService.now());
    _fetchData();
    _setupRealtime();
  }

  void _setupRealtime() {
    _adminSub = AdminActionsBus.instance.on('rent_updated').listen((_) {
      _refresh.schedule();
    });

    _realtimeChannel = _supabase
        .channel('admin_rent_ledger_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          callback: (_) {
            _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            _refresh.schedule();
          }
        });
  }

  @override
  void dispose() {
    _refresh.dispose();
    _adminSub?.cancel();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }
  
  Future<void> _fetchData() => _refresh.refresh();

  Future<void> _loadData() async {
    if (!mounted) return;
    if (_residents.isEmpty) setState(() => _isLoading = true);
    try {
      // OPTIMIZATION: Run independent queries concurrently (was sequential ~2x latency)
      final results = await Future.wait([
        _supabase
            .from('profiles')
            .select('id, name, avatar_url, room_no, bed_no, security_deposit, deposit_paid')
            .inFilter('role', ['student', 'professional'])
            .not('room_no', 'is', null)
            .order('room_no'),
        _supabase
            .from('rent_ledger')
            .select('id, resident_id, amount_due, amount_paid, status')
            .eq('month_year', _currentMonthStr),
      ]);
      final profilesRes = results[0];
      final invoicesRes = results[1];
          
      if (mounted) {
        setState(() {
          _residents = List<Map<String, dynamic>>.from(profilesRes);
          
          _currentMonthInvoices.clear();
          for (var invoice in (invoicesRes as List)) {
            _currentMonthInvoices[invoice['resident_id'].toString()] = invoice as Map<String, dynamic>;
          }
        });
      }
    } catch (e) {
      debugPrint('Error fetching rent data: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Broadcasts a rent update event to all listening clients via the shared bus.
  Future<void> _broadcastRentUpdate() async {
    await AdminActionsBus.instance.broadcast('rent_updated', {'user_id': '*'});
  }

  Future<void> _markAsPaid(String recordId, String name) async {
    try {
      await _supabase.rpc('mark_rent_paid', params: {'invoice_id': recordId});
      
      await _fetchData();
      await _broadcastRentUpdate();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Marked rent for $name as Paid!')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _editFinances(String residentId, String name, String recordId, num currentRent, int currentDeposit, bool currentDepositPaid) async {
    final rentController = TextEditingController(text: currentRent.toString());
    final depositController = TextEditingController(text: currentDeposit.toString());
    bool isDepositPaid = currentDepositPaid;

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('Edit Finances for $name'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: rentController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Monthly Rent (₹)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: depositController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Security Deposit (₹)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: Text('Deposit Paid?', style: TextStyle(fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    value: isDepositPaid,
                    activeThumbColor: ThemeColors.brand700,
                    onChanged: (val) {
                      setDialogState(() {
                        isDepositPaid = val;
                      });
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.brand700, foregroundColor: Colors.white),
                  child: Text('Save'),
                ),
              ],
            );
          }
        );
      }
    );

    // CRITICAL FIX: Capture values BEFORE disposing — reading .text after
    // dispose throws and leaks the controller on cancel paths.
    final newRent = num.tryParse(rentController.text);
    final newDeposit = int.tryParse(depositController.text);
    rentController.dispose();
    depositController.dispose();

    if (confirm == true && mounted) {
      
      if (newRent != null && newDeposit != null && newRent.isFinite && newRent >= 0 && newDeposit >= 0) {
        setState(() => _isLoading = true);
        try {
          await _supabase.rpc('update_resident_finances', params: {
            'target_resident_id': residentId,
            'target_invoice_id': recordId,
            'rent_amount': newRent,
            'deposit_amount': newDeposit,
            'deposit_is_paid': isDepositPaid,
          });
          await _fetchData();
          await _broadcastRentUpdate();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Updated finances for $name!')));
          }
        } catch (e) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
          if (mounted) setState(() => _isLoading = false);
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter valid non-negative rent and deposit amounts.')),
        );
      }
    }
  }

  Future<void> _generateInvoiceForUser(String residentId, String name) async {
    if (_isLoading) return;
    final amountController = TextEditingController(text: '8500');
    final dueDate = TimeService.now().add(const Duration(days: 7));
    
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Generate Invoice for $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Month: $_currentMonthStr', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Amount (₹)', border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.brand700, foregroundColor: Colors.white),
              child: Text('Generate'),
            ),
          ],
        );
      }
    );

    // Read amount BEFORE disposing — amountController.text after dispose throws.
    final genAmount = num.tryParse(amountController.text);
    amountController.dispose();

    if (confirm == true && mounted) {
      if (!mounted) return;
      setState(() => _isLoading = true);
      try {
        final amount = genAmount;
        if (amount == null || !amount.isFinite || amount < 0) throw FormatException('Enter a valid non-negative amount');
        await _supabase.from('rent_ledger').insert({
          'resident_id': residentId,
          'month_year': _currentMonthStr,
          'amount_due': amount,
          'amount_paid': 0,
          'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
          'status': 'pending',
        });
        await _fetchData();
        await _broadcastRentUpdate();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Generated invoice for $name!')));
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _generateAllMissingInvoices() async {
    if (_isLoading) return;
    final amountController = TextEditingController(text: '8500');
    final dueDate = TimeService.now().add(const Duration(days: 7));
    
    final missingResidents = _residents.where((r) => !_currentMonthInvoices.containsKey(r['id'])).toList();
    if (missingResidents.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('All residents already have an invoice for this month!')));
      amountController.dispose();
      return;
    }

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Generate Missing Invoices'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('This will generate invoices for ${missingResidents.length} residents who don\'t have one for $_currentMonthStr.'),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Default Amount (₹)', border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: ThemeColors.brand700, foregroundColor: Colors.white),
              child: Text('Generate All'),
            ),
          ],
        );
      }
    );

    final bulkAmount = num.tryParse(amountController.text);
    amountController.dispose();

    if (confirm == true && mounted) {
      if (!mounted) return;
      setState(() => _isLoading = true);
      try {
        final amount = bulkAmount;
        if (amount == null || !amount.isFinite || amount < 0) throw FormatException('Enter a valid non-negative amount');
        
        List<Map<String, dynamic>> inserts = [];
        for (var p in missingResidents) {
          inserts.add({
            'resident_id': p['id'],
            'month_year': _currentMonthStr,
            'amount_due': amount,
            'amount_paid': 0,
            'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
            'status': 'pending',
          });
        }
        
        await _supabase.from('rent_ledger').upsert(inserts, onConflict: 'resident_id,month_year', ignoreDuplicates: true);
        await _fetchData();
        await _broadcastRentUpdate();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Generated ${inserts.length} invoices!')));
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  String _getFloorFromRoom(String roomNo) {
    if (roomNo.isEmpty) return 'Unknown';
    // Assume format like "101", "205", "G01"
    final firstChar = roomNo[0].toUpperCase();
    if (firstChar == 'G') return 'Ground Floor';
    if (int.tryParse(firstChar) != null) {
      return 'Floor $firstChar';
    }
    return 'Floor $firstChar';
  }

  @override
  Widget build(BuildContext context) {
    // Group residents by Floor, then by Room
    final Map<String, Map<String, List<Map<String, dynamic>>>> floorRoomMap = {};
    
    for (var resident in _residents) {
      final roomNo = resident['room_no']?.toString() ?? 'Unassigned';
      final floor = _getFloorFromRoom(roomNo);
      
      if (!floorRoomMap.containsKey(floor)) {
        floorRoomMap[floor] = {};
      }
      if (!floorRoomMap[floor]!.containsKey(roomNo)) {
        floorRoomMap[floor]![roomNo] = [];
      }
      floorRoomMap[floor]![roomNo]!.add(resident);
    }
    
    // Sort floors
    final sortedFloors = floorRoomMap.keys.toList()..sort();

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
          : _residents.isEmpty
              ? Center(child: Text("No residents found."))
              : RefreshIndicator(
                  onRefresh: _fetchData,
                  color: ThemeColors.brand700,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
                  itemCount: sortedFloors.length,
                  itemBuilder: (context, floorIndex) {
                    final floor = sortedFloors[floorIndex];
                    final rooms = floorRoomMap[floor]!;
                    final sortedRooms = rooms.keys.toList()..sort();
                    
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(top: 16, bottom: 8, left: 4),
                          child: Text(
                            floor,
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.brand700),
                          ),
                        ),
                        ...sortedRooms.map((room) {
                          final residentsInRoom = rooms[room]!;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 16),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(color: ThemeColors.isDark ? const Color(0xFF26322D) : ThemeColors.surfaceContainer),
                            ),
                            color: ThemeColors.cardColor,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: ThemeColors.isDark ? const Color(0xFF141C18) : ThemeColors.surface,
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                                    border: Border(bottom: BorderSide(color: ThemeColors.isDark ? const Color(0xFF26322D) : ThemeColors.surfaceContainer)),
                                  ),
                                  child: Text(
                                    'Room $room',
                                    style: TextStyle(fontWeight: FontWeight.bold, color: ThemeColors.ink700),
                                  ),
                                ),
                                ...residentsInRoom.map((resident) => _buildResidentRow(resident)),
                              ],
                            ),
                          );
                        }),
                      ],
                    );
                  },
                ),
              ),
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 86.0),
        child: BouncingButton(
          onTap: _generateAllMissingInvoices,
          child: FloatingActionButton.extended(
            onPressed: null, // Disabled so BouncingButton handles the tap
            icon: const Icon(Icons.receipt_long),
            label: const Text('Generate Missing Invoices'),
            backgroundColor: ThemeColors.brand700,
            foregroundColor: Colors.white,
          ),
        ),
      ),
    );
  }
  
  Widget _buildResidentRow(Map<String, dynamic> resident) {
    final residentId = resident['id'].toString();
    final name = resident['name']?.toString() ?? 'Unknown';
    final avatarUrl = resident['avatar_url']?.toString();
    final bedNo = resident['bed_no']?.toString() ?? 'N/A';
    final deposit = (resident['security_deposit'] as num?)?.toInt() ?? 10000;
    final depositPaid = resident['deposit_paid'] == true;
    
    final invoice = _currentMonthInvoices[residentId];
    final bool hasInvoice = invoice != null;
    final bool isPaid = hasInvoice && invoice['status'] == 'paid';
    final num amount = hasInvoice ? ((invoice['amount_due'] as num?) ?? 0) : 0;
    
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            backgroundColor: ThemeColors.mint100,
            radius: 20,
            backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
            child: avatarUrl == null 
              ? Text(name.isNotEmpty ? name.substring(0, 1).toUpperCase() : '?', style: TextStyle(color: ThemeColors.brand700, fontWeight: FontWeight.bold))
              : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text('Bed $bedNo', style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
                    SizedBox(width: 8),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: depositPaid ? ThemeColors.mint100 : ThemeColors.pink100, borderRadius: BorderRadius.circular(4)),
                      child: Text('Dep: ₹$deposit ${depositPaid ? '(Paid)' : '(Unpaid)'}', style: TextStyle(color: depositPaid ? ThemeColors.brand700 : ThemeColors.statusDanger, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          
          if (!hasInvoice)
            BouncingButton(
              onTap: () => _generateInvoiceForUser(residentId, name),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: ThemeColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('Add Rent', style: TextStyle(color: ThemeColors.ink700, fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('₹$amount', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900)),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () => _editFinances(residentId, name, invoice['id'].toString(), amount, deposit, depositPaid),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: EdgeInsets.all(4.0),
                        child: Icon(Icons.edit, size: 16, color: ThemeColors.brand700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (isPaid)
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: ThemeColors.mint100, borderRadius: BorderRadius.circular(4)),
                    child: Text('PAID', style: TextStyle(color: ThemeColors.brand700, fontWeight: FontWeight.bold, fontSize: 10)),
                  )
                else
                  InkWell(
                    onTap: () => _markAsPaid(invoice['id'].toString(), name),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: ThemeColors.pink100, borderRadius: BorderRadius.circular(4)),
                      child: Text('MARK PAID', style: TextStyle(color: ThemeColors.statusDanger, fontWeight: FontWeight.bold, fontSize: 10)),
                    ),
                  ),
              ],
            )
        ],
      ),
    );
  }
}
