import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import 'main.dart'; // AppColors
import 'time_service.dart';
import 'bouncing_button.dart';

class RentLedgerScreen extends StatefulWidget {
  const RentLedgerScreen({super.key});

  @override
  State<RentLedgerScreen> createState() => _RentLedgerScreenState();
}

class _RentLedgerScreenState extends State<RentLedgerScreen> {
  final _supabase = Supabase.instance.client;
  bool _isLoading = true;
  
  List<Map<String, dynamic>> _residents = [];
  final Map<String, Map<String, dynamic>> _currentMonthInvoices = {};
  late String _currentMonthStr;
  
  @override
  void initState() {
    super.initState();
    _currentMonthStr = DateFormat('MMMM yyyy').format(TimeService.now());
    _fetchData();
  }
  
  Future<void> _fetchData() async {
    setState(() => _isLoading = true);
    try {
      // 1. Fetch all residents
      final profilesRes = await _supabase
          .from('profiles')
          .select()
          .eq('role', 'student')
          .not('room_no', 'is', null)
          .order('room_no');
          
      // 2. Fetch current month invoices
      final invoicesRes = await _supabase
          .from('rent_ledger')
          .select()
          .eq('month_year', _currentMonthStr);
          
      if (mounted) {
        setState(() {
          _residents = List<Map<String, dynamic>>.from(profilesRes);
          
          _currentMonthInvoices.clear();
          for (var invoice in (invoicesRes as List)) {
            _currentMonthInvoices[invoice['resident_id']] = invoice as Map<String, dynamic>;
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

  Future<void> _broadcastRentUpdate() async {
    final channel = _supabase.channel('admin_actions');
    channel.subscribe((status, error) async {
      if (status == RealtimeSubscribeStatus.subscribed) {
        await channel.sendBroadcastMessage(
          event: 'rent_updated',
          payload: {'user_id': '*'},
        );
      }
    });
  }

  Future<void> _markAsPaid(String recordId, String name) async {
    try {
      await _supabase.from('rent_ledger').update({
        'status': 'paid'
      }).eq('id', recordId);
      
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

  Future<void> _editFinances(String residentId, String name, String recordId, int currentRent, int currentDeposit, bool currentDepositPaid) async {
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
                    title: const Text('Deposit Paid?', style: TextStyle(fontSize: 14)),
                    contentPadding: EdgeInsets.zero,
                    value: isDepositPaid,
                    activeThumbColor: AppColors.brand700,
                    onChanged: (val) {
                      setDialogState(() {
                        isDepositPaid = val;
                      });
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand700, foregroundColor: Colors.white),
                  child: const Text('Save'),
                ),
              ],
            );
          }
        );
      }
    );

    if (confirm == true) {
      final newRent = int.tryParse(rentController.text);
      final newDeposit = int.tryParse(depositController.text);
      
      if (newRent != null && newDeposit != null) {
        setState(() => _isLoading = true);
        try {
          if (newRent != currentRent) {
            await _supabase.from('rent_ledger').update({'amount_due': newRent}).eq('id', recordId);
          }
          if (newDeposit != currentDeposit || isDepositPaid != currentDepositPaid) {
            await _supabase.from('profiles').update({
              'security_deposit': newDeposit,
              'deposit_paid': isDepositPaid,
            }).eq('id', residentId);
          }
          await _fetchData();
          await _broadcastRentUpdate();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Updated finances for $name!')));
          }
        } catch (e) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
          setState(() => _isLoading = false);
        }
      }
    }
  }

  Future<void> _generateInvoiceForUser(String residentId, String name) async {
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
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand700, foregroundColor: Colors.white),
              child: const Text('Generate'),
            ),
          ],
        );
      }
    );
    
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        final amount = int.tryParse(amountController.text) ?? 8500;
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
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _generateAllMissingInvoices() async {
    final amountController = TextEditingController(text: '8500');
    final dueDate = TimeService.now().add(const Duration(days: 7));
    
    final missingResidents = _residents.where((r) => !_currentMonthInvoices.containsKey(r['id'])).toList();
    if (missingResidents.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('All residents already have an invoice for this month!')));
      return;
    }

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Generate Missing Invoices'),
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
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.brand700, foregroundColor: Colors.white),
              child: const Text('Generate All'),
            ),
          ],
        );
      }
    );
    
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        final amount = int.tryParse(amountController.text) ?? 8500;
        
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
        
        await _supabase.from('rent_ledger').insert(inserts);
        await _fetchData();
        await _broadcastRentUpdate();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Generated ${inserts.length} invoices!')));
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
        setState(() => _isLoading = false);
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
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        backgroundColor: AppColors.surface0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Rent Ledger', style: TextStyle(color: AppColors.ink900, fontWeight: FontWeight.bold, fontSize: 18)),
            Text(_currentMonthStr, style: const TextStyle(color: AppColors.ink500, fontSize: 12)),
          ],
        ),
        iconTheme: const IconThemeData(color: AppColors.ink900),
        elevation: 1,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: AppColors.brand700),
            onPressed: _fetchData,
          )
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.brand700))
          : _residents.isEmpty
              ? const Center(child: Text("No residents found."))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: sortedFloors.length,
                  itemBuilder: (context, floorIndex) {
                    final floor = sortedFloors[floorIndex];
                    final rooms = floorRoomMap[floor]!;
                    final sortedRooms = rooms.keys.toList()..sort();
                    
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 8, left: 4),
                          child: Text(
                            floor,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.brand700),
                          ),
                        ),
                        ...sortedRooms.map((room) {
                          final residentsInRoom = rooms[room]!;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 16),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(color: AppColors.surfaceContainer),
                            ),
                            color: Colors.white,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  decoration: const BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                                    border: Border(bottom: BorderSide(color: AppColors.surfaceContainer)),
                                  ),
                                  child: Text(
                                    'Room $room',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink700),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _generateAllMissingInvoices,
        icon: const Icon(Icons.receipt_long),
        label: const Text('Generate Missing Invoices'),
        backgroundColor: AppColors.brand700,
        foregroundColor: Colors.white,
      ),
    );
  }
  
  Widget _buildResidentRow(Map<String, dynamic> resident) {
    final residentId = resident['id'];
    final name = resident['name'] ?? 'Unknown';
    final avatarUrl = resident['avatar_url'];
    final bedNo = resident['bed_no'] ?? 'N/A';
    
    final invoice = _currentMonthInvoices[residentId];
    final bool hasInvoice = invoice != null;
    final bool isPaid = hasInvoice && invoice['status'] == 'paid';
    final int amount = hasInvoice ? invoice['amount_due'] : 0;
    
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            backgroundColor: AppColors.mint100,
            radius: 20,
            backgroundImage: avatarUrl != null ? NetworkImage(avatarUrl) : null,
            child: avatarUrl == null 
              ? Text(name.substring(0, 1).toUpperCase(), style: const TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold))
              : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppColors.ink900)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text('Bed $bedNo', style: const TextStyle(color: AppColors.ink500, fontSize: 12)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: (resident['deposit_paid'] == true) ? AppColors.mint100 : AppColors.pink100, borderRadius: BorderRadius.circular(4)),
                      child: Text('Dep: ₹${resident['security_deposit'] ?? 10000} ${(resident['deposit_paid'] == true) ? '(Paid)' : '(Unpaid)'}', style: TextStyle(color: (resident['deposit_paid'] == true) ? AppColors.brand700 : AppColors.statusDanger, fontSize: 10, fontWeight: FontWeight.bold)),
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
                  color: AppColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text('Add Rent', style: TextStyle(color: AppColors.ink700, fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('₹$amount', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppColors.ink900)),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () => _editFinances(residentId, name, invoice['id'], amount, resident['security_deposit'] ?? 10000, resident['deposit_paid'] ?? false),
                      borderRadius: BorderRadius.circular(12),
                      child: const Padding(
                        padding: EdgeInsets.all(4.0),
                        child: Icon(Icons.edit, size: 16, color: AppColors.brand700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (isPaid)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: AppColors.mint100, borderRadius: BorderRadius.circular(4)),
                    child: const Text('PAID', style: TextStyle(color: AppColors.brand700, fontWeight: FontWeight.bold, fontSize: 10)),
                  )
                else
                  InkWell(
                    onTap: () => _markAsPaid(invoice['id'], name),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.pink100, borderRadius: BorderRadius.circular(4)),
                      child: const Text('MARK PAID', style: TextStyle(color: AppColors.statusDanger, fontWeight: FontWeight.bold, fontSize: 10)),
                    ),
                  ),
              ],
            )
        ],
      ),
    );
  }
}
