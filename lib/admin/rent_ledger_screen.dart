import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

import '../core/motion.dart';
import '../core/app_theme.dart';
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
  final TextEditingController _searchController = TextEditingController();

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
  DateTime _selectedDate = TimeService.now();
  String get _currentMonthStr => DateFormat('MMMM yyyy').format(_selectedDate);
  bool get _isCurrentMonth {
    final now = TimeService.now();
    return _selectedDate.year == now.year && _selectedDate.month == now.month;
  }

  // Interactive filters
  String _searchQuery = '';
  String _selectedStatusFilter = 'all'; // 'all', 'pending', 'paid', 'unbilled'
  String _selectedFloor = 'All';

  // --- Floor Resolution Helpers ---
  static String getFloorForRoom(String? rawRoom) {
    if (rawRoom == null) return 'Unassigned';
    final room = rawRoom.trim().toUpperCase();
    if (room.isEmpty) return 'Unassigned';
    if (room.startsWith('F') || room.startsWith('1')) return '1st Floor';
    if (room.startsWith('S') || room.startsWith('2')) return '2nd Floor';
    if (room.startsWith('T') || room.startsWith('3')) return '3rd Floor';
    if (room.startsWith('G') || room.startsWith('0')) return 'Ground Floor';
    return 'Room $room';
  }

  static int getFloorRank(String floor) {
    if (floor.contains('Ground')) return 0;
    if (floor.contains('1')) return 1;
    if (floor.contains('2')) return 2;
    if (floor.contains('3')) return 3;
    if (floor.contains('4')) return 4;
    return 99;
  }

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
  }

  @override
  void dispose() {
    _searchController.dispose();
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

  void _changeMonth(int delta) {
    if (_financeDisabled) return;
    _loadState.reset();
    setState(() {
      _selectedDate = DateTime(
        _selectedDate.year,
        _selectedDate.month + delta,
        1,
      );
    });
    _fetchData();
  }

  void _resetToCurrentMonth() {
    if (_financeDisabled) return;
    _loadState.reset();
    setState(() {
      _selectedDate = TimeService.now();
    });
    _fetchData();
  }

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
    await route.completed;
    return result;
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final month = _currentMonthStr;
    _loadState.begin();
    final ambiguityAtStart = _financeAmbiguityRevision;
    try {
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
            .select(
              'id, resident_id, amount_due, amount_paid, status, created_at',
            )
            .eq('month_year', month)
            .order('created_at', ascending: false)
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

      if (!mounted || month != _currentMonthStr) return;
      setState(() {
        if (ambiguityAtStart == _financeAmbiguityRevision) {
          _requiresFinanceRefresh = false;
        }
        _residents = residents;
        _currentMonthInvoices
          ..clear()
          ..addAll(invoices);
      });
      _loadState.succeed(empty: _residents.isEmpty);
    } catch (e) {
      if (mounted && month == _currentMonthStr) _loadState.fail(e);
    }
  }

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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(successMessage),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    await _fetchData();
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
    final rentInitial = currentRent % 1 == 0
        ? currentRent.toInt().toString()
        : currentRent.toString();
    final depositInitial = currentDeposit.toString();

    final rentController = TextEditingController(text: rentInitial);
    final depositController = TextEditingController(text: depositInitial);
    bool isDepositPaid = currentDepositPaid;

    final bool? confirm = await _showFinanceDialog<bool>(
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: ThemeColors.isDark
                  ? const Color(0xFF1E2823)
                  : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: ThemeColors.borderCard, width: 1),
              ),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: ThemeColors.brand700.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.account_balance_wallet_rounded,
                      color: ThemeColors.brand700,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Edit Finances for $name',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink900,
                      ),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Update rent amount & security deposit details below:',
                    style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: rentController,
                    keyboardType: TextInputType.number,
                    style: TextStyle(
                      color: ThemeColors.ink900,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Monthly Rent (\u20B9)',
                      prefixText: '\u20B9 ',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: depositController,
                    keyboardType: TextInputType.number,
                    style: TextStyle(
                      color: ThemeColors.ink900,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Security Deposit (\u20B9)',
                      prefixText: '\u20B9 ',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.surfaceContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: SwitchListTile(
                        title: Text(
                          'Deposit Paid?',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ThemeColors.ink900,
                          ),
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
                    ),
                  ),
                ],
              ),
              actions: [
                MotionPress(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(
                      'Cancel',
                      style: TextStyle(color: ThemeColors.ink500),
                    ),
                  ),
                ),
                MotionPress(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ThemeColors.brand700,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                    ),
                    child: const Text(
                      'Save',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    final newRent = num.tryParse(rentController.text.trim());
    final parsedDeposit = num.tryParse(depositController.text.trim());
    final newDeposit = parsedDeposit != null && parsedDeposit.isFinite
        ? parsedDeposit.toInt()
        : null;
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
          backgroundColor: ThemeColors.isDark
              ? const Color(0xFF1E2823)
              : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: ThemeColors.borderCard, width: 1),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ThemeColors.brand700.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.receipt_long_rounded,
                  color: ThemeColors.brand700,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Generate Invoice for $name',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.ink900,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: ThemeColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_month_rounded,
                      size: 16,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Month: $_currentMonthStr',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: ThemeColors.ink900,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                style: TextStyle(
                  color: ThemeColors.ink900,
                  fontWeight: FontWeight.w600,
                ),
                decoration: InputDecoration(
                  labelText: 'Amount (\u20B9)',
                  prefixText: '\u20B9 ',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: ThemeColors.ink500),
                ),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                child: const Text(
                  'Generate',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        );
      },
    );

    final genAmount = num.tryParse(amountController.text.trim());
    amountController.dispose();

    if (confirm == true && mounted) {
      if (genAmount == null || !genAmount.isFinite || genAmount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
        return;
      }
      await _saveFinances(
        () => _supabase
            .from('rent_ledger')
            .upsert(
              {
                'resident_id': residentId,
                'month_year': _currentMonthStr,
                'amount_due': genAmount,
                'amount_paid': 0,
                'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
                'status': 'pending',
              },
              onConflict: 'resident_id,month_year',
              ignoreDuplicates: true,
            ),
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
          backgroundColor: ThemeColors.isDark
              ? const Color(0xFF1E2823)
              : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: ThemeColors.borderCard, width: 1),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ThemeColors.brand700.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.bolt_rounded,
                  color: ThemeColors.brand700,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Generate Missing Invoices',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'This will generate standard invoices for all ${missingResidents.length} residents who don\'t have one for $_currentMonthStr.',
                style: TextStyle(
                  color: ThemeColors.ink500,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                style: TextStyle(
                  color: ThemeColors.ink900,
                  fontWeight: FontWeight.w600,
                ),
                decoration: InputDecoration(
                  labelText: 'Default Amount (\u20B9)',
                  prefixText: '\u20B9 ',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  'Cancel',
                  style: TextStyle(color: ThemeColors.ink500),
                ),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                child: const Text(
                  'Generate All',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        );
      },
    );

    final genAmount = num.tryParse(amountController.text.trim());
    amountController.dispose();

    if (confirm == true && mounted) {
      if (genAmount == null || !genAmount.isFinite || genAmount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
        return;
      }
      final rows = missingResidents
          .map(
            (r) => {
              'resident_id': r['id'],
              'month_year': _currentMonthStr,
              'amount_due': genAmount,
              'amount_paid': 0,
              'due_date': DateFormat('yyyy-MM-dd').format(dueDate),
              'status': 'pending',
            },
          )
          .toList();

      await _saveFinances(
        () => _supabase
            .from('rent_ledger')
            .upsert(
              rows,
              onConflict: 'resident_id,month_year',
              ignoreDuplicates: true,
            ),
        'Generated invoices for ${missingResidents.length} residents!',
      );
    }
  }

  // --- Financial Calculations for Executive Hero Card ---
  num get _totalCollected {
    num total = 0;
    for (final inv in _currentMonthInvoices.values) {
      final status = (inv['status']?.toString() ?? '').toLowerCase();
      final due = (inv['amount_due'] as num?) ?? 0;
      final paid = (inv['amount_paid'] as num?) ?? 0;
      if (status == 'paid') {
        total += (paid >= due && paid > 0) ? paid : due;
      } else {
        total += paid;
      }
    }
    return total;
  }

  num get _totalExpected {
    num total = 0;
    for (final inv in _currentMonthInvoices.values) {
      total += (inv['amount_due'] as num?) ?? 0;
    }
    return total;
  }

  num get _totalPending {
    num pending = 0;
    for (final inv in _currentMonthInvoices.values) {
      final status = (inv['status']?.toString() ?? '').toLowerCase();
      final due = (inv['amount_due'] as num?) ?? 0;
      final paid = (inv['amount_paid'] as num?) ?? 0;
      if (status != 'paid') {
        final diff = due - paid;
        if (diff > 0) pending += diff;
      }
    }
    return pending;
  }

  int get _paidResidentsCount {
    int count = 0;
    for (final inv in _currentMonthInvoices.values) {
      final status = (inv['status']?.toString() ?? '').toLowerCase();
      final due = (inv['amount_due'] as num?) ?? 0;
      final paid = (inv['amount_paid'] as num?) ?? 0;
      if (status == 'paid' || (due > 0 && paid >= due)) {
        count++;
      }
    }
    return count;
  }

  int get _pendingResidentsCount {
    int count = 0;
    for (final inv in _currentMonthInvoices.values) {
      final status = (inv['status']?.toString() ?? '').toLowerCase();
      final due = (inv['amount_due'] as num?) ?? 0;
      final paid = (inv['amount_paid'] as num?) ?? 0;
      if (status != 'paid' && (due == 0 || paid < due)) {
        count++;
      }
    }
    return count;
  }

  int get _missingInvoicesCount {
    return _residents
        .where((r) => !_currentMonthInvoices.containsKey(r['id']))
        .length;
  }

  double get _collectionRatio {
    if (_totalExpected <= 0) return 0.0;
    return (_totalCollected / _totalExpected).clamp(0.0, 1.0);
  }

  String _formatK(num amount) {
    if (amount >= 100000) {
      return '\u20B9${(amount / 100000).toStringAsFixed(2)}L'.replaceAll(
        '.00L',
        'L',
      );
    } else if (amount >= 1000) {
      return '\u20B9${(amount / 1000).toStringAsFixed(1)}k'.replaceAll(
        '.0k',
        'k',
      );
    }
    return '\u20B9${amount.toStringAsFixed(0)}';
  }

  String _formatAmount(num amount) {
    if (amount % 1 == 0) {
      return amount.toInt().toString();
    }
    return amount.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
  }

  List<String> get _availableFloors {
    final floorSet = <String>{};
    for (final r in _residents) {
      final room = (r['room_no'] ?? '').toString();
      if (room.isNotEmpty) {
        floorSet.add(getFloorForRoom(room));
      }
    }
    final sorted = floorSet.toList()
      ..sort((a, b) => getFloorRank(a).compareTo(getFloorRank(b)));
    return ['All', ...sorted];
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ThemeColors.isDark;
    final scaffoldBg = ThemeColors.surface;

    // Filter residents by Search, Floor, and Status
    final filteredResidents = _residents.where((r) {
      final name = (r['name'] ?? '').toString().toLowerCase();
      final room = (r['room_no'] ?? '').toString().toLowerCase();
      final bed = (r['bed_no'] ?? '').toString().toLowerCase();
      final invoice = _currentMonthInvoices[r['id']];
      final isPaid =
          invoice != null &&
          ((invoice['status']?.toString() ?? '').toLowerCase() == 'paid' ||
              ((invoice['amount_paid'] as num? ?? 0) >=
                      (invoice['amount_due'] as num? ?? 1) &&
                  (invoice['amount_due'] as num? ?? 0) > 0));

      // 1. Search Query Filter
      if (_searchQuery.isNotEmpty) {
        final matches =
            name.contains(_searchQuery) ||
            room.contains(_searchQuery) ||
            bed.contains(_searchQuery);
        if (!matches) return false;
      }

      // 2. Floor Filter
      if (_selectedFloor != 'All') {
        final residentFloor = getFloorForRoom(r['room_no']?.toString());
        if (residentFloor != _selectedFloor) return false;
      }

      // 3. Status Filter
      if (_selectedStatusFilter == 'paid') {
        return isPaid;
      } else if (_selectedStatusFilter == 'pending') {
        return invoice != null && !isPaid;
      } else if (_selectedStatusFilter == 'unbilled') {
        return invoice == null;
      }

      return true;
    }).toList();

    // Group filtered residents by Floor and Room
    final Map<String, Map<String, List<Map<String, dynamic>>>> floorRoomMap =
        {};
    for (final resident in filteredResidents) {
      final roomNo = resident['room_no']?.toString() ?? 'Unassigned';
      final floorNo = getFloorForRoom(roomNo);

      floorRoomMap.putIfAbsent(floorNo, () => {});
      floorRoomMap[floorNo]!.putIfAbsent(roomNo, () => []).add(resident);
    }
    final sortedFloors = floorRoomMap.keys.toList()
      ..sort((a, b) => getFloorRank(a).compareTo(getFloorRank(b)));

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Top Failure Banner if offline or desynced
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _requiresFinanceRefresh
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      color: ThemeColors.pink100,
                      child: Row(
                        children: [
                          Icon(
                            Icons.sync_problem_rounded,
                            color: ThemeColors.statusDanger,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Could not confirm the result. Check your connection and refresh before trying again.',
                              style: TextStyle(
                                color: ThemeColors.statusDanger,
                                fontSize: 13,
                              ),
                            ),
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

            // Saving In-Progress Indicator
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _isSaving
                  ? ListenableBuilder(
                      listenable: _actionState,
                      builder: (context, child) => Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        color: ThemeColors.mint100,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  ThemeColors.brand700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              _actionState.isSlow
                                  ? 'Saving is taking longer than expected. Please wait before trying again.'
                                  : 'Saving rent changes\u2026',
                              style: TextStyle(
                                color: ThemeColors.brand700,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            // Main Content Area
            Expanded(
              child: AnimatedBuilder(
                animation: _loadState,
                builder: (context, _) {
                  if (_loadState.isLoading && !_loadState.hasLoaded) {
                    return Center(
                      child: AppLoadingState(
                        label: 'Loading financial ledger...',
                        slow: _loadState.isSlow,
                      ),
                    );
                  }

                  if (_loadState.error != null && !_loadState.hasLoaded) {
                    return Center(
                      child: AppFailureView(
                        error: _loadState.error!,
                        onRetry: _fetchData,
                        fallback:
                            'Unable to load rent ledger. Please try again.',
                      ),
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: _fetchData,
                    color: ThemeColors.brand700,
                    child: CustomScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: LoadStateBanner(
                            state: _loadState,
                            onRetry: _fetchData,
                          ),
                        ),
                        // 1. Executive Financial Hero Card
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                            child: _buildExecutiveHeroCard(isDark),
                          ),
                        ),

                        // 2. Search & Filter Bar
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                            child: _buildFilterBar(isDark),
                          ),
                        ),

                        // 3. Room & Resident Cards List
                        if (_residents.isEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(40),
                              child: Center(
                                child: Column(
                                  children: [
                                    Container(
                                      width: 64,
                                      height: 64,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: ThemeColors.brand700.withValues(
                                          alpha: 0.1,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.people_outline_rounded,
                                        size: 32,
                                        color: ThemeColors.brand700,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      'No residents enrolled yet',
                                      style: TextStyle(
                                        color: ThemeColors.ink900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Residents will appear here once allocated rooms.',
                                      style: TextStyle(
                                        color: ThemeColors.ink500,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else if (filteredResidents.isEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(40),
                              child: Center(
                                child: Column(
                                  children: [
                                    Container(
                                      width: 64,
                                      height: 64,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: ThemeColors.brand700.withValues(
                                          alpha: 0.1,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.search_off_rounded,
                                        size: 32,
                                        color: ThemeColors.brand700,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      'No residents match your filters',
                                      style: TextStyle(
                                        color: ThemeColors.ink900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Try resetting the search keyword or selecting "All".',
                                      style: TextStyle(
                                        color: ThemeColors.ink500,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              16,
                              0,
                              16,
                              140,
                            ), // Clear bottom nav bar
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate((
                                context,
                                floorIndex,
                              ) {
                                final floor = sortedFloors[floorIndex];
                                final rooms = floorRoomMap[floor]!;
                                final sortedRooms = rooms.keys.toList()..sort();

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: 14,
                                        bottom: 8,
                                        left: 4,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 4,
                                            height: 16,
                                            decoration: BoxDecoration(
                                              color: ThemeColors.brand700,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            floor.toUpperCase(),
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.8,
                                              color: ThemeColors.brand700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    ...sortedRooms.map(
                                      (room) => _buildRoomCard(
                                        room,
                                        rooms[room]!,
                                        isDark,
                                      ),
                                    ),
                                  ],
                                );
                              }, childCount: sortedFloors.length),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Executive Financial Summary Hero Card ---
  Widget _buildExecutiveHeroCard(bool isDark) {
    final collected = _totalCollected;
    final pending = _totalPending;
    final total = _totalExpected;
    final ratio = _collectionRatio;
    final missingCount = _missingInvoicesCount;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF19241F) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: isDark ? const Color(0xFF26372E) : ThemeColors.borderCard,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.05),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Month controls wrap when larger text needs another line.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 8,
              children: [
                // Month Selector Capsule
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: ThemeColors.brand700.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: ThemeColors.brand700.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Previous Month
                      InkWell(
                        onTap: _financeDisabled ? null : () => _changeMonth(-1),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(
                            Icons.chevron_left_rounded,
                            size: 18,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.calendar_month_rounded,
                        size: 13,
                        color: ThemeColors.brand700,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _currentMonthStr.toUpperCase(),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      // Next Month
                      InkWell(
                        onTap: _financeDisabled ? null : () => _changeMonth(1),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_isCurrentMonth) ...[
                  InkWell(
                    onTap: _financeDisabled ? null : _resetToCurrentMonth,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: ThemeColors.surfaceContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Today',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ),
                  ),
                ],
                // Combined Compact Live Status & Refresh Pill
                BouncingButton(
                  onTap: _fetchData,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.surfaceContainer,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: ThemeColors.borderCard,
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF10B981),
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Text(
                          'LIVE',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          Icons.refresh_rounded,
                          size: 14,
                          color: ThemeColors.ink500,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Key Metrics Showcase Grid (3 Columns) - Fitted with zero clipping
            Row(
              children: [
                // Collected Card
                Expanded(
                  child: _buildMetricTile(
                    title: 'Collected',
                    amount: _formatK(collected),
                    subtitle: '$_paidResidentsCount paid',
                    accentColor: const Color(0xFF10B981),
                    icon: Icons.check_circle_outline_rounded,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 8),
                // Pending Card
                Expanded(
                  child: _buildMetricTile(
                    title: 'Pending',
                    amount: _formatK(pending),
                    subtitle: '$_pendingResidentsCount due',
                    accentColor: const Color(0xFFF59E0B),
                    icon: Icons.hourglass_top_rounded,
                    isDark: isDark,
                  ),
                ),
                const SizedBox(width: 8),
                // Total Expected Card
                Expanded(
                  child: _buildMetricTile(
                    title: 'Total',
                    amount: _formatK(total),
                    subtitle: '${(ratio * 100).toInt()}% recovery',
                    accentColor: ThemeColors.brand700,
                    icon: Icons.account_balance_rounded,
                    isDark: isDark,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Progress Bar showing Collection Rate
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Collection Recovery Rate',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ThemeColors.ink500,
                        ),
                      ),
                    ),
                    Text(
                      '${(ratio * 100).toStringAsFixed(1)}%',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Stack(
                    children: [
                      Container(
                        height: 7,
                        width: double.infinity,
                        color: isDark
                            ? const Color(0xFF141C18)
                            : const Color(0xFFE2EBE6),
                      ),
                      FractionallySizedBox(
                        widthFactor: ratio,
                        child: Container(
                          height: 7,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Color(0xFF34D399), Color(0xFF059669)],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Missing Invoices Alert Banner (if any)
            if (missingCount > 0) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7)
                      .withValues(alpha: isDark ? 0.12 : 0.8),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFF59E0B)
                        .withValues(alpha: isDark ? 0.3 : 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Color(0xFFD97706),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$missingCount resident${missingCount > 1 ? 's have' : ' has'} no invoice for $_currentMonthStr',
                        style: TextStyle(
                          color: isDark
                              ? const Color(0xFFFDE68A)
                              : const Color(0xFF92400E),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    BouncingButton(
                      onTap: _financeDisabled
                          ? null
                          : _generateAllMissingInvoices,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD97706),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'Generate All',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetricTile({
    required String title,
    required String amount,
    required String subtitle,
    required Color accentColor,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141D18) : ThemeColors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.22),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: accentColor),
              const SizedBox(width: 5),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ThemeColors.ink500,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amount,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
                color: ThemeColors.ink900,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              subtitle,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- Search & Filter Bar ---
  Widget _buildFilterBar(bool isDark) {
    final availableFloors = _availableFloors;
    final currentFloorValue = availableFloors.contains(_selectedFloor)
        ? _selectedFloor
        : 'All';

    return Column(
      children: [
        // Full-Width Search Input
        Container(
          height: 44,
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF19241F)
                : ThemeColors.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: ThemeColors.borderCard, width: 1),
          ),
          child: TextField(
            controller: _searchController,
            style: TextStyle(color: ThemeColors.ink900, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Search resident, room number, or bed...',
              hintStyle: TextStyle(color: ThemeColors.ink300, fontSize: 13),
              prefixIcon: Icon(
                Icons.search_rounded,
                color: ThemeColors.ink500,
                size: 20,
              ),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: Icon(
                        Icons.clear_rounded,
                        color: ThemeColors.ink500,
                        size: 18,
                      ),
                      onPressed: () => _searchController.clear(),
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Horizontally Scrolling Filter Chips (Floor Dropdown + Status Chips)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              // Floor Selector Capsule
              _buildFloorDropdownChip(
                isDark,
                availableFloors,
                currentFloorValue,
              ),
              const SizedBox(width: 8),

              // Status Filter Chips
              _buildStatusChip('all', 'All (${_residents.length})'),
              const SizedBox(width: 6),
              _buildStatusChip(
                'pending',
                'Due ($_pendingResidentsCount)',
                color: const Color(0xFFF59E0B),
              ),
              const SizedBox(width: 6),
              _buildStatusChip(
                'paid',
                'Paid ($_paidResidentsCount)',
                color: const Color(0xFF10B981),
              ),
              const SizedBox(width: 6),
              _buildStatusChip(
                'unbilled',
                'No Invoice ($_missingInvoicesCount)',
                color: const Color(0xFFEF4444),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFloorDropdownChip(
    bool isDark,
    List<String> availableFloors,
    String currentFloorValue,
  ) {
    final isFiltered = currentFloorValue != 'All';
    final activeColor = ThemeColors.brand700;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: isFiltered
            ? activeColor.withValues(alpha: 0.15)
            : (isDark
                  ? const Color(0xFF19241F)
                  : ThemeColors.surfaceContainer.withValues(alpha: 0.8)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFiltered ? activeColor : ThemeColors.borderCard,
          width: isFiltered ? 1.5 : 1,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: currentFloorValue,
          icon: Icon(
            Icons.arrow_drop_down_rounded,
            color: isFiltered ? activeColor : ThemeColors.ink500,
            size: 20,
          ),
          isDense: true,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
            color: isFiltered ? activeColor : ThemeColors.ink900,
          ),
          dropdownColor: isDark ? const Color(0xFF19241F) : Colors.white,
          items: availableFloors.map((floor) {
            return DropdownMenuItem<String>(
              value: floor,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.layers_outlined,
                    size: 14,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 6),
                  Text(floor == 'All' ? 'All Floors' : floor),
                ],
              ),
            );
          }).toList(),
          selectedItemBuilder: (context) {
            return availableFloors.map((floor) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.layers_outlined,
                    size: 13,
                    color: isFiltered ? activeColor : ThemeColors.ink500,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    floor == 'All' ? 'All Floors' : floor,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: isFiltered ? activeColor : ThemeColors.ink900,
                    ),
                  ),
                ],
              );
            }).toList();
          },
          onChanged: (newVal) {
            if (newVal != null) {
              setState(() => _selectedFloor = newVal);
            }
          },
        ),
      ),
    );
  }

  Widget _buildStatusChip(String filterKey, String label, {Color? color}) {
    final isSelected = _selectedStatusFilter == filterKey;
    final activeColor = color ?? ThemeColors.brand700;

    return BouncingButton(
      onTap: () {
        setState(() => _selectedStatusFilter = filterKey);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.18)
              : ThemeColors.surfaceContainer.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? activeColor : ThemeColors.borderCard,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
            color: isSelected ? activeColor : ThemeColors.ink500,
          ),
        ),
      ),
    );
  }

  // --- Room Card Container ---
  Widget _buildRoomCard(
    String roomNo,
    List<Map<String, dynamic>> residentsInRoom,
    bool isDark,
  ) {
    // Determine overall room settlement status
    int paidInRoom = 0;
    int pendingInRoom = 0;

    for (final r in residentsInRoom) {
      final inv = _currentMonthInvoices[r['id']];
      if (inv != null) {
        final status = (inv['status']?.toString() ?? '').toLowerCase();
        final due = (inv['amount_due'] as num?) ?? 0;
        final paid = (inv['amount_paid'] as num?) ?? 0;
        if (status == 'paid' || (due > 0 && paid >= due)) {
          paidInRoom++;
        } else {
          pendingInRoom++;
        }
      }
    }

    final bool allSettled =
        residentsInRoom.isNotEmpty && paidInRoom == residentsInRoom.length;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF19241F) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: allSettled
              ? const Color(0xFF10B981).withValues(alpha: 0.25)
              : ThemeColors.borderCard,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Room Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF141D18)
                  : ThemeColors.surfaceContainer,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              border: Border(
                bottom: BorderSide(
                  color: isDark
                      ? const Color(0xFF23322B)
                      : ThemeColors.borderCard,
                  width: 1,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.meeting_room_rounded,
                  size: 17,
                  color: ThemeColors.brand700,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Room $roomNo',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: ThemeColors.ink900,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '\u2022 ${residentsInRoom.length} Bed${residentsInRoom.length > 1 ? 's' : ''}',
                    style: TextStyle(color: ThemeColors.ink500, fontSize: 12.5),
                  ),
                ),
                const Spacer(),
                // Status pill
                if (allSettled)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: Color(0xFF10B981),
                        ),
                        SizedBox(width: 4),
                        Text(
                          'All Settled',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (pendingInRoom > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$pendingInRoom Due',
                      style: const TextStyle(
                        color: Color(0xFFD97706),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Unbilled',
                      style: TextStyle(
                        color: Color(0xFFDC2626),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Resident Rows inside the room
          for (int i = 0; i < residentsInRoom.length; i++)
            _buildResidentRow(
              residentsInRoom[i],
              isDark,
              isLast: i == residentsInRoom.length - 1,
            ),
        ],
      ),
    );
  }

  // --- Individual Resident Row ---
  Widget _buildResidentRow(
    Map<String, dynamic> resident,
    bool isDark, {
    required bool isLast,
  }) {
    final residentId = resident['id'].toString();
    final name = (resident['name'] ?? 'Unknown').toString().trim();
    final bedNo = resident['bed_no'] ?? '-';
    final deposit = resident['security_deposit'] ?? 0;
    final depositPaid = resident['deposit_paid'] ?? false;

    final invoice = _currentMonthInvoices[residentId];
    final bool hasInvoice = invoice != null;
    final num amount = (invoice?['amount_due'] as num?) ?? 0;
    final num paid = (invoice?['amount_paid'] as num?) ?? 0;
    final String status = (invoice?['status']?.toString() ?? 'pending')
        .toLowerCase();
    final bool isPaid = status == 'paid' || (amount > 0 && paid >= amount);

    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'R';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : Border(
                bottom: BorderSide(
                  color: isDark
                      ? const Color(0xFF1F2B25)
                      : ThemeColors.surfaceContainer,
                  width: 1,
                ),
              ),
      ),
      child: Row(
        children: [
          // Resident Avatar + Bed Letter Pill
          Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: isPaid
                    ? const Color(0xFF10B981).withValues(alpha: 0.15)
                    : ThemeColors.brand700.withValues(alpha: 0.15),
                child: Text(
                  initial,
                  style: TextStyle(
                    color: isPaid
                        ? const Color(0xFF10B981)
                        : ThemeColors.brand700,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              Positioned(
                bottom: -4,
                right: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: ThemeColors.brand700,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isDark ? const Color(0xFF19241F) : Colors.white,
                      width: 1.2,
                    ),
                  ),
                  child: Text(
                    bedNo,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 14),

          // Name and Security Deposit capsule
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
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: depositPaid
                              ? ThemeColors.mint100
                              : ThemeColors.pink100,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Dep: \u20B9${_formatAmount(deposit is num ? deposit : 0)} ${depositPaid ? '(Paid)' : '(Unpaid)'}',
                          style: TextStyle(
                            color: depositPaid
                                ? ThemeColors.brand700
                                : ThemeColors.statusDanger,
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Action & Payment Status Area
          if (!hasInvoice)
            BouncingButton(
              onTap: _financeDisabled
                  ? null
                  : () => _generateInvoiceForUser(residentId, name),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: ThemeColors.brand700.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: ThemeColors.brand700.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_rounded,
                      size: 15,
                      color: ThemeColors.brand700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Add Rent',
                      style: TextStyle(
                        color: ThemeColors.brand700,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Amount + Edit Icon
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '\u20B9${_formatAmount(amount)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15.5,
                        color: ThemeColors.ink900,
                      ),
                    ),
                    const SizedBox(width: 6),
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
                                (deposit is num ? deposit.toInt() : 0),
                                depositPaid,
                              ),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: ThemeColors.surfaceContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Icon(
                            Icons.edit,
                            size: 14,
                            color: ThemeColors.brand700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),

                // Paid vs Mark Paid Status Action
                if (isPaid)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: Color(0xFF10B981),
                        ),
                        SizedBox(width: 3),
                        Text(
                          'PAID',
                          style: TextStyle(
                            color: Color(0xFF10B981),
                            fontWeight: FontWeight.w800,
                            fontSize: 10.5,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  MotionPress(
                    enabled: !_financeDisabled,
                    child: InkWell(
                      onTap: _financeDisabled
                          ? null
                          : () => _markAsPaid(invoice['id'].toString(), name),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF10B981), Color(0xFF059669)],
                          ),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF10B981)
                                  .withValues(alpha: 0.25),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Text(
                          'MARK PAID',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 10.5,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
