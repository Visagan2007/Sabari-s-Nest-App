import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/app_error_handler.dart';
import '../../core/network/app_failure.dart';
import '../../core/network/external_uri.dart';
import '../../core/services/account_role.dart';
import '../../core/services/time_service.dart';
import '../../core/state/load_state.dart';
import '../../core/state/refresh_coordinator.dart';
import '../../core/state/tab_activity_scope.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/page_content.dart';
import 'gate_scanner_screen.dart';
import 'outpass_actions.dart';
import 'outpass_active_pass_view.dart';
import 'outpass_help_sheet.dart';
import 'outpass_history_card.dart';
import 'outpass_request_form.dart';
import 'outpass_segmented_control.dart';

class _ChannelResyncState {
  bool hasSubscribedOnce = false;
  bool resyncOnSubscribe = false;
}

class StudentOutpassScreen extends StatefulWidget {
  const StudentOutpassScreen({super.key, @visibleForTesting this.client});

  final SupabaseClient? client;

  @override
  State<StudentOutpassScreen> createState() => _StudentOutpassScreenState();
}

class _StudentOutpassScreenState extends State<StudentOutpassScreen>
    with WidgetsBindingObserver {
  static const int _adminActivePassLimit = 100;
  static const int _residentActivePassLimit = 20;
  static final DateTime _fallbackSortDate = DateTime(2000);
  static const int _pastPassLimit = 50;

  static const String _baseOutpassColumns =
      'id, student_id, status, destination, purpose, leave_type, departure_time, return_time, created_at, profiles!outpasses_student_id_fkey(name, room_no)';
  static const String _activeOutpassColumns =
      'id, student_id, status, destination, purpose, leave_type, departure_time, return_time, created_at, qr_code_data, profiles!outpasses_student_id_fkey(name, room_no)';
  static const String _activeStatusFilter =
      'status.eq.pending,status.eq.approved,status.eq.Pending,status.eq.Approved';
  static const String _pastStatusFilter =
      'status.eq.completed,status.eq.rejected,status.eq.expired,status.eq.Completed,status.eq.Rejected,status.eq.Expired';

  SupabaseClient get _supabase => widget.client ?? Supabase.instance.client;

  int _selectedTab = 0; // 0 = Active, 1 = New, 2 = Past
  final _loadState = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadData);

  bool _isWithdrawing = false;
  bool _isAdmin = false;
  final Set<String> _updatingPasses = {};

  bool get _actionsBlocked =>
      _isWithdrawing ||
      _updatingPasses.isNotEmpty ||
      !_loadState.hasLoaded ||
      _loadState.isLoading ||
      _loadState.error != null;

  int get _effectiveTab =>
      (_isAdmin && _selectedTab == 1) ? 0 : _selectedTab.clamp(0, 2);

  RealtimeChannel? _outpassesSubscription;
  RealtimeChannel? _profileSubscription;
  final _outpassesResync = _ChannelResyncState();
  final _profileResync = _ChannelResyncState();
  String? _subscribedUserId;
  bool? _subscribedIsAdmin;

  Timer? _ticker;
  bool _isTabActive = true;
  bool _isResumed = true;
  int _fetchVersion = 0;

  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _activeOutpass;
  List<Map<String, dynamic>> _allActiveOutpasses = [];
  List<Map<String, dynamic>> _pastOutpasses = [];

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _isResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _fetchData();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
    final active = TabActivityScope.isActiveOf(context);
    if (active != _isTabActive) {
      _isTabActive = active;
      _syncTicker();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed != _isResumed) {
      _isResumed = resumed;
      _syncTicker();
      if (resumed && _isTabActive && _activeOutpass != null && !_isAdmin) {
        setState(() {});
      }
    }
  }

  @override
  void didUpdateWidget(StudentOutpassScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      if (_outpassesSubscription != null || _profileSubscription != null) {
        _removeRealtimeChannels(oldWidget.client ?? Supabase.instance.client);
      }
      _fetchVersion++;
      _loadState.reset();
      unawaited(_fetchData());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fetchVersion++;
    _ticker?.cancel();
    _ticker = null;
    _refresh.dispose();
    _loadState.dispose();
    _removeRealtimeChannels();
    super.dispose();
  }

  void _syncTicker() {
    if (!mounted ||
        _activeOutpass == null ||
        _isAdmin ||
        !_isTabActive ||
        !_isResumed) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && _activeOutpass != null && _isTabActive && _isResumed) {
        setState(() {});
      }
    });
  }

  void _setupRealtimeSubscription() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    if (_outpassesSubscription != null &&
        _subscribedUserId == user.id &&
        _subscribedIsAdmin == _isAdmin) {
      return;
    }

    _removeRealtimeChannels();
    final isAdmin = _isAdmin;
    _subscribedUserId = user.id;
    _subscribedIsAdmin = isAdmin;
    _outpassesResync
      ..hasSubscribedOnce = false
      ..resyncOnSubscribe = false;
    _profileResync
      ..hasSubscribedOnce = false
      ..resyncOnSubscribe = false;

    try {
      late final RealtimeChannel outpassesChannel;
      outpassesChannel = _supabase
          .channel('student_outpasses_realtime_${user.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'outpasses',
            filter: isAdmin
                ? null
                : PostgresChangeFilter(
                    type: PostgresChangeFilterType.eq,
                    column: 'student_id',
                    value: user.id,
                  ),
            callback: (_) {
              if (mounted) _refresh.schedule();
            },
          );
      _outpassesSubscription = outpassesChannel;
      outpassesChannel.subscribe((status, error) {
        if (!identical(_outpassesSubscription, outpassesChannel)) return;
        _handleSubscribeEvent(
          status: status,
          error: error,
          state: _outpassesResync,
          source: 'Outpasses realtime subscription',
        );
      });

      late final RealtimeChannel profileChannel;
      profileChannel = _supabase
          .channel('student_outpass_profile_${user.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'profiles',
            filter: isAdmin
                ? null
                : PostgresChangeFilter(
                    type: PostgresChangeFilterType.eq,
                    column: 'id',
                    value: user.id,
                  ),
            callback: (_) {
              if (mounted) _refresh.schedule();
            },
          );
      _profileSubscription = profileChannel;
      profileChannel.subscribe((status, error) {
        if (!identical(_profileSubscription, profileChannel)) return;
        _handleSubscribeEvent(
          status: status,
          error: error,
          state: _profileResync,
          source: 'Outpass profile realtime subscription',
        );
      });
    } catch (error) {
      reportAppError(error, source: 'Outpass realtime setup');
    }
  }

  void _handleSubscribeEvent({
    required RealtimeSubscribeStatus status,
    required Object? error,
    required _ChannelResyncState state,
    required String source,
  }) {
    if (error != null) {
      reportAppError(error, source: source);
    }
    if (!mounted) return;
    switch (status) {
      case RealtimeSubscribeStatus.subscribed:
        if (state.hasSubscribedOnce ||
            state.resyncOnSubscribe ||
            _loadState.phase == LoadPhase.failed) {
          _refresh.schedule();
        }
        state.hasSubscribedOnce = true;
        state.resyncOnSubscribe = false;
      case RealtimeSubscribeStatus.channelError:
      case RealtimeSubscribeStatus.timedOut:
      case RealtimeSubscribeStatus.closed:
        state.resyncOnSubscribe = true;
    }
  }

  void _removeRealtimeChannels([SupabaseClient? client]) {
    final targetClient = client ?? _supabase;
    for (final channel in [_outpassesSubscription, _profileSubscription]) {
      if (channel != null) {
        try {
          unawaited(
            targetClient.removeChannel(channel).then<void>((_) {}).catchError((
              Object error,
            ) {
              reportAppError(error, source: 'Outpass realtime cleanup');
            }),
          );
        } catch (error) {
          reportAppError(error, source: 'Outpass realtime cleanup');
        }
      }
    }
    _outpassesSubscription = null;
    _profileSubscription = null;
    _subscribedUserId = null;
    _subscribedIsAdmin = null;
  }

  Future<List<Map<String, dynamic>>> _queryOutpasses({
    required String columns,
    required String statusFilter,
    required bool isAdmin,
    required String userId,
    required int limit,
  }) async {
    var query = _supabase.from('outpasses').select(columns).or(statusFilter);
    if (!isAdmin) {
      query = query.eq('student_id', userId);
    }
    final rows = await query.order('created_at', ascending: false).limit(limit);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> _fetchActiveOutpasses({
    required bool isAdmin,
    required String userId,
  }) async {
    final limit = isAdmin ? _adminActivePassLimit : _residentActivePassLimit;
    try {
      return await _queryOutpasses(
        columns: _activeOutpassColumns,
        statusFilter: _activeStatusFilter,
        isAdmin: isAdmin,
        userId: userId,
        limit: limit,
      );
    } on PostgrestException catch (error) {
      if (!isMissingColumnPostgrestError(error)) rethrow;
      return _queryOutpasses(
        columns: _baseOutpassColumns,
        statusFilter: _activeStatusFilter,
        isAdmin: isAdmin,
        userId: userId,
        limit: limit,
      );
    }
  }

  Future<void> _fetchData() => _refresh.refresh();

  static List<Map<String, dynamic>> _deduplicateById(
    List<Map<String, dynamic>> items,
  ) {
    final seenIds = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final item in items) {
      final id = item['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        if (!seenIds.add(id)) continue;
      }
      result.add(item);
    }
    return result;
  }

  Future<void> _loadData() async {
    if (!mounted) return;

    final version = ++_fetchVersion;
    _loadState.begin();
    final user = _supabase.auth.currentUser;

    try {
      if (user == null) throw const AppSessionExpiredException();

      final profileRes = await _supabase
          .from('profiles')
          .select('name, room_no, bed_no, avatar_url, role')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (!mounted || version != _fetchVersion) return;
      if (_supabase.auth.currentUser?.id != user.id) {
        throw const AppSessionExpiredException();
      }
      if (profileRes == null) throw const AppSessionExpiredException();

      final role = profileRes['role']?.toString().trim().toLowerCase();
      if (!const {
        'student',
        'professional',
        'admin',
        'warden',
        'staff',
      }.contains(role)) {
        throw const AppSessionExpiredException();
      }
      final isAdmin = isStaffRole(role);

      final responses = await Future.wait([
        _fetchActiveOutpasses(isAdmin: isAdmin, userId: user.id),
        _queryOutpasses(
          columns: _baseOutpassColumns,
          statusFilter: _pastStatusFilter,
          isAdmin: isAdmin,
          userId: user.id,
          limit: _pastPassLimit,
        ),
      ]).timeout(const Duration(seconds: 15));

      if (!mounted || version != _fetchVersion) return;
      if (_supabase.auth.currentUser?.id != user.id) {
        throw const AppSessionExpiredException();
      }

      final fetchedActive = responses[0];
      final fetchedPast = responses[1];

      final List<Map<String, dynamic>> allActive = [];
      final List<Map<String, dynamic>> expiredArchived = [];
      final now = TimeService.nowUtc();

      for (final op in fetchedActive) {
        final status = (op['status'] as String? ?? '').toLowerCase();
        final returnTimeStr = op['return_time']?.toString();

        if (returnTimeStr != null) {
          final returnTime = DateTime.tryParse(returnTimeStr)?.toUtc();
          if (returnTime != null &&
              (status == 'approved' || status == 'pending') &&
              !returnTime.isAfter(now)) {
            final archived = Map<String, dynamic>.of(op)
              ..['status'] = status == 'approved' ? 'completed' : 'expired';
            expiredArchived.add(archived);
            continue;
          }
        }
        allActive.add(op);
      }

      final combinedPast = <Map<String, dynamic>>[
        ...expiredArchived.reversed,
        ...fetchedPast,
      ];
      final sortablePast =
          [
            for (var i = 0; i < combinedPast.length; i++)
              (
                op: combinedPast[i],
                seq: i,
                createdAt:
                    DateTime.tryParse(
                      combinedPast[i]['created_at']?.toString() ?? '',
                    ) ??
                    _fallbackSortDate,
              ),
          ]..sort((a, b) {
            final cmp = b.createdAt.compareTo(a.createdAt);
            return cmp != 0 ? cmp : a.seq.compareTo(b.seq);
          });

      final dedupedActive = _deduplicateById(allActive);
      final dedupedPast = _deduplicateById([
        for (final entry in sortablePast) entry.op,
      ]);

      setState(() {
        _profile = {
          ...profileRes,
          'avatar_url': parseHttpsUri(profileRes['avatar_url'])?.toString(),
        };
        _isAdmin = isAdmin;
        if (isAdmin && _selectedTab == 1) {
          _selectedTab = 0;
        }
        _activeOutpass = dedupedActive.isEmpty ? null : dedupedActive.first;
        _allActiveOutpasses = dedupedActive;
        _pastOutpasses = dedupedPast;
      });
      _syncTicker();
      _loadState.succeed();
      _setupRealtimeSubscription();
    } catch (e) {
      if (mounted && version == _fetchVersion) {
        _loadState.fail(e);
      }
    }
  }

  void _copyToken(String token) {
    unawaited(Clipboard.setData(ClipboardData(text: token)));
    unawaited(HapticFeedback.selectionClick());
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Copied pass token $token')));
  }

  Future<void> _updateOutpassStatus(String outpassId, String newStatus) async {
    final userId = _supabase.auth.currentUser?.id;
    if (mounted && userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to update an outpass.',
      );
      return;
    }
    if (!mounted ||
        userId == null ||
        _actionsBlocked ||
        !_updatingPasses.add(outpassId)) {
      return;
    }

    final originalActive = _activeOutpass;
    final originalAllActive = _allActiveOutpasses
        .map((pass) => Map<String, dynamic>.from(pass))
        .toList();
    final originalPast = _pastOutpasses
        .map((pass) => Map<String, dynamic>.from(pass))
        .toList();

    setState(() {
      final index = _allActiveOutpasses.indexWhere(
        (o) => o['id']?.toString() == outpassId,
      );
      if (index != -1) {
        final op = Map<String, dynamic>.from(
          _allActiveOutpasses.removeAt(index),
        );
        op['status'] = newStatus;
        if (newStatus == 'rejected' || newStatus == 'completed') {
          _pastOutpasses.insert(0, op);
        } else {
          _allActiveOutpasses.insert(index, op);
        }
      }
      _activeOutpass = _allActiveOutpasses.isEmpty
          ? null
          : _allActiveOutpasses.first;
    });

    try {
      await _supabase
          .from('outpasses')
          .update({'status': newStatus, 'approved_by': userId})
          .eq('id', outpassId)
          .inFilter('status', ['pending', 'Pending'])
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != userId) {
        throw const AppSessionExpiredException();
      }
      unawaited(HapticFeedback.lightImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            newStatus == 'approved' ? 'Outpass approved.' : 'Outpass updated.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _allActiveOutpasses = originalAllActive;
        _pastOutpasses = originalPast;
        _activeOutpass = originalActive;
      });
      showActionFailure(context, e, fallback: 'Could not update this pass.');
    } finally {
      _updatingPasses.remove(outpassId);
      if (mounted) {
        _syncTicker();
        await _fetchData();
      }
    }
  }

  Future<void> _confirmWithdrawPass(String rawPassId) async {
    final passId = rawPassId.trim();
    if (!mounted || _actionsBlocked || passId.isEmpty) return;

    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      showAppFailure(
        context,
        const AppSessionExpiredException(),
        fallback: 'Sign in to withdraw an outpass.',
      );
      return;
    }

    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (ctx) {
        final palette = AppPalette.of(ctx);
        return AlertDialog(
          backgroundColor: palette.isDark
              ? const Color(0xFF1C2721)
              : palette.surface0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Withdraw Request?',
            style: TextStyle(
              color: palette.ink900,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Text(
            'Are you sure you want to cancel this pending outpass request? You will be able to submit a new request immediately.',
            style: TextStyle(color: palette.ink700, fontSize: 13),
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('Keep It', style: TextStyle(color: palette.ink700)),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.statusDanger,
                  foregroundColor: palette.isDark
                      ? const Color(0xFF1F0B0D)
                      : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Withdraw',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true &&
        mounted &&
        !_isWithdrawing &&
        _updatingPasses.isEmpty &&
        _supabase.auth.currentUser?.id == userId &&
        _updatingPasses.add(passId)) {
      try {
        setState(() => _isWithdrawing = true);
        await withdrawPendingOutpass(
          _supabase,
          passId: passId,
          residentId: userId,
        );
        unawaited(HapticFeedback.lightImpact());
        if (!mounted) return;
        if (_supabase.auth.currentUser?.id != userId) {
          throw const AppSessionExpiredException();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Outpass request withdrawn.')),
        );
        await _fetchData();
      } catch (e) {
        if (!mounted) return;
        showActionFailure(
          context,
          e,
          fallback: 'Could not withdraw this request.',
        );
      } finally {
        _updatingPasses.remove(passId);
        if (mounted) setState(() => _isWithdrawing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final effectiveTab = _effectiveTab;
    final activeCount = _isAdmin
        ? _allActiveOutpasses.length
        : (_activeOutpass != null ? 1 : 0);

    return AnimatedContainer(
      duration: AppMotion.durationOf(context, AppMotion.emphasized),
      curve: AppMotion.move,
      color: palette.surface,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: PageContent(
          child: LoadStateView(
            state: _loadState,
            onRetry: _fetchData,
            loadingLabel: 'Loading outpasses',
            errorFallback: 'Could not load outpasses.',
            child: ListenableBuilder(
              listenable: _loadState,
              builder: (context, _) => Column(
                children: [
                  MotionSwitcher(
                    animateSize: true,
                    retainOutgoing: false,
                    child: _updatingPasses.isNotEmpty || _isWithdrawing
                        ? const MotionProgress(
                            key: ValueKey('updating-pass'),
                            child: LinearProgressIndicator(
                              semanticsLabel: 'Updating outpass',
                            ),
                          )
                        : const SizedBox.shrink(key: ValueKey('pass-idle')),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _fetchData,
                      color: palette.brand700,
                      backgroundColor: palette.cardColor,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        slivers: [
                          SliverToBoxAdapter(
                            child: MotionEntrance(
                              child: OutpassSegmentedControl(
                                selectedTab: effectiveTab,
                                isAdmin: _isAdmin,
                                activeCount: activeCount,
                                pastCount: _pastOutpasses.length,
                                onTabSelected: (index) {
                                  setState(() => _selectedTab = index);
                                },
                              ),
                            ),
                          ),
                          if (_isAdmin)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  4,
                                  20,
                                  8,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: MotionPress(
                                    child: FilledButton.icon(
                                      key: const ValueKey('scan-gate-pass-cta'),
                                      onPressed: () {
                                        unawaited(
                                          Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) => GateScannerScreen(
                                                client: widget.client,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                      style: FilledButton.styleFrom(
                                        backgroundColor: palette.brand700,
                                        foregroundColor: palette.onBrand,
                                        minimumSize: const Size(48, 48),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.qr_code_scanner_rounded,
                                        size: 18,
                                      ),
                                      label: const Text(
                                        'Scan Gate Pass',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ..._buildTabSlivers(palette, effectiveTab),
                          const SliverToBoxAdapter(
                            child: SizedBox(height: 100),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTabSlivers(AppPalette palette, int effectiveTab) {
    if (effectiveTab == 0) {
      if (_isAdmin) {
        return _buildOutpassSlivers(
          palette,
          _allActiveOutpasses,
          'ACTIVE PASSES',
          'No students have active gate passes.',
        );
      }
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0),
            child: MotionSwitcher(
              child: _activeOutpass != null
                  ? OutpassActivePassView(
                      activePass: _activeOutpass!,
                      profile: _profile,
                      actionsBlocked: _actionsBlocked,
                      onCopyToken: _copyToken,
                      onWithdraw: _confirmWithdrawPass,
                      onShowHelp: () =>
                          unawaited(showOutpassHelpSheet(context)),
                    )
                  : OutpassNoActivePassCard(
                      profile: _profile,
                      isAdmin: _isAdmin,
                      onRequestNew: () => setState(() => _selectedTab = 1),
                    ),
            ),
          ),
        ),
      ];
    }

    if (effectiveTab == 1) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0),
            child: MotionEntrance(
              key: const ValueKey('new-outpass-tab'),
              index: 1,
              child: NewOutpassRequestForm(
                key: const ValueKey('new-outpass-form'),
                profile: _profile,
                activePass: _activeOutpass,
                enabled: !_actionsBlocked,
                client: widget.client,
                onViewActivePass: () => setState(() => _selectedTab = 0),
                onPassCancelled: _fetchData,
                onSubmitted: () {
                  unawaited(_fetchData());
                  setState(() => _selectedTab = 0);
                },
              ),
            ),
          ),
        ),
      ];
    }

    return _buildOutpassSlivers(
      palette,
      _pastOutpasses,
      'PAST HISTORY',
      'No past outpasses yet.',
    );
  }

  List<Widget> _buildOutpassSlivers(
    AppPalette palette,
    List<Map<String, dynamic>> list,
    String title,
    String emptyMsg,
  ) {
    if (list.isEmpty) {
      return [
        SliverPadding(
          key: ValueKey('outpass-list-$title'),
          padding: const EdgeInsets.symmetric(horizontal: 20.0),
          sliver: MotionSliverList<Map<String, dynamic>>(
            key: ValueKey('outpass-rows-$title'),
            items: const [],
            itemKey: (op) =>
                op['id']?.toString().trim() ?? identityHashCode(op),
            itemBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 16.0,
            ),
            child: FrostedGlassCard(
              useBlur: false,
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
              borderRadius: 16,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: palette.mint100,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.history_toggle_off_rounded,
                      size: 26,
                      color: palette.brand700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No Records Found',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.ink900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    emptyMsg,
                    style: TextStyle(color: palette.ink700, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.ink700,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surface100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${list.length} ${list.length == 1 ? "record" : "records"}',
                    style: TextStyle(
                      color: palette.ink700,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      SliverPadding(
        key: ValueKey('outpass-list-$title'),
        padding: const EdgeInsets.symmetric(horizontal: 20.0),
        sliver: MotionSliverList<Map<String, dynamic>>(
          key: ValueKey('outpass-rows-$title'),
          items: list,
          itemKey: (op) {
            final id = op['id']?.toString().trim();
            return (id != null && id.isNotEmpty) ? id : identityHashCode(op);
          },
          itemBuilder: (context, op, index) {
            final status = (op['status'] as String? ?? 'pending').toLowerCase();
            final fullId = op['id']?.toString().trim() ?? '';

            Widget? actions;
            if (_isAdmin && status == 'pending' && fullId.isNotEmpty) {
              actions = SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    MotionPress(
                      enabled: !_actionsBlocked,
                      child: TextButton(
                        onPressed: _actionsBlocked
                            ? null
                            : () => _updateOutpassStatus(fullId, 'rejected'),
                        child: Text(
                          'Reject',
                          style: TextStyle(
                            color: _actionsBlocked
                                ? palette.ink500
                                : palette.statusDanger,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    MotionPress(
                      enabled: !_actionsBlocked,
                      child: ElevatedButton(
                        onPressed: _actionsBlocked
                            ? null
                            : () => _updateOutpassStatus(fullId, 'approved'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: palette.brand700,
                          foregroundColor: palette.onBrand,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Approve',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            return OutpassHistoryCard(
              key: ValueKey(fullId.isNotEmpty ? fullId : identityHashCode(op)),
              outpass: op,
              actions: actions,
            );
          },
        ),
      ),
    ];
  }
}
