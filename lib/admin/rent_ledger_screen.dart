import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import '../core/motion.dart';
import '../main.dart'; // AppColors
import '../shared/admin_actions_bus.dart';
import '../shared/time_service.dart';
import '../shared/bouncing_button.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';
import '../shared/app_failure.dart';
import '../shared/app_error_handler.dart';

class RentLedgerScreen extends StatefulWidget {
  const RentLedgerScreen({super.key});

  @override
  State<RentLedgerScreen> createState() => _RentLedgerScreenState();
}

class _RentLedgerScreenState extends State<RentLedgerScreen> {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();
  final _actionState = LoadStateController();
  bool _financeBusy = false;
  bool _requiresFinanceRefresh = false;
  int _financeAmbiguityRevision = 0;
  bool get _financeDisabled =>
      _financeBusy || _requiresFinanceRefresh || !_loadState.hasLoaded;
  bool _isSaving = false;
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
    _loadState.dispose();
    _actionState.dispose();
    _refresh.dispose();
    _adminSub?.cancel();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  Future<T?> _showFinanceDialog<T>({required WidgetBuilder builder}) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = MotionDialogRoute<T>(
      context: context,
      builder: builder,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierColor:
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      barrierDismissible: true,
      useSafeArea: true,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    );
    final result = await navigator.push(route);
    // The pop result arrives before the closing animation removes the fields.
    // Keep their controllers alive until the route's widgets are disposed.
    await route.completed;
    return result;
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final month = DateFormat('MMMM yyyy').format(TimeService.now());
    _loadState.begin();
    final ambiguityAtStart = _financeAmbiguityRevision;
    try {
      // OPTIMIZATION: Run independent queries concurrently (was sequential ~2x latency)
      final results = await Future.wait([
        _supabase
            .from('profiles')
            .select(
              'id, name, avatar_url, room_no, bed_no, security_deposit, deposit_paid',
            )
            .inFilter('role', ['student', 'professional'])
            .not('room_no', 'is', null)
            .order('room_no')
            .timeout(const Duration(seconds: 15)),
        _supabase
            .from('rent_ledger')
            .select('id, resident_id, amount_due, amount_paid, status')
            .eq('month_year', month)
            .timeout(const Duration(seconds: 15)),
      ]);
      final profilesRes = results[0];
      final invoicesRes = results[1];
      final residents = List<Map<String, dynamic>>.from(profilesRes);
      final invoices = <String, Map<String, dynamic>>{};
      for (final invoice in (invoicesRes as List)) {
        final row = Map<String, dynamic>.from(invoice as Map);
        invoices[row['resident_id'].toString()] = row;
      }

      if (mounted) {
        setState(() {
          _currentMonthStr = month;
          if (ambiguityAtStart == _financeAmbiguityRevision) {
            _requiresFinanceRefresh = false;
          }
          _residents = residents;
          _currentMonthInvoices
            ..clear()
            ..addAll(invoices);
        });
        _loadState.succeed(empty: _residents.isEmpty);
      }
    } catch (e) {
      if (mounted) _loadState.fail(e);
    }
  }

  /// Broadcasts a rent update event to all listening clients via the shared bus.
  Future<void> _broadcastRentUpdate() async {
    await AdminActionsBus.instance.broadcast('rent_updated', {'user_id': '*'});
  }

  Future<void> _runFinanceAction(Future<void> Function() action) async {
    if (!mounted || _financeDisabled) return;
    setState(() => _financeBusy = true);
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() {
          _financeBusy = false;
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _markAsPaid(String recordId, String name) =>
      _runFinanceAction(() => _markAsPaidImpl(recordId, name));

  Future<void> _editFinances(
    String residentId,
    String name,
    String recordId,
    num currentRent,
    int currentDeposit,
    bool currentDepositPaid,
  ) => _runFinanceAction(
    () => _editFinancesImpl(
      residentId,
      name,
      recordId,
      currentRent,
      currentDeposit,
      currentDepositPaid,
    ),
  );

  Future<void> _generateInvoiceForUser(String residentId, String name) =>
      _runFinanceAction(() => _generateInvoiceForUserImpl(residentId, name));

  Future<void> _generateAllMissingInvoices() =>
      _runFinanceAction(_generateAllMissingInvoicesImpl);

  Future<void> _saveFinances(
    Future<dynamic> Function() write,
    String successMessage,
  ) async {
    if (!mounted) return;
    setState(() => _isSaving = true);
    _actionState.begin();
    try {
      await write().timeout(const Duration(seconds: 15));
    } catch (e) {
      if (!mounted) return;
      _actionState.fail(e);
      if (AppFailure.from(e).isConnectionFailure) {
        setState(() {
          _requiresFinanceRefresh = true;
          _financeAmbiguityRevision++;
        });
      }
      showActionFailure(
        context,
        e,
        fallback: 'Could not save rent changes. Check the amounts.',
      );
      return;
    }
    if (!mounted) return;
    _actionState.succeed();
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(successMessage)));
    await _fetchData();
    // The write is confirmed. Notification errors must not ask for a second write.
    try {
      await _broadcastRentUpdate();
    } catch (e) {
      reportAppError(e, source: 'Rent update notification');
    }
  }

  Future<void> _markAsPaidImpl(String recordId, String name) => _saveFinances(
    () => _supabase.rpc('mark_rent_paid', params: {'invoice_id': recordId}),
    'Marked rent for $name as Paid!',
  );

  Future<void> _editFinancesImpl(
    String residentId,
    String name,
    String recordId,
    num currentRent,
    int currentDeposit,
    bool currentDepositPaid,
  ) async {
    final rentController = TextEditingController(text: currentRent.toString());
    final depositController = TextEditingController(
      text: currentDeposit.toString(),
    );
    bool isDepositPaid = currentDepositPaid;

    final bool? confirm = await _showFinanceDialog<bool>(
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
                    decoration: const InputDecoration(
                      labelText: 'Monthly Rent (₹)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: depositController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Security Deposit (₹)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    title: Text(
                      'Deposit Paid?',
                      style: TextStyle(fontSize: 14),
                    ),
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
                MotionPress(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text('Cancel'),
                  ),
                ),
                MotionPress(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ThemeColors.brand700,
                      foregroundColor: Colors.white,
                    ),
                    child: Text('Save'),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    // The closing fields are disposed before their controllers are released.
    final newRent = num.tryParse(rentController.text);
    final newDeposit = int.tryParse(depositController.text);
    rentController.dispose();
    depositController.dispose();

    if (confirm == true && mounted) {
      if (newRent != null &&
          newDeposit != null &&
          newRent.isFinite &&
          newRent >= 0 &&
          newDeposit >= 0) {
        await _saveFinances(
          () => _supabase.rpc(
            'update_resident_finances',
            params: {
              'target_resident_id': residentId,
              'target_invoice_id': recordId,
              'rent_amount': newRent,
              'deposit_amount': newDeposit,
              'deposit_is_paid': isDepositPaid,
            },
          ),
          'Updated finances for $name!',
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter valid non-negative rent and deposit amounts.'),
          ),
        );
      }
    }
  }

  Future<void> _generateInvoiceForUserImpl(
    String residentId,
    String name,
  ) async {
    final amountController = TextEditingController(text: '8500');
    final dueDate = TimeService.now().add(const Duration(days: 7));

    final bool? confirm = await _showFinanceDialog<bool>(
      builder: (context) {
        return AlertDialog(
          title: Text('Generate Invoice for $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Month: $_currentMonthStr',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Amount (₹)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel'),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                ),
                child: Text('Generate'),
              ),
            ),
          ],
        );
      },
    );

    // Read the amount after the route completes and before releasing the controller.
    final genAmount = num.tryParse(amountController.text);
    amountController.dispose();

    if (confirm == true && mounted) {
      if (genAmount == null || !genAmount.isFinite || genAmount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
        return;
      }
      await _saveFinances(
        () => _supabase.from('rent_ledger').insert({
          'resident_id': residentId,
          'month_year': _currentMonthStr,
          'amount_due': genAmount,
          'amount_paid': 0,
          'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
          'status': 'pending',
        }),
        'Generated invoice for $name!',
      );
    }
  }

  Future<void> _generateAllMissingInvoicesImpl() async {
    final amountController = TextEditingController(text: '8500');
    final dueDate = TimeService.now().add(const Duration(days: 7));

    final missingResidents = _residents
        .where((r) => !_currentMonthInvoices.containsKey(r['id']))
        .toList();
    if (missingResidents.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'All residents already have an invoice for this month!',
            ),
          ),
        );
      }
      amountController.dispose();
      return;
    }

    final bool? confirm = await _showFinanceDialog<bool>(
      builder: (context) {
        return AlertDialog(
          title: Text('Generate Missing Invoices'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'This will generate invoices for ${missingResidents.length} residents who don\'t have one for $_currentMonthStr.',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Default Amount (₹)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel'),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                ),
                child: Text('Generate All'),
              ),
            ),
          ],
        );
      },
    );

    final bulkAmount = num.tryParse(amountController.text);
    amountController.dispose();

    if (confirm == true && mounted) {
      if (bulkAmount == null || !bulkAmount.isFinite || bulkAmount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
        return;
      }
      final inserts = [
        for (final resident in missingResidents)
          {
            'resident_id': resident['id'],
            'month_year': _currentMonthStr,
            'amount_due': bulkAmount,
            'amount_paid': 0,
            'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
            'status': 'pending',
          },
      ];
      await _saveFinances(
        () => _supabase
            .from('rent_ledger')
            .upsert(
              inserts,
              onConflict: 'resident_id,month_year',
              ignoreDuplicates: true,
            ),
        'Generated ${inserts.length} invoices!',
      );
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
    final Map<String, Map<String, List<Map<String, dynamic>>>> floorRoomMap =
        {};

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
      body: LoadStateView(
        state: _loadState,
        onRetry: _fetchData,
        loadingLabel: 'Loading rent ledger…',
        empty: AppEmptyState(
          title: 'No assigned residents found.',
          onAction: _fetchData,
          actionLabel: 'Refresh',
        ),
        child: Column(
          children: [
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _requiresFinanceRefresh
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          const Text(
                            'Refresh the ledger to confirm the last result before making another change.',
                            textAlign: TextAlign.center,
                          ),
                          MotionPress(
                            child: TextButton(
                              onPressed: _fetchData,
                              child: const Text('Refresh ledger'),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _isSaving
                  ? ListenableBuilder(
                      listenable: _actionState,
                      builder: (context, child) => Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _actionState.isSlow
                              ? 'Saving is taking longer than expected. Please wait before trying again.'
                              : 'Saving rent changes…',
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _fetchData,
                color: ThemeColors.brand700,
                child: CustomScrollView(
                  semanticChildCount: sortedFloors.length,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 160),
                      sliver: MotionSliverList<String>(
                        items: sortedFloors,
                        itemKey: (floor) => floor,
                        itemBuilder: (context, floor, floorIndex) {
                          final rooms = floorRoomMap[floor]!;
                          final sortedRooms = rooms.keys.toList()..sort();

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(
                                  top: 16,
                                  bottom: 8,
                                  left: 4,
                                ),
                                child: Text(
                                  floor,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: ThemeColors.brand700,
                                  ),
                                ),
                              ),
                              ...sortedRooms.indexed.map((entry) {
                                final (roomIndex, room) = entry;
                                final residentsInRoom = rooms[room]!;
                                return MotionEntrance(
                                  key: ValueKey(room),
                                  index: roomIndex,
                                  child: Card(
                                    margin: const EdgeInsets.only(bottom: 16),
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      side: BorderSide(
                                        color: ThemeColors.isDark
                                            ? const Color(0xFF26322D)
                                            : ThemeColors.surfaceContainer,
                                      ),
                                    ),
                                    color: ThemeColors.cardColor,
                                    child: MotionSwitcher(
                                      animateSize: true,
                                      retainOutgoing: false,
                                      child: Column(
                                        key: ValueKey(
                                          residentsInRoom
                                              .map((resident) => resident['id'])
                                              .join(','),
                                        ),
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: ThemeColors.isDark
                                                  ? const Color(0xFF141C18)
                                                  : ThemeColors.surface,
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                    top: Radius.circular(16),
                                                  ),
                                              border: Border(
                                                bottom: BorderSide(
                                                  color: ThemeColors.isDark
                                                      ? const Color(0xFF26322D)
                                                      : ThemeColors
                                                            .surfaceContainer,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              'Room $room',
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: ThemeColors.ink700,
                                              ),
                                            ),
                                          ),
                                          ...residentsInRoom.map(
                                            (resident) =>
                                                _buildResidentRow(resident),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: MotionEntrance(
        index: 3,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 86.0),
          child: BouncingButton(
            onTap: _financeDisabled ? null : _generateAllMissingInvoices,
            child: FloatingActionButton.extended(
              onPressed: null, // Disabled so BouncingButton handles the tap
              icon: const Icon(Icons.receipt_long),
              label: const Text('Generate Missing Invoices'),
              backgroundColor: ThemeColors.brand700,
              foregroundColor: Colors.white,
            ),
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
                ? Text(
                    name.isNotEmpty ? name.substring(0, 1).toUpperCase() : '?',
                    style: TextStyle(
                      color: ThemeColors.brand700,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: ThemeColors.ink900,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      'Bed $bedNo',
                      style: TextStyle(color: ThemeColors.ink500, fontSize: 12),
                    ),
                    SizedBox(width: 8),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: depositPaid
                            ? ThemeColors.mint100
                            : ThemeColors.pink100,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Dep: ₹$deposit ${depositPaid ? '(Paid)' : '(Unpaid)'}',
                        style: TextStyle(
                          color: depositPaid
                              ? ThemeColors.brand700
                              : ThemeColors.statusDanger,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          MotionSwitcher(
            retainOutgoing: false,
            child: !hasInvoice
                ? BouncingButton(
                    onTap: _financeDisabled
                        ? null
                        : () => _generateInvoiceForUser(residentId, name),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: ThemeColors.surfaceContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Add Rent',
                        style: TextStyle(
                          color: ThemeColors.ink700,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '₹$amount',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: ThemeColors.ink900,
                            ),
                          ),
                          const SizedBox(width: 4),
                          MotionPress(
                            enabled: !_financeDisabled,
                            child: InkWell(
                              onTap: _financeDisabled
                                  ? null
                                  : () => _editFinances(
                                      residentId,
                                      name,
                                      invoice['id'].toString(),
                                      amount,
                                      deposit,
                                      depositPaid,
                                    ),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: EdgeInsets.all(4.0),
                                child: Icon(
                                  Icons.edit,
                                  size: 16,
                                  color: ThemeColors.brand700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      MotionSwitcher(
                        retainOutgoing: false,
                        child: isPaid
                            ? Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ThemeColors.mint100,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'PAID',
                                  style: TextStyle(
                                    color: ThemeColors.brand700,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 10,
                                  ),
                                ),
                              )
                            : MotionPress(
                                enabled: !_financeDisabled,
                                child: InkWell(
                                  onTap: _financeDisabled
                                      ? null
                                      : () => _markAsPaid(
                                          invoice['id'].toString(),
                                          name,
                                        ),
                                  borderRadius: BorderRadius.circular(4),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ThemeColors.pink100,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'MARK PAID',
                                      style: TextStyle(
                                        color: ThemeColors.statusDanger,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
