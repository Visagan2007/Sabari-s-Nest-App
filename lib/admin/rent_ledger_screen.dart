import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/student_read_cache.dart';
import '../core/services/time_service.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/widgets/app_state_widgets.dart';
import 'rent/rent_ledger_csv_service.dart';
import 'rent/rent_ledger_dialogs.dart';
import 'rent/rent_ledger_models.dart';
import 'rent/rent_ledger_pdf_service.dart';
import 'rent/rent_ledger_repository.dart';
import 'rent/rent_ledger_widgets.dart';

class RentLedgerScreen extends StatefulWidget {
  const RentLedgerScreen({
    super.key,
    @visibleForTesting this.adminActionsBus,
    @visibleForTesting this.offlineSyncService,
    @visibleForTesting this.csvFileSaver,
  });

  final AdminActionsBus? adminActionsBus;
  final OfflineSyncService? offlineSyncService;
  final CsvFileSaver? csvFileSaver;

  @override
  State<RentLedgerScreen> createState() => _RentLedgerScreenState();
}

sealed class _RentLedgerListItem {
  const _RentLedgerListItem();
}

final class _RentFloorHeaderItem extends _RentLedgerListItem {
  const _RentFloorHeaderItem(this.floor);
  final String floor;
}

final class _RentRoomCardItem extends _RentLedgerListItem {
  const _RentRoomCardItem(this.floor, this.roomNo, this.residents);
  final String floor;
  final String roomNo;
  final List<Map<String, dynamic>> residents;
}

class _RentLedgerScreenState extends State<RentLedgerScreen> {
  static final _monthYearFormat = DateFormat('MMMM yyyy');
  final _supabase = Supabase.instance.client;
  OfflineSyncService get _offlineSync =>
      widget.offlineSyncService ?? OfflineSyncService.instance;
  late final _repository = RentLedgerRepository(
    _supabase,
    adminActionsBus: widget.adminActionsBus,
  );
  final _loadState = LoadStateController();
  final _actionState = LoadStateController();
  final TextEditingController _searchController = TextEditingController();

  bool _financeBusy = false;
  bool _requiresFinanceRefresh = false;
  bool _isShowingOfflineSnapshot = false;
  int _loadRevision = 0;
  int _financeAmbiguityRevision = 0;
  bool get _monthSwitchDisabled => _financeBusy || _isSaving;
  bool get _financeDisabled =>
      _financeBusy ||
      _isSaving ||
      _requiresFinanceRefresh ||
      !_loadState.hasLoaded;
  bool _isSaving = false;
  bool _isExportingCsv = false;
  late final _refresh = RefreshCoordinator(_loadData);
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AdminAction>? _adminSub;

  List<Map<String, dynamic>> _residents = [];
  Map<String, Map<String, dynamic>> _currentMonthInvoices = const {};
  int _ledgerDataVersion = 0;
  DateTime _selectedDate = TimeService.now();
  String get _currentMonthStr => _monthYearFormat.format(_selectedDate);
  bool get _isCurrentMonth {
    final now = TimeService.now();
    return _selectedDate.year == now.year && _selectedDate.month == now.month;
  }

  static const _snapshotCollection = 'rent_ledger_snapshot';
  static const _searchCollection = 'rent_ledger_residents';

  String _searchQuery = '';
  String? _ftsSearchKey;
  Set<String>? _ftsMatchedIds;
  int _ftsRevision = 0;
  String _selectedStatusFilter = 'all';
  String _selectedFloor = 'All';

  int? _cachedBaseDataVersion;
  List<String> _cachedAvailableFloors = const ['All'];
  RentLedgerSummary? _cachedSummary;

