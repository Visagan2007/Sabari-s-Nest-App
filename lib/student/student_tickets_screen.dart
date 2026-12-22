import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../core/services/student_read_cache.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';
import '../core/state/tab_activity_scope.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/motion.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/loading_skeletons.dart';
import 'student_ticket_detail_screen.dart';
import 'tickets/active_tickets_tab.dart';
import 'tickets/raise_ticket_form.dart';
import 'tickets/ticket_styles.dart';
import 'tickets/tickets_segmented_control.dart';

class _ChannelResyncState {
  bool hasSubscribedOnce = false;
  bool resyncOnSubscribe = false;

  void reset() {
    hasSubscribedOnce = false;
    resyncOnSubscribe = false;
  }
}

class StudentTicketsScreen extends StatefulWidget {
  const StudentTicketsScreen({super.key, @visibleForTesting this.client});

  final SupabaseClient? client;

  @override
  State<StudentTicketsScreen> createState() => _StudentTicketsScreenState();
}

class _StudentTicketsScreenState extends State<StudentTicketsScreen> {
  static const _cacheKey = 'tickets';

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;

  String? get _cacheScope =>
      StudentReadCache.scopeFor(_supabase.auth.currentSession);

  final _load = LoadStateController();
  final _formLoad = LoadStateController();
  final _historyLoad = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadTickets);
  late final _formRefresh = RefreshCoordinator(_loadFormData);
  late final _historyRefresh = RefreshCoordinator(_loadHistoryTickets);

  bool _isSubmitting = false;
  bool _submissionUncertain = false;
  bool _formOpened = false;
  bool _showHistory = false;
  bool _hasServerCategories = false;
  bool _disposed = false;

  int _ticketsQueryRevision = 0;
  int _formQueryRevision = 0;
  int _historyQueryRevision = 0;
  int _submissionAmbiguityRevision = 0;
  int _ticketAmbiguitySeq = 0;
  int _cancelSeq = 0;

  final Set<String> _cancellingTicketIds = {};
  final Set<String> _cancelledTicketIds = {};
  final Set<String> _uncertainTicketIds = {};
  final Map<String, int> _ticketAmbiguityRevisions = {};
  final Map<String, int> _cancelRevisions = {};

  // Segmented Slider: 0 = Active Complaints, 1 = Raise Ticket
  int _selectedTab = 0;

  List<Map<String, dynamic>> _activeTickets = [];
  List<Map<String, dynamic>> _historyTickets = [];

  List<Map<String, dynamic>> _categories = [
    for (final name in canonicalTicketCategories) {'id': null, 'name': name},
  ];

  // Active Tab Filters
  String _activeFilter = 'All';
  final _activeSearchController = TextEditingController();
  final _activeScrollController = ScrollController();
  String _activeSearchQuery = '';

  // User Profile Data
  String? _userRoom;
  RealtimeChannel? _ticketsChannel;
  RealtimeChannel? _profileChannel;
  final _ticketsResync = _ChannelResyncState();
  final _profileResync = _ChannelResyncState();

  // Raise Ticket Form Controllers
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _customLocationController = TextEditingController();
  String _selectedCategoryName = canonicalTicketCategories.first;
  String? _selectedCategoryId;
  String _selectedLocation = 'My Room';
  String _selectedPriority = 'Medium';
  int? _selectedPresetIndex;
  final _presetInfoKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_fetchTickets());
    unawaited(_restoreTickets());
    _setupRealtime();

    _activeSearchController.addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    if (!mounted) return;
    final next = _activeSearchController.text.trim().toLowerCase();
    if (next != _activeSearchQuery) {
      setState(() => _activeSearchQuery = next);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabActive = TabActivityScope.isActiveOf(context);
    _refresh.bindTo(context);
    _formRefresh.bindTo(context);
    _historyRefresh.bindTo(context);
    if (!_formOpened) {
      _formRefresh.setActive(false);
    } else {
      _formRefresh.setActive(tabActive);
    }
    if (!_showHistory) {
      _historyRefresh.setActive(false);
    } else {
      _historyRefresh.setActive(tabActive);
    }
  }

  @override
  void didUpdateWidget(StudentTicketsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _removeRealtimeChannels(oldWidget.client ?? Supabase.instance.client);
      _ticketsQueryRevision++;
      _formQueryRevision++;
      _historyQueryRevision++;
      _load.reset();
      if (_formOpened) _formLoad.reset();
      if (_showHistory) _historyLoad.reset();
      _setupRealtime();
      if (_formOpened) _setupFormRealtime();
      unawaited(_fetchTickets());
      if (_formOpened) unawaited(_fetchFormData());
      if (_showHistory) unawaited(_fetchHistoryTickets());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ticketsQueryRevision++;
    _formQueryRevision++;
    _historyQueryRevision++;
    _refresh.dispose();
    _formRefresh.dispose();
    _historyRefresh.dispose();
    _load.dispose();
    _formLoad.dispose();
    _historyLoad.dispose();
    _removeRealtimeChannels();
    _activeSearchController.removeListener(_onSearchChanged);
    _activeSearchController.dispose();
    _activeScrollController.dispose();
    _titleController.dispose();
    _descController.dispose();
    _customLocationController.dispose();
    super.dispose();
  }

  void _removeRealtimeChannels([SupabaseClient? client]) {
    final target = client ?? _supabase;
    for (final channel in [_ticketsChannel, _profileChannel]) {
      if (channel != null) {
        try {
          unawaited(
            target.removeChannel(channel).then<void>((_) {}).catchError((
              Object error,
            ) {
              reportAppError(error, source: 'student.tickets.realtime_cleanup');
            }),
          );
        } catch (error) {
          reportAppError(error, source: 'student.tickets.realtime_cleanup');
        }
      }
    }
    _ticketsChannel = null;
    _profileChannel = null;
    _ticketsResync.reset();
    _profileResync.reset();
  }

  Future<void> _fetchFormData() => _formRefresh.refresh();
  Future<void> _fetchTickets() => _refresh.refresh();
  Future<void> _fetchHistoryTickets() => _historyRefresh.refresh();

  void _selectTab(int index) {
    if (_selectedTab == index) return;
    setState(() => _selectedTab = index);
    if (index == 1 && !_formOpened) {
      _formOpened = true;
      _formRefresh.setActive(TabActivityScope.isActiveOf(context));
      _setupFormRealtime();
      unawaited(_fetchFormData());
    }
  }

  void _toggleHistory(bool show) {
    if (_showHistory == show) return;
    setState(() => _showHistory = show);
    _historyRefresh.setActive(show && TabActivityScope.isActiveOf(context));
    if (show) {
      unawaited(_fetchHistoryTickets());
    }
  }

  Future<void> _loadFormData() async {
    if (!mounted) return;
    final formRevision = ++_formQueryRevision;
    _formLoad.begin();
    try {
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) throw const AppSessionExpiredException();
      final results = await Future.wait<dynamic>([
        _supabase
            .from('profiles')
            .select('room_no')
            .eq('id', userId)
            .maybeSingle()
            .retry(enabled: false),
        _supabase
            .from('categories')
            .select('id, name')
            .order('name')
            .limit(100)
            .retry(enabled: false),
      ], eagerError: true).timeout(StudentReadCache.requestTimeout);

      if (!mounted || formRevision != _formQueryRevision) return;
      if (_supabase.auth.currentUser?.id != userId) {
        throw const AppSessionExpiredException();
      }
      final profile = results[0] as Map<String, dynamic>?;
      final rawCategories = List<Map<String, dynamic>>.from(results[1] as List);

      final parsedCategories = <Map<String, dynamic>>[];
      final seenNames = <String>{};
      for (final raw in rawCategories) {
        final name = nonEmptyTicketText(raw['name']);
        if (name == null) continue;
        final lower = name.toLowerCase();
        if (!seenNames.add(lower)) continue;
        final id = nonEmptyTicketText(raw['id']);
        parsedCategories.add({'id': id, 'name': name});
      }

      final hasServerCategories = parsedCategories.isNotEmpty;
      final List<Map<String, dynamic>> resolvedCategories = hasServerCategories
          ? parsedCategories
          : <Map<String, dynamic>>[
              for (final name in canonicalTicketCategories)
                <String, dynamic>{'id': null, 'name': name},
            ];

      final room = nonEmptyTicketText(profile?['room_no']);
      setState(() {
        final previousLocation = _userRoom == null
            ? 'My Room'
            : 'Room $_userRoom';
        _userRoom = room;
        if (_selectedLocation == previousLocation) {
          _selectedLocation = _userRoom == null ? 'My Room' : 'Room $_userRoom';
        }
        _hasServerCategories = hasServerCategories;
        _categories = resolvedCategories;
        final matched = resolvedCategories.firstWhere(
          (item) =>
              item['name'].toString().toLowerCase() ==
              _selectedCategoryName.toLowerCase(),
          orElse: () => resolvedCategories.first,
        );
        _selectedCategoryId = nonEmptyTicketText(matched['id']);
        _selectedCategoryName = matched['name'].toString();
      });
      _formLoad.succeed();
    } catch (error, stackTrace) {
      reportAppError(
        error,
        source: 'student.ticket_form',
        stackTrace: stackTrace,
      );
      if (mounted && formRevision == _formQueryRevision) {
        _formLoad.fail(error);
      }
    }
  }

  Future<void> _restoreTickets() async {
    final scope = _cacheScope;
    if (scope == null) return;
    final saved = await StudentReadCache.instance.read(
      scope,
      _cacheKey,
      (json) => (json as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(growable: false),
    );
    if (!mounted || saved == null || _cacheScope != scope || _load.hasLoaded) {
      return;
    }
    _load.seedCached(empty: saved.isEmpty);
    if (_load.hasCachedSnapshot) setState(() => _activeTickets = saved);
  }

  Future<void> _loadTickets() async {
    if (!mounted) return;
    final queryRevision = ++_ticketsQueryRevision;
    final submissionAmbiguitySnapshot = _submissionAmbiguityRevision;
    final ticketAmbiguitySnapshot = Map<String, int>.of(
      _ticketAmbiguityRevisions,
    );
    final cancelSnapshot = Map<String, int>.of(_cancelRevisions);

    _load.begin();
    final user = _supabase.auth.currentUser;
    final scope = _cacheScope;
    if (user == null) {
      _load.fail(const AppSessionExpiredException());
      return;
    }

    try {
      final res = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, location, status, priority, created_at, updated_at, categories(id, name)',
          )
          .eq('student_id', user.id)
          .neq('status', 'Resolved')
          .neq('status', 'Closed')
          .neq('status', 'Rejected')
          .order('created_at', ascending: false)
          .limit(100)
          .retry(enabled: false)
          .timeout(StudentReadCache.requestTimeout);

      if (!mounted || queryRevision != _ticketsQueryRevision) return;
      if (_supabase.auth.currentUser?.id != user.id || _cacheScope != scope) {
        throw const AppSessionExpiredException();
      }

      final resList = List<Map<String, dynamic>>.from(res);
      final serverActiveIds = {
        for (final t in resList)
          if (!const {
            'resolved',
            'closed',
            'rejected',
          }.contains((t['status'] ?? '').toString().trim().toLowerCase()))
            ?nonEmptyTicketText(t['id']),
      };

      final activeList = resList.where((t) {
        final s = (t['status'] ?? '').toString().trim().toLowerCase();
        if (s == 'resolved' || s == 'closed' || s == 'rejected') return false;
        final id = nonEmptyTicketText(t['id']);
        if (id != null && _cancelledTicketIds.contains(id)) {
          return false;
        }
        return true;
      }).toList();

      setState(() {
        _activeTickets = activeList;
        if (_submissionAmbiguityRevision == submissionAmbiguitySnapshot) {
          _submissionUncertain = false;
        }
        _uncertainTicketIds.removeWhere(
          (id) => _ticketAmbiguityRevisions[id] == ticketAmbiguitySnapshot[id],
        );
        _cancelledTicketIds.removeWhere(
          (id) =>
              _cancelRevisions[id] == cancelSnapshot[id] &&
              !serverActiveIds.contains(id),
        );
      });
      _load.succeed(empty: activeList.isEmpty);
      if (scope != null && _cacheScope == scope) {
        unawaited(
          StudentReadCache.instance.write(scope, _cacheKey, activeList),
        );
      }
    } catch (e) {
      final kind = AppFailure.from(e).kind;
      final accessLost =
          kind == FailureKind.permission || kind == FailureKind.sessionExpired;
      if (scope != null && accessLost) {
        unawaited(StudentReadCache.instance.remove(scope, _cacheKey));
      }
      if (mounted && queryRevision == _ticketsQueryRevision) {
        _load.fail(e);
        if (accessLost && _formOpened) _formLoad.fail(e);
        if (accessLost && _showHistory) _historyLoad.fail(e);
      }
    }
  }

  Future<void> _loadHistoryTickets() async {
    if (!mounted) return;
    final queryRevision = ++_historyQueryRevision;
    _historyLoad.begin();
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _historyLoad.fail(const AppSessionExpiredException());
      return;
    }

    try {
      final res = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, location, status, priority, created_at, updated_at, categories(id, name)',
          )
          .eq('student_id', user.id)
          .inFilter('status', const ['Resolved', 'Closed', 'Rejected'])
          .order('created_at', ascending: false)
          .limit(100)
          .retry(enabled: false)
          .timeout(StudentReadCache.requestTimeout);

      if (!mounted || queryRevision != _historyQueryRevision) return;
      if (_supabase.auth.currentUser?.id != user.id) {
        throw const AppSessionExpiredException();
      }
      final historyList = List<Map<String, dynamic>>.from(res).where((t) {
        final s = (t['status'] ?? '').toString().trim().toLowerCase();
        return s == 'resolved' || s == 'closed' || s == 'rejected';
      }).toList();

      setState(() {
        _historyTickets = historyList;
      });
      _historyLoad.succeed(empty: historyList.isEmpty);
    } catch (e) {
      if (mounted && queryRevision == _historyQueryRevision) {
        _historyLoad.fail(e);
      }
    }
  }

  void _setupRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null || _disposed || _ticketsChannel != null) return;
    try {
      late final RealtimeChannel channel;
      channel = _supabase
          .channel('student_tickets_realtime_${user.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'tickets',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'student_id',
              value: user.id,
            ),
            callback: (_) {
              if (!mounted) return;
              _refresh.schedule();
              if (_showHistory) _historyRefresh.schedule();
            },
          );
      _ticketsChannel = channel;
      channel.subscribe((status, error) {
        if (error != null) {
          reportAppError(error, source: 'student.tickets.realtime');
        }
        if (!mounted || _disposed || !identical(_ticketsChannel, channel)) {
          return;
        }
        _handleSubscribeEvent(
          status: status,
          state: _ticketsResync,
          onReconnect: () {
            _refresh.schedule();
            if (_showHistory) _historyRefresh.schedule();
          },
          hasFailure: _load.phase == LoadPhase.failed,
        );
      });
    } catch (error) {
      reportAppError(error, source: 'student.tickets.realtime_setup');
    }
  }

  void _setupFormRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null || _disposed || _profileChannel != null) return;
    try {
      late final RealtimeChannel channel;
      channel = _supabase
          .channel('student_tickets_profile_${user.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'profiles',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: user.id,
            ),
            callback: (_) {
              if (mounted) _formRefresh.schedule();
            },
          );
      _profileChannel = channel;
      channel.subscribe((status, error) {
        if (error != null) {
          reportAppError(error, source: 'student.tickets.profile_realtime');
        }
        if (!mounted || _disposed || !identical(_profileChannel, channel)) {
          return;
        }
        _handleSubscribeEvent(
          status: status,
          state: _profileResync,
          onReconnect: _formRefresh.schedule,
          hasFailure: _formLoad.phase == LoadPhase.failed,
        );
      });
    } catch (error) {
      reportAppError(error, source: 'student.tickets.profile_realtime_setup');
    }
  }

  void _handleSubscribeEvent({
    required RealtimeSubscribeStatus status,
    required _ChannelResyncState state,
    required VoidCallback onReconnect,
    required bool hasFailure,
  }) {
    switch (status) {
      case RealtimeSubscribeStatus.subscribed:
        if (state.hasSubscribedOnce || state.resyncOnSubscribe || hasFailure) {
          onReconnect();
        }
        state.hasSubscribedOnce = true;
        state.resyncOnSubscribe = false;
      case RealtimeSubscribeStatus.channelError:
      case RealtimeSubscribeStatus.timedOut:
      case RealtimeSubscribeStatus.closed:
        state.resyncOnSubscribe = true;
    }
  }

  void _applyPreset(TicketPreset preset, int index) {
    unawaited(HapticFeedback.lightImpact());
    final matched = matchPresetCategory(preset, _categories);
    setState(() {
      _selectedPresetIndex = index;
      _titleController.text = preset.title;
      _selectedPriority = preset.priority;
      if (_descController.text.trim().isEmpty) {
        _descController.text = preset.defaultDesc;
      }
      if (matched != null) {
        _selectedCategoryName = matched['name'].toString();
        _selectedCategoryId = nonEmptyTicketText(matched['id']);
      }
    });
  }

  Future<void> _submitTicket() async {
    if (_isSubmitting || _submissionUncertain || !mounted) return;
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();
    String location = _selectedLocation;
    if (location == 'Other') {
      final custom = _customLocationController.text.trim();
      if (custom.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please specify the location.')),
        );
        return;
      }
      location = custom;
    }

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please provide a brief title.')),
      );
      return;
    }

    if (desc.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add a short description of the issue.'),
        ),
      );
      return;
    }

    if (title.runes.length > 200 ||
        desc.runes.length > 4000 ||
        location.runes.length > 200) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Use at most 200 characters for the title and location, and 4,000 for the description.',
          ),
        ),
      );
      return;
    }

    final user = _supabase.auth.currentUser;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }

    final resolvedCategoryId = nonEmptyTicketText(_selectedCategoryId);
    final isKnownServerCategory =
        resolvedCategoryId != null &&
        _categories.any(
          (c) => nonEmptyTicketText(c['id']) == resolvedCategoryId,
        );
    if (_hasServerCategories && !isKnownServerCategory) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Selected category could not be verified. Please refresh and try again.',
          ),
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    unawaited(HapticFeedback.mediumImpact());

    try {
      final ticketData = <String, dynamic>{
        'student_id': user.id,
        'title': title,
        'description': desc,
        'location': location,
        'priority': _selectedPriority,
        'status': 'Open',
      };
      if (isKnownServerCategory) {
        ticketData['category_id'] = resolvedCategoryId;
      }

      final inserted = await _supabase
          .from('tickets')
          .insert(ticketData)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (inserted['id'] != null) {
        try {
          await _supabase
              .from('ticket_activity')
              .insert({
                'ticket_id': inserted['id'],
                'actor_id': user.id,
                'action': 'ticket_created',
                'new_value': 'Open',
              })
              .timeout(const Duration(seconds: 15));
        } catch (_) {}
      }

      if (mounted) {
        unawaited(HapticFeedback.heavyImpact());
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Ticket submitted.')));

        _titleController.clear();
        _descController.clear();
        _customLocationController.clear();
        _selectedPresetIndex = null;
        _selectedPriority = 'Medium';
        _selectedCategoryName = _categories.first['name'].toString();
        _selectedCategoryId = nonEmptyTicketText(_categories.first['id']);
        _selectedLocation = _userRoom != null ? 'Room $_userRoom' : 'My Room';

        unawaited(_fetchTickets());
        _historyRefresh.setActive(false);
        setState(() {
          _showHistory = false;
          _selectedTab = 0;
        });
      }
    } catch (e) {
      if (mounted) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() {
            _submissionAmbiguityRevision++;
            _submissionUncertain = true;
          });
        }
        showActionFailure(
          context,
          e,
          fallback:
              'Could not submit your ticket. Refresh before trying again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _cancelTicket(
    String ticketId,
    String title,
    String status,
  ) async {
    final user = _supabase.auth.currentUser;
    if (!mounted) return;
    if (user == null) {
      showAppFailure(context, const AppSessionExpiredException());
      return;
    }
    if (status.trim().toLowerCase() != 'open' ||
        _uncertainTicketIds.contains(ticketId) ||
        _cancelledTicketIds.contains(ticketId) ||
        _load.hasCachedSnapshot ||
        !_cancellingTicketIds.add(ticketId)) {
      return;
    }
    setState(() {});
    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (ctx) {
          final palette = AppPalette.of(ctx);
          return AlertDialog(
            backgroundColor: palette.surface0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Text(
              'Cancel Ticket?',
              style: TextStyle(
                color: palette.ink900,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            content: SingleChildScrollView(
              child: Text(
                'Are you sure you want to cancel ticket "$title"? This action will close the request.',
                style: TextStyle(color: palette.ink700, fontSize: 14),
              ),
            ),
            actions: [
              MotionPress(
                enabled: true,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(
                    'Keep Ticket',
                    style: TextStyle(
                      color: palette.ink700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              MotionPress(
                enabled: true,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: palette.statusDanger,
                    foregroundColor: palette.isDark
                        ? const Color(0xFF2B0B0A)
                        : Colors.white,
                    elevation: 0,
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Yes, Cancel',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          );
        },
      );

      if (confirm == true &&
          mounted &&
          _supabase.auth.currentUser?.id == user.id) {
        try {
          await _supabase
              .from('tickets')
              .update({'status': 'Closed'})
              .eq('id', ticketId)
              .eq('student_id', user.id)
              .eq('status', status)
              .select('id')
              .single()
              .timeout(const Duration(seconds: 15));
          if (_supabase.auth.currentUser?.id != user.id) return;
          try {
            await _supabase
                .from('ticket_activity')
                .insert({
                  'ticket_id': ticketId,
                  'actor_id': user.id,
                  'action': 'status_changed',
                  'new_value': 'Closed',
                })
                .timeout(const Duration(seconds: 15));
          } catch (_) {}

          if (mounted && _supabase.auth.currentUser?.id == user.id) {
            final scope = _cacheScope;
            setState(() {
              _cancelledTicketIds.add(ticketId);
              _cancelRevisions[ticketId] = ++_cancelSeq;
              _activeTickets = _activeTickets
                  .where((t) => nonEmptyTicketText(t['id']) != ticketId)
                  .toList();
            });
            _load.succeed(empty: _activeTickets.isEmpty);
            if (scope != null && _cacheScope == scope) {
              unawaited(
                StudentReadCache.instance.write(
                  scope,
                  _cacheKey,
                  _activeTickets,
                ),
              );
            }
            unawaited(_fetchTickets());
            if (_showHistory) unawaited(_fetchHistoryTickets());
            unawaited(HapticFeedback.lightImpact());
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Ticket cancelled.')));
          }
        } catch (e) {
          if (mounted && _supabase.auth.currentUser?.id == user.id) {
            if (AppFailure.from(e).isConnectionFailure) {
              setState(() {
                _ticketAmbiguityRevisions[ticketId] = ++_ticketAmbiguitySeq;
                _uncertainTicketIds.add(ticketId);
              });
            }
            showActionFailure(
              context,
              e,
              fallback:
                  'Could not cancel this ticket. Refresh before trying again.',
            );
          }
        }
      }
    } finally {
      _cancellingTicketIds.remove(ticketId);
      if (mounted) setState(() {});
    }
  }

  void _openTicketDetail(Map<String, dynamic> ticket) {
    final ticketId = nonEmptyTicketText(ticket['id']);
    if (ticketId == null) return;
    final scope = _cacheScope;
    Navigator.push<bool>(
      context,
      MotionPageRoute<bool>(
        builder: (context) => StudentTicketDetailScreen(
          ticketId: ticketId,
          initialTicket: ticket,
          initialTicketScope: scope,
          client: widget.client,
        ),
      ),
    ).then((cancelled) {
      if (!mounted) return;
      if (cancelled == true) {
        setState(() {
          _cancelledTicketIds.add(ticketId);
          _cancelRevisions[ticketId] = ++_cancelSeq;
          _activeTickets = _activeTickets
              .where((t) => nonEmptyTicketText(t['id']) != ticketId)
              .toList();
        });
        _load.succeed(empty: _activeTickets.isEmpty);
        if (scope != null && _cacheScope == scope) {
          unawaited(
            StudentReadCache.instance.write(scope, _cacheKey, _activeTickets),
          );
        }
      }
      unawaited(_fetchTickets());
      if (_showHistory) unawaited(_fetchHistoryTickets());
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_load, _formLoad, _historyLoad]),
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: [
          if (_submissionUncertain || _uncertainTicketIds.isNotEmpty)
            Semantics(
              liveRegion: true,
              container: true,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Could not confirm a ticket change. Refresh before trying again.',
                        style: TextStyle(color: palette.ink900, fontSize: 13),
                      ),
                    ),
                    MotionPress(
                      enabled: true,
                      child: TextButton(
                        onPressed: _fetchTickets,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: const Text('Refresh tickets'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          TicketsSegmentedControl(
            selectedTab: _selectedTab,
            activeCount: _load.hasLoaded ? _activeTickets.length : null,
            onTabSelected: _selectTab,
          ),
          Expanded(
            child: LoadStateView(
              state: _selectedTab == 0 ? _load : _formLoad,
              onRetry: _selectedTab == 0 ? _fetchTickets : _fetchFormData,
              loadingLabel: _selectedTab == 0
                  ? 'Loading complaints…'
                  : 'Loading ticket form…',
              loadingSkeleton: _selectedTab == 0
                  ? const AppLoadingSkeleton.tickets()
                  : null,
              child: RefreshIndicator(
                onRefresh: _selectedTab == 0
                    ? (_showHistory ? _fetchHistoryTickets : _fetchTickets)
                    : _fetchFormData,
                color: palette.brand700,
                backgroundColor: palette.surface0,
                child: MotionSwitcher(
                  retainOutgoing: false,
                  child: KeyedSubtree(
                    key: ValueKey(_selectedTab),
                    child: _selectedTab == 1
                        ? RaiseTicketForm(
                            categories: _categories,
                            selectedCategoryName: _selectedCategoryName,
                            onSelectCategory: (name, id) {
                              setState(() {
                                _selectedCategoryName = name;
                                _selectedCategoryId = id;
                                _selectedPresetIndex = null;
                              });
                            },
                            selectedPresetIndex: _selectedPresetIndex,
                            onApplyPreset: _applyPreset,
                            presetInfoKey: _presetInfoKey,
                            userRoom: _userRoom,
                            selectedLocation: _selectedLocation,
                            onSelectLocation: (loc) {
                              setState(() => _selectedLocation = loc);
                            },
                            customLocationController: _customLocationController,
                            selectedPriority: _selectedPriority,
                            onSelectPriority: (priority) {
                              setState(() => _selectedPriority = priority);
                            },
                            titleController: _titleController,
                            descController: _descController,
                            isSubmitting: _isSubmitting,
                            submissionUncertain: _submissionUncertain,
                            onSubmit: _submitTicket,
                          )
                        : ActiveTicketsTab(
                            activeTickets: _activeTickets,
                            historyTickets: _historyTickets,
                            showHistory: _showHistory,
                            historyState: _historyLoad,
                            onToggleHistory: _toggleHistory,
                            onRetryHistory: _fetchHistoryTickets,
                            activeFilter: _activeFilter,
                            onFilterChanged: (filter) {
                              setState(() => _activeFilter = filter);
                            },
                            searchController: _activeSearchController,
                            searchQuery: _activeSearchQuery,
                            scrollController: _activeScrollController,
                            hasCachedSnapshot: _load.hasCachedSnapshot,
                            cancellingIds: _cancellingTicketIds,
                            cancelledIds: _cancelledTicketIds,
                            uncertainIds: _uncertainTicketIds,
                            onOpenDetail: _openTicketDetail,
                            onCancelTicket: _cancelTicket,
                            onRaiseTicket: () => _selectTab(1),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