  int? _cachedFilteredDataVersion;
  String? _cachedFilteredMonthStr;
  String? _cachedFilteredSearchQuery;
  String? _cachedFilteredFtsKey;
  Set<String>? _cachedFilteredFtsIds;
  String? _cachedFilteredFloor;
  String? _cachedFilteredStatus;
  List<_RentLedgerListItem> _cachedLedgerItems = const [];
  Map<Key, int> _cachedLedgerIndexByKey = const {};

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    unawaited(_fetchData());
    _setupRealtime();
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final next = _searchController.text.trim().toLowerCase();
    if (next == _searchQuery) return;
    final rev = ++_ftsRevision;
    setState(() {
      _searchQuery = next;
      _ftsSearchKey = null;
      _ftsMatchedIds = null;
    });
    if (next.isEmpty || !_offlineSync.isInitialized) return;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    if (scope == null) return;
    unawaited(_runFtsResidentSearch(scope, _currentMonthStr, next, rev));
  }

  Future<void> _runFtsResidentSearch(
    String scope,
    String month,
    String query,
    int revision,
  ) async {
    final hits = await _offlineSync.searchSnapshot(
      scope: scope,
      collection: _searchCollection,
      query: '$month $query',
      limit: 200,
    );
    if (!mounted ||
        revision != _ftsRevision ||
        month != _currentMonthStr ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return;
    }
    final prefix = '$month:';
    final matched = <String>{
      for (final hit in hits)
        if (hit.id.startsWith(prefix)) hit.id.substring(prefix.length),
    };
    setState(() {
      _ftsSearchKey = '$month\n$query';
      _ftsMatchedIds = matched;
    });
  }

  void _setupRealtime() {
    final bus = widget.adminActionsBus ?? AdminActionsBus.instance;
    _adminSub = bus.stream
        .where(
          (action) =>
              action.event == 'rent_updated' ||
              action.event == AdminActionsBus.reconnectEvent,
        )
        .listen((_) {
          if (mounted) _refresh.schedule();
        });

    var needsResync = false;
    _realtimeChannel = _supabase
        .channel('admin_rent_ledger_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (_) {
            if (mounted) _refresh.schedule();
          },
        )
        .subscribe((status, _) {
          if (!mounted) return;
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              if (needsResync) {
                needsResync = false;
                _refresh.schedule();
              }
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              needsResync = true;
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
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _loadState.dispose();
    _actionState.dispose();
    _refresh.dispose();
    _adminSub?.cancel();
    final channel = _realtimeChannel;
    if (channel != null) {
      unawaited(
        _supabase.removeChannel(channel).then<void>((_) {}).catchError((
          Object error,
          StackTrace stack,
        ) {
          reportAppError(
            error,
            source: 'Admin rent ledger realtime cleanup',
            stackTrace: stack,
          );
        }),
      );
    }
    super.dispose();
  }

  Future<void> _fetchData() => _refresh.refresh();

  void _changeMonth(int delta) {
    if (_monthSwitchDisabled) return;
    _loadState.reset();
    setState(() {
      _isShowingOfflineSnapshot = false;
      _selectedDate = DateTime(
        _selectedDate.year,
        _selectedDate.month + delta,
        1,
      );
    });
    unawaited(_fetchData());
  }

  void _resetToCurrentMonth() {
    if (_monthSwitchDisabled) return;
    _loadState.reset();
    setState(() {
      _isShowingOfflineSnapshot = false;
      _selectedDate = TimeService.now();
    });
    unawaited(_fetchData());
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final revision = ++_loadRevision;
    final month = _currentMonthStr;
    final scope = StudentReadCache.scopeFor(_supabase.auth.currentSession);
    _loadState.begin();
    final ambiguityAtStart = _financeAmbiguityRevision;
    try {
      final result = await _repository.fetchMonthLedger(month);
      if (!mounted || revision != _loadRevision || month != _currentMonthStr) {
        return;
      }
      setState(() {
        if (ambiguityAtStart == _financeAmbiguityRevision) {
          _requiresFinanceRefresh = false;
        }
        _isShowingOfflineSnapshot = false;
        _residents = result.residents;
        _currentMonthInvoices = Map.unmodifiable(result.invoicesByResidentId);
        _ledgerDataVersion++;
      });
      _loadState.succeed(empty: _residents.isEmpty);
      if (scope != null) {
        unawaited(
          _persistOfflineSnapshot(
            scope: scope,
            month: month,
            residents: result.residents,
            invoices: result.invoicesByResidentId,
          ),
        );
      }
    } catch (e) {
      if (scope != null &&
          AppFailure.from(e).isConnectionFailure &&
          await _restoreOfflineSnapshot(
            scope: scope,
            month: month,
            revision: revision,
          )) {
        return;
      }
      reportAppError(e, source: 'Admin fetch rent ledger');
      if (mounted && revision == _loadRevision && month == _currentMonthStr) {
        if (_isShowingOfflineSnapshot) {
          setState(() => _isShowingOfflineSnapshot = false);
        }
        _loadState.fail(e);
      }
    }
  }

  Future<void> _persistOfflineSnapshot({
    required String scope,
    required String month,
    required List<Map<String, dynamic>> residents,
    required Map<String, Map<String, dynamic>> invoices,
  }) async {
    await _offlineSync.upsertSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      rows: [
        (
          id: month,
          searchText: month,
          payload: {
            'month': month,
            'residents': residents,
            'invoices': invoices,
          },
        ),
      ],
    );
    if (residents.isNotEmpty) {
      await _offlineSync.upsertSnapshot(
        scope: scope,
        collection: _searchCollection,
        rows: [
          for (final resident in residents)
            () {
              final id = (resident['id'] ?? '').toString().trim();
              final invoice = invoices[id];
              final status = invoice?['status']?.toString() ?? 'unbilled';
              return (
                id: '$month:$id',
                searchText:
                    '$month ${resident['name'] ?? ''} ${resident['room_no'] ?? ''} ${resident['bed_no'] ?? ''} $status',
                payload: {...resident, 'invoice': ?invoice},
              );
            }(),
        ],
      );
    }
  }

  Future<bool> _restoreOfflineSnapshot({
    required String scope,
    required String month,
    required int revision,
  }) async {
    final hits = await _offlineSync.searchSnapshot(
      scope: scope,
      collection: _snapshotCollection,
      query: month,
      limit: 5,
    );
    if (!mounted ||
        revision != _loadRevision ||
        month != _currentMonthStr ||
        StudentReadCache.scopeFor(_supabase.auth.currentSession) != scope) {
      return false;
    }
    for (final hit in hits) {
      if (hit.id != month) continue;
      final data = hit.tryDecodePayload();
      if (data == null) continue;
      final rawResidents = data['residents'];
      final rawInvoices = data['invoices'];
      if (rawResidents is! List || rawInvoices is! Map) continue;
      final residents = <Map<String, dynamic>>[
        for (final item in rawResidents)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      final invoices = <String, Map<String, dynamic>>{
        for (final entry in rawInvoices.entries)
          if (entry.value is Map)
            entry.key.toString(): Map<String, dynamic>.from(entry.value as Map),
      };
      setState(() {
        _isShowingOfflineSnapshot = true;
        _requiresFinanceRefresh = true;
        _residents = residents;
        _currentMonthInvoices = Map.unmodifiable(invoices);
        _ledgerDataVersion++;
      });
      _loadState.succeed(empty: _residents.isEmpty);
      return true;
    }
    return false;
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

  Future<void> _recordPayment(
    String invoiceId,
    Map<String, dynamic> resident,
    Map<String, dynamic> invoice,
  ) =>
      _runFinanceAction(() => _recordPaymentImpl(invoiceId, resident, invoice));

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

  Future<void> _saveFinances(Future<String> Function() write) async {
    if (!mounted) return;
    setState(() => _isSaving = true);
    _actionState.begin();
    late final String successMessage;
    try {
      successMessage = await write();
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
    await _fetchData();
    if (!mounted) return;
    setState(() {
      _financeBusy = false;
      _isSaving = false;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(successMessage),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    unawaited(
      _repository.broadcastRentUpdated().catchError((Object e, StackTrace s) {
        reportAppError(e, source: 'Rent update notification', stackTrace: s);
      }),
    );
  }

  Future<void> _markAsPaidImpl(String recordId, String name) =>
      _saveFinances(() async {
        await _repository.markRentPaid(recordId);
        return 'Marked rent for $name as Paid!';
      });

  Future<void> _recordPaymentImpl(
    String invoiceId,
    Map<String, dynamic> resident,
    Map<String, dynamic> invoice,
  ) async {
    final name = (resident['name'] ?? '').toString().trim();
    final displayName = name.isEmpty ? 'Resident' : name;
    final metrics = RentInvoiceMetrics.fromRow(invoice);
    final result = await showRecordPaymentDialog(
      context,
      residentName: displayName,
      amountDue: metrics.amountDue,
      currentPaid: metrics.amountPaid,
    );
    if (result == null || !mounted) return;

    await _saveFinances(() async {
      await _repository.recordPayment(
        invoiceId: invoiceId,
        paymentAmount: result.amount,
        currentPaid: metrics.amountPaid,
        amountDue: metrics.amountDue,
        paymentMethod: result.method,
        reference: result.reference,
      );
      return 'Recorded ${RentMoney.format(result.amount)} (${result.method}) for $displayName.';
    });
  }

  Future<void> _exportLedgerPdf() async {
    final summary = RentLedgerSummary.compute(
      residents: _residents,
      invoicesByResidentId: _currentMonthInvoices,
    );
    try {
      await RentLedgerPdfService.share(
        monthLabel: _currentMonthStr,
        summary: summary,
        residents: _residents,
        invoicesByResidentId: _currentMonthInvoices,
      );
    } catch (error) {
      if (mounted) {
        showActionFailure(
          context,
          error,
          fallback: 'Could not export monthly PDF ledger.',
        );
      }
    }
  }

  Future<void> _exportLedgerCsv() async {
    if (_isExportingCsv) return;
    setState(() => _isExportingCsv = true);
    final monthLabel = _currentMonthStr;
    final residents = [..._residents];
    final invoices = {..._currentMonthInvoices};
    try {
      final prepared = await RentLedgerCsvService.prepareCsv(
        monthLabel: monthLabel,
        residents: residents,
        invoicesByResidentId: invoices,
      );
      if (!mounted) return;

      final saveOutcome = await RentLedgerCsvService.trySaveCsv(
        filename: prepared.filename,
        csvContent: prepared.csv,
        fileSaver: widget.csvFileSaver,
      );
      if (!mounted) return;

      var copied = false;
      Object? clipboardError;
      try {
        await Clipboard.setData(ClipboardData(text: prepared.csv));
        copied = true;
      } catch (error) {
        clipboardError = error;
      }
      if (!mounted) return;

      final savedPath = saveOutcome.savedPath;
      final saveError = saveOutcome.saveError;
      final count = prepared.rowCount;
      final noun = 'resident${count == 1 ? '' : 's'}';

      if (!copied && savedPath == null) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        showActionFailure(
          context,
          clipboardError ?? saveError ?? StateError('CSV export failed.'),
          fallback: 'Could not export monthly CSV ledger.',
        );
        return;
      }

      final String message;
      if (copied && saveError == null) {
        final savedNote = savedPath != null ? ' and saved to $savedPath' : '';
        message = 'Exported $count $noun CSV (copied to clipboard$savedNote).';
      } else if (copied && saveError != null) {
        message =
            'Copied $count $noun CSV to clipboard, but could not save file to disk.';
      } else {
        message =
            'Saved $count $noun CSV to $savedPath, but could not copy to clipboard.';
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
    } catch (error) {
      if (mounted) {
        showActionFailure(
          context,
          error,
          fallback: 'Could not export monthly CSV ledger.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingCsv = false);
      }
    }
  }

  Future<void> _editFinancesImpl(
    String residentId,
    String name,
    String recordId,
    num currentRent,
    int currentDeposit,
    bool currentDepositPaid,
  ) async {
    final result = await showEditFinancesDialog(
      context,
      residentName: name,
      currentRent: currentRent,
      currentDeposit: currentDeposit,
      currentDepositPaid: currentDepositPaid,
    );
    if (result == null || !mounted) return;

    final newRent = result.rent;
    final newDeposit = result.deposit;
    if (newRent != null &&
        newDeposit != null &&
        newRent.isFinite &&
        newRent >= 0 &&
        newDeposit >= 0) {
      await _saveFinances(() async {
        await _repository.updateResidentFinances(
          residentId: residentId,
          invoiceId: recordId,
          rentAmount: newRent,
          depositAmount: newDeposit,
          depositIsPaid: result.depositPaid,
        );
        return 'Updated finances for $name!';
      });
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Enter valid non-negative rent and deposit amounts.'),
          ),
        );
    }
  }

  Future<void> _generateInvoiceForUserImpl(
    String residentId,
    String name,
  ) async {
    final monthStr = _currentMonthStr;
    final dueDate = rentDueDateForMonth(_selectedDate);
    num? roomRent;
    num? messCharges;
    final result = await showGenerateInvoiceDialog(
      context,
      residentName: name,
      monthYear: monthStr,
      onItemization: (room, mess) {
        roomRent = room;
        messCharges = mess;
      },
    );
    if (!result.confirmed || !mounted) return;

    final genAmount = result.amount;
    if (genAmount == null || !genAmount.isFinite || genAmount < 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
      return;
    }

    await _saveFinances(() async {
      final inserted = await _repository.generateSingleInvoice(
        residentId: residentId,
        monthYear: monthStr,
        amountDue: genAmount,
        dueDate: dueDate,
        roomRent: roomRent,
        messCharges: messCharges,
      );
      return inserted
          ? 'Generated invoice for $name!'
          : 'Invoice for $name already exists for $monthStr.';
    });
  }

  Future<void> _generateAllMissingInvoicesImpl() async {
    final missingIds = _residents
        .map((r) => (r['id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty && !_currentMonthInvoices.containsKey(id))
        .toList(growable: false);

    if (missingIds.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'All residents already have an invoice for this month!',
              ),
            ),
          );
      }
      return;
    }

    final monthStr = _currentMonthStr;
    final dueDate = rentDueDateForMonth(_selectedDate);
    final result = await showGenerateMissingInvoicesDialog(
      context,
      missingCount: missingIds.length,
      monthYear: monthStr,
    );
    if (!result.confirmed || !mounted) return;

    final genAmount = result.amount;
    if (genAmount == null || !genAmount.isFinite || genAmount < 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Enter a valid non-negative amount.')),
        );
      return;
    }

    await _saveFinances(() async {
      final insertedCount = await _repository.generateMissingInvoices(
        residentIds: missingIds,
        monthYear: monthStr,
        amountDue: genAmount,
        dueDate: dueDate,
      );
      if (insertedCount == 0) {
        return 'Invoices for $monthStr already existed \u2014 nothing new generated.';
      }
      if (insertedCount < missingIds.length) {
        final skipped = missingIds.length - insertedCount;
        return 'Generated $insertedCount new invoice${insertedCount == 1 ? '' : 's'} ($skipped already existed).';
      }
      return 'Generated invoices for $insertedCount resident${insertedCount == 1 ? '' : 's'}!';
    });
  }

  void _ensureBaseLedgerCache() {
    if (_cachedBaseDataVersion == _ledgerDataVersion &&
        _cachedSummary != null) {
      return;
    }
    final floorSet = <String>{};
    for (final resident in _residents) {
      final room = (resident['room_no'] ?? '').toString().trim();
      if (room.isNotEmpty) {
        floorSet.add(rentFloorForRoom(room));
      }
    }
    final sorted = floorSet.toList()
      ..sort((a, b) => rentFloorRank(a).compareTo(rentFloorRank(b)));
    _cachedAvailableFloors = List.unmodifiable(['All', ...sorted]);
    _cachedSummary = RentLedgerSummary.compute(
      residents: _residents,
      invoicesByResidentId: _currentMonthInvoices,
    );
    _cachedBaseDataVersion = _ledgerDataVersion;
  }

  List<String> get _availableFloors {
    _ensureBaseLedgerCache();
    return _cachedAvailableFloors;
  }

  RentLedgerSummary get _summary {
    _ensureBaseLedgerCache();
    return _cachedSummary!;
  }

  void _ensureFilteredLedgerCache() {
    final monthStr = _currentMonthStr;
    if (_cachedFilteredDataVersion == _ledgerDataVersion &&
        _cachedFilteredMonthStr == monthStr &&
        _cachedFilteredSearchQuery == _searchQuery &&
        _cachedFilteredFtsKey == _ftsSearchKey &&
        identical(_cachedFilteredFtsIds, _ftsMatchedIds) &&
        _cachedFilteredFloor == _selectedFloor &&
        _cachedFilteredStatus == _selectedStatusFilter) {
      return;
    }

    final activeFtsIds = _ftsSearchKey == '$monthStr\n$_searchQuery'
        ? _ftsMatchedIds
        : null;
    final floorRoomMap = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final r in _residents) {
      final residentId = (r['id'] ?? '').toString().trim();
      final name = (r['name'] ?? '').toString().toLowerCase();
      final room = (r['room_no'] ?? '').toString().toLowerCase();
      final bed = rentBedLabel(r['bed_no']).toLowerCase();
      final rawBed = (r['bed_no'] ?? '').toString().toLowerCase();
      final invoice = residentId.isEmpty
          ? null
          : _currentMonthInvoices[residentId];
      final metrics = RentInvoiceMetrics.fromRow(invoice);

      if (_searchQuery.isNotEmpty) {
        final matches =
            name.contains(_searchQuery) ||
            room.contains(_searchQuery) ||
            bed.contains(_searchQuery) ||
            rawBed.contains(_searchQuery) ||
            (activeFtsIds != null && activeFtsIds.contains(residentId));
        if (!matches) continue;
      }

      if (_selectedFloor != 'All') {
        final residentFloor = rentFloorForRoom(r['room_no']?.toString());
        if (residentFloor != _selectedFloor) continue;
      }

      if (_selectedStatusFilter == 'paid') {
        if (!metrics.hasInvoice || !metrics.isPaid) continue;
      } else if (_selectedStatusFilter == 'pending') {
        if (!metrics.hasInvoice || metrics.isPaid) continue;
      } else if (_selectedStatusFilter == 'unbilled') {
        if (metrics.hasInvoice) continue;
      }

      final rawRoom = (r['room_no'] ?? '').toString().trim();
      final roomNo = rawRoom.isEmpty ? 'Unassigned' : rawRoom;
      final floorNo = rentFloorForRoom(roomNo);
      floorRoomMap.putIfAbsent(floorNo, () => {});
      floorRoomMap[floorNo]!.putIfAbsent(roomNo, () => []).add(r);
    }

    final sortedFloors = floorRoomMap.keys.toList()
      ..sort((a, b) => rentFloorRank(a).compareTo(rentFloorRank(b)));
    final items = <_RentLedgerListItem>[];
    final indexByKey = <Key, int>{};
    for (final floor in sortedFloors) {
      indexByKey[ValueKey('floor-$floor')] = items.length;
      items.add(_RentFloorHeaderItem(floor));
      final rooms = floorRoomMap[floor]!;
      final sortedRooms = rooms.keys.toList()..sort();
      for (final room in sortedRooms) {
        indexByKey[ValueKey('room-$floor-$room')] = items.length;
        items.add(
          _RentRoomCardItem(floor, room, List.unmodifiable(rooms[room]!)),
        );
      }
    }

    _cachedLedgerItems = List.unmodifiable(items);
    _cachedLedgerIndexByKey = Map.unmodifiable(indexByKey);
    _cachedFilteredDataVersion = _ledgerDataVersion;
    _cachedFilteredMonthStr = monthStr;
    _cachedFilteredSearchQuery = _searchQuery;
    _cachedFilteredFtsKey = _ftsSearchKey;
    _cachedFilteredFtsIds = _ftsMatchedIds;
    _cachedFilteredFloor = _selectedFloor;
    _cachedFilteredStatus = _selectedStatusFilter;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final summary = _summary;
    _ensureFilteredLedgerCache();
    final ledgerItems = _cachedLedgerItems;
    final ledgerIndexByKey = _cachedLedgerIndexByKey;

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _isShowingOfflineSnapshot
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      color: palette.surface50,
                      child: Row(
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            color: palette.ink700,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Showing saved offline snapshot. Refresh when online before making changes.',
                              style: TextStyle(
                                color: palette.ink700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          MotionPress(
                            child: TextButton(
                              onPressed: _fetchData,
                              child: const Text('Retry'),
                            ),
                          ),
                        ],
                      ),
                    )
                  : _requiresFinanceRefresh
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      color: palette.pink100,
                      child: Row(
                        children: [
                          Icon(
                            Icons.sync_problem_rounded,
                            color: palette.statusDanger,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Could not confirm the result. Check your connection and refresh before trying again.',
                              style: TextStyle(
                                color: palette.statusDanger,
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
                        color: palette.mint100,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: MotionProgress(
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    palette.brand700,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                _actionState.isSlow
                                    ? 'Saving is taking longer than expected. Please wait before trying again.'
                                    : 'Saving rent changes\u2026',
                                style: TextStyle(
                                  color: palette.brand700,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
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
                    final error = _loadState.error!;
                    final kind = AppFailure.from(error).kind;
                    final allowMonthSwitch =
                        kind != FailureKind.permission &&
                        kind != FailureKind.sessionExpired;
                    return Column(
                      children: [
                        if (allowMonthSwitch)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: RentMonthSelector(
                                monthLabel: _currentMonthStr,
                                isCurrentMonth: _isCurrentMonth,
                                disabled: _monthSwitchDisabled,
                                onPreviousMonth: () => _changeMonth(-1),
                                onNextMonth: () => _changeMonth(1),
                                onResetToCurrentMonth: _resetToCurrentMonth,
                              ),
                            ),
                          ),
                        Expanded(
                          child: Center(
                            child: AppFailureView(
                              error: error,
                              onRetry: _fetchData,
                              fallback: 'Unable to load rent ledger. Please try again.',
                            ),
                          ),
                        ),
                      ],
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: _fetchData,
                    color: palette.brand700,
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
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                            child: RentExecutiveHeroCard(
                              monthLabel: _currentMonthStr,
                              isCurrentMonth: _isCurrentMonth,
                              monthSwitchDisabled: _monthSwitchDisabled,
                              actionsDisabled: _financeDisabled,
                              summary: summary,
                              onPreviousMonth: () => _changeMonth(-1),
                              onNextMonth: () => _changeMonth(1),
                              onResetToCurrentMonth: _resetToCurrentMonth,
                              onRefresh: _fetchData,
                              onGenerateMissing: _generateAllMissingInvoices,
                              onExportPdf: _exportLedgerPdf,
                              onExportCsv: _isExportingCsv
                                  ? null
                                  : _exportLedgerCsv,
                              csvExportDisabled: _isExportingCsv,
                            ),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                            child: RentFilterBar(
                              searchController: _searchController,
                              availableFloors: _availableFloors,
                              selectedFloor: _selectedFloor,
                              selectedStatusFilter: _selectedStatusFilter,
                              totalResidents: _residents.length,
                              summary: summary,
                              onFloorChanged: (floor) =>
                                  setState(() => _selectedFloor = floor),
                              onStatusChanged: (status) => setState(
                                () => _selectedStatusFilter = status,
                              ),
                            ),
                          ),
                        ),
                        if (_residents.isEmpty)
                          const SliverToBoxAdapter(
                            child: _RentLedgerEmptyState(
                              icon: Icons.people_outline_rounded,
                              title: 'No residents enrolled yet',
                              subtitle: 'Residents will appear here once allocated rooms.',
                            ),
                          )
                        else if (ledgerItems.isEmpty)
                          const SliverToBoxAdapter(
                            child: _RentLedgerEmptyState(
                              icon: Icons.search_off_rounded,
                              title: 'No residents match your filters',
                              subtitle: 'Try resetting the search keyword or selecting "All".',
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 140),
                            sliver: SliverList.builder(
                              itemCount: ledgerItems.length,
                              findChildIndexCallback: (key) =>
                                  ledgerIndexByKey[key],
                              itemBuilder: (context, index) {
                                final item = ledgerItems[index];
                                return switch (item) {
                                  _RentFloorHeaderItem(:final floor) => Padding(
                                    key: ValueKey('floor-$floor'),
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
                                            color: palette.brand700,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          floor.toUpperCase(),
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.8,
                                            color: palette.brand700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _RentRoomCardItem(
                                    :final floor,
                                    :final roomNo,
                                    :final residents,
                                  ) =>
                                    RentRoomCard(
                                      key: ValueKey('room-$floor-$roomNo'),
                                      roomNo: roomNo,
                                      residentsInRoom: residents,
                                      invoicesByResidentId:
                                          _currentMonthInvoices,
                                      actionsDisabled: _financeDisabled,
                                      onAddRent: _generateInvoiceForUser,
                                      onEditFinances: _editFinances,
                                      onMarkPaid: _markAsPaid,
                                      onRecordPayment: _recordPayment,
                                    ),
                                };
                              },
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
}

class _RentLedgerEmptyState extends StatelessWidget {
  const _RentLedgerEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Center(
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.brand700.withValues(alpha: 0.1),
              ),
              child: Icon(icon, size: 32, color: palette.brand700),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.ink900,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.ink500, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
