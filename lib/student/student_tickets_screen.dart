import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../core/state/refresh_coordinator.dart';
import '../shared/widgets/swipe_action_reveal.dart';
import '../shared/widgets/bouncing_button.dart';
import '../core/services/time_service.dart';
import '../core/network/app_error_handler.dart';
import '../core/network/app_failure.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/loading_skeletons.dart';
import '../core/state/load_state.dart';
import '../core/services/student_read_cache.dart';
import 'student_ticket_detail_screen.dart';

class StudentTicketsScreen extends StatefulWidget {
  const StudentTicketsScreen({super.key, this.onReturnHome});

  final VoidCallback? onReturnHome;

  @override
  State<StudentTicketsScreen> createState() => _StudentTicketsScreenState();
}

class _StudentTicketsScreenState extends State<StudentTicketsScreen> {
  static const _cacheKey = 'tickets';
  final _supabase = Supabase.instance.client;
  String? get _cacheScope =>
      StudentReadCache.scopeFor(_supabase.auth.currentSession);

  final _load = LoadStateController();
  final _formLoad = LoadStateController();
  late final _formRefresh = RefreshCoordinator(_loadFormData);
  late final _refresh = RefreshCoordinator(_loadTickets);
  bool _isSubmitting = false;
  bool _submissionUncertain = false;
  bool _formOpened = false;
  final Set<String> _cancellingTicketIds = {};
  final Set<String> _uncertainTicketIds = {};

  // Segmented Slider: 0 = Active Complaints, 1 = Raise Ticket
  int _selectedTab = 0;

  List<Map<String, dynamic>> _activeTickets = [];

  // Default Categories guaranteed to display even offline or before network sync
  List<Map<String, dynamic>> _categories = [
    {'id': 'Electrical', 'name': 'Electrical'},
    {'id': 'Plumbing', 'name': 'Plumbing'},
    {'id': 'Internet/Wi-Fi', 'name': 'Internet/Wi-Fi'},
    {'id': 'Housekeeping', 'name': 'Housekeeping'},
    {'id': 'Furniture', 'name': 'Furniture'},
    {'id': 'Mess/Food', 'name': 'Mess/Food'},
    {'id': 'Doors/Locks', 'name': 'Doors & Locks'},
    {'id': 'Other', 'name': 'Other'},
  ];

  List<Map<String, dynamic>> get _effectiveCategories {
    if (_categories.isNotEmpty) return _categories;
    return const [
      {'id': 'Electrical', 'name': 'Electrical'},
      {'id': 'Plumbing', 'name': 'Plumbing'},
      {'id': 'Internet/Wi-Fi', 'name': 'Internet/Wi-Fi'},
      {'id': 'Housekeeping', 'name': 'Housekeeping'},
      {'id': 'Furniture', 'name': 'Furniture'},
      {'id': 'Mess/Food', 'name': 'Mess/Food'},
      {'id': 'Doors/Locks', 'name': 'Doors & Locks'},
      {'id': 'Other', 'name': 'Other'},
    ];
  }

  // Active Tab Filters
  String _activeFilter = 'All'; // All, Open, In Progress, Urgent
  final _activeSearchController = TextEditingController();
  final _activeScrollController = ScrollController();
  String _activeSearchQuery = '';

  // User Profile Data
  String? _userRoom;
  RealtimeChannel? _ticketsChannel;
  RealtimeChannel? _profileChannel;

  // Raise Ticket Form Controllers
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _customLocationController = TextEditingController();
  String _selectedCategoryName = 'Electrical';
  String? _selectedCategoryId = 'Electrical';
  String _selectedLocation = 'My Room';
  String _selectedPriority = 'Medium';
  int? _selectedPresetIndex;
  final _presetInfoKey = GlobalKey();

  // Quick Issue Presets
  final List<_TicketPreset> _presets = const [
    _TicketPreset(
      label: 'Fan Problem',
      emoji: '⚡',
      title: 'Ceiling Fan Not Working / Slow',
      categoryKeyword: 'electrical',
      priority: 'Medium',
      defaultDesc: 'Ceiling fan is either not rotating properly or making excessive noise at speed.',
    ),
    _TicketPreset(
      label: 'Light Fused',
      emoji: '💡',
      title: 'Tube Light / Bulb Fused',
      categoryKeyword: 'electrical',
      priority: 'Medium',
      defaultDesc:
          'Room light is flickering or completely dead and needs replacement.',
    ),
    _TicketPreset(
      label: 'Tap Leaking',
      emoji: '🚰',
      title: 'Water Tap Leaking / Low Pressure',
      categoryKeyword: 'plumbing',
      priority: 'Medium',
      defaultDesc: 'Washroom tap is leaking continuously or has very low water pressure.',
    ),
    _TicketPreset(
      label: 'Geyser Issue',
      emoji: '🚿',
      title: 'Geyser Not Heating Water',
      categoryKeyword: 'plumbing',
      priority: 'High',
      defaultDesc: 'Water heater / geyser is not turning on or heating water.',
    ),
    _TicketPreset(
      label: 'Wi-Fi Problem',
      emoji: '📶',
      title: 'Wi-Fi Disconnected / No Internet',
      categoryKeyword: 'wifi',
      priority: 'High',
      defaultDesc: 'Unable to connect to hostel Wi-Fi network or connection drops frequently.',
    ),
    _TicketPreset(
      label: 'Room Cleaning',
      emoji: '🧹',
      title: 'Room / Washroom Cleaning Required',
      categoryKeyword: 'clean',
      priority: 'Low',
      defaultDesc: 'Daily sweep, mopping, and washroom sanitization requested.',
    ),
    _TicketPreset(
      label: 'Door Lock',
      emoji: '🚪',
      title: 'Door Lock / Handle Jammed',
      categoryKeyword: 'door',
      priority: 'High',
      defaultDesc: 'Room door lock is difficult to turn or latch is loose.',
    ),
    _TicketPreset(
      label: 'Broken Furniture',
      emoji: '🪑',
      title: 'Study Chair / Desk Damaged',
      categoryKeyword: 'furnit',
      priority: 'Low',
      defaultDesc:
          'Study table or chair leg is wobbly/broken and needs maintenance.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _fetchTickets();
    unawaited(_restoreTickets());
    _setupRealtime();

    _activeSearchController.addListener(() {
      setState(() {
        _activeSearchQuery = _activeSearchController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresh.bindTo(context);
    if (_formOpened) _formRefresh.bindTo(context);
  }

  @override
  void dispose() {
    _refresh.dispose();
    _formRefresh.dispose();
    _load.dispose();
    _formLoad.dispose();
    if (_ticketsChannel != null) {
      _supabase.removeChannel(_ticketsChannel!);
    }
    if (_profileChannel != null) {
      _supabase.removeChannel(_profileChannel!);
    }
    _activeSearchController.dispose();
    _activeScrollController.dispose();
    _titleController.dispose();
    _descController.dispose();
    _customLocationController.dispose();
    super.dispose();
  }

  Future<void> _fetchFormData() => _formRefresh.refresh();

  void _selectTab(int index) {
    if (_selectedTab == index) return;
    setState(() => _selectedTab = index);
    if (index == 1 && !_formOpened) {
      _formOpened = true;
      _formRefresh.bindTo(context);
      _setupFormRealtime();
      unawaited(_fetchFormData());
    }
  }

  Future<void> _loadFormData() async {
    if (!mounted) return;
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
            .retry(enabled: false),
      ], eagerError: true).timeout(StudentReadCache.requestTimeout);
      if (!mounted) return;
      if (_supabase.auth.currentUser?.id != userId) {
        throw const AppSessionExpiredException();
      }
      final profile = results[0] as Map<String, dynamic>?;
      final rawCategories = List<Map<String, dynamic>>.from(results[1] as List);
      final categories = <Map<String, dynamic>>[];
      for (final raw in rawCategories) {
        final name = raw['name']?.toString().trim() ?? '';
        if (name.isEmpty || categories.any((item) => item['name'] == name)) {
          continue;
        }
        categories.add({'id': raw['id']?.toString(), 'name': name});
      }
      for (final name in [
        'Electrical',
        'Plumbing',
        'Internet/Wi-Fi',
        'Housekeeping',
        'Furniture',
        'Mess/Food',
        'Doors & Locks',
        'Other',
      ]) {
        if (!categories.any(
          (item) => item['name'].toString().toLowerCase().contains(
            name.toLowerCase(),
          ),
        )) {
          categories.add({'id': name, 'name': name});
        }
      }
      final room = profile?['room_no']?.toString().trim();
      // Commit both reads together, preserving the last complete form snapshot
      // if either read fails or the account changes while they are pending.
      setState(() {
        final previousLocation = _userRoom == null
            ? 'My Room'
            : 'Room $_userRoom';
        _userRoom = room == null || room.isEmpty ? null : room;
        if (_selectedLocation == previousLocation) {
          _selectedLocation = _userRoom == null ? 'My Room' : 'Room $_userRoom';
        }
        _categories = categories;
        final matched = _categories.firstWhere(
          (item) => item['name'] == _selectedCategoryName,
          orElse: () => _categories.first,
        );
        _selectedCategoryId = matched['id']?.toString();
        _selectedCategoryName = matched['name'].toString();
      });
      _formLoad.succeed();
    } catch (error) {
      reportAppError(error, source: 'student.ticket_form');
      if (mounted) _formLoad.fail(error);
    }
  }

  Future<void> _fetchTickets() => _refresh.refresh();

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
          .retry(enabled: false)
          .timeout(StudentReadCache.requestTimeout);

      if (mounted) {
        if (_supabase.auth.currentUser?.id != user.id || _cacheScope != scope) {
          throw const AppSessionExpiredException();
        }
        final activeList = List<Map<String, dynamic>>.from(res).where((t) {
          final s = (t['status'] ?? '').toString().trim().toLowerCase();
          return s != 'resolved' && s != 'closed' && s != 'rejected';
        }).toList();
        setState(() {
          _activeTickets = activeList;
          _submissionUncertain = false;
          _uncertainTicketIds.clear();
        });
        _load.succeed(empty: activeList.isEmpty);
        if (scope != null && _cacheScope == scope) {
          unawaited(
            StudentReadCache.instance.write(scope, _cacheKey, activeList),
          );
        }
      }
    } catch (e) {
      final kind = AppFailure.from(e).kind;
      final accessLost =
          kind == FailureKind.permission || kind == FailureKind.sessionExpired;
      if (scope != null && accessLost) {
        unawaited(StudentReadCache.instance.remove(scope, _cacheKey));
      }
      if (mounted) {
        _load.fail(e);
        if (accessLost && _formOpened) _formLoad.fail(e);
      }
    }
  }

  void _setupRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    _ticketsChannel = _supabase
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
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .subscribe();
  }

  void _setupFormRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    _profileChannel = _supabase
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
          callback: (payload) {
            _formRefresh.schedule();
          },
        )
        .subscribe();
  }

  void _applyPreset(_TicketPreset preset, int index) {
    HapticFeedback.lightImpact();
    setState(() {
      _selectedPresetIndex = index;
      _titleController.text = preset.title;
      _selectedPriority = preset.priority;
      if (_descController.text.trim().isEmpty) {
        _descController.text = preset.defaultDesc;
      }

      // Try matching category
      for (final cat in _effectiveCategories) {
        final catName = (cat['name'] ?? '').toString().toLowerCase();
        if (catName.contains(preset.categoryKeyword)) {
          _selectedCategoryName = cat['name'].toString();
          _selectedCategoryId = cat['id']?.toString();
          break;
        }
      }
    });
  }

  void _showFancyPresetTooltip(BuildContext context) {
    HapticFeedback.lightImpact();
    final renderBox =
        _presetInfoKey.currentContext?.findRenderObject() as RenderBox?;
    final offset =
        renderBox?.localToGlobal(Offset.zero) ?? const Offset(60, 250);
    final size = renderBox?.size ?? const Size(20, 20);

    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;
    final isDark = ThemeColors.isDark;

    const double horizontalMargin = 20.0;
    final double cardWidth = screenWidth - (horizontalMargin * 2);
    final double iconCenterX = offset.dx + (size.width / 2);
    final double relativeX = (iconCenterX - horizontalMargin).clamp(
      16.0,
      cardWidth - 16.0,
    );
    final double alignX = ((relativeX / cardWidth) * 2.0) - 1.0;

    // Check if tooltip should open above or below
    const double estimatedTooltipHeight = 115.0;
    final bool showAbove =
        (offset.dy + size.height + 8 + estimatedTooltipHeight) >
        (screenHeight - 80);
    final double tooltipTop = showAbove
        ? (offset.dy - estimatedTooltipHeight - 8)
        : (offset.dy + size.height + 8);
    final double alignY = showAbove ? 1.0 : -1.0;

    final baseBgColor = isDark
        ? const Color(0xFF1E2D25)
        : const Color(0xFF263D36);
    final borderColor =
        (isDark ? const Color(0xFF81C784) : const Color(0xFF83BBAE)).withValues(
          alpha: 0.4,
        );

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Presets Info',
      barrierColor: Colors.black.withValues(alpha: 0.25),
      transitionDuration: AppMotion.durationOf(context, AppMotion.standard),
      pageBuilder: (dialogContext, anim1, anim2) => const SizedBox.shrink(),
      transitionBuilder: (dialogContext, anim, secondaryAnim, child) {
        final curvedAnim = anim.drive(CurveTween(curve: AppMotion.enter));

        return Stack(
          children: [
            // Tap outside to dismiss
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(dialogContext).pop(),
              ),
            ),

            // Animated Tooltip Popup with spring scale from the (i) icon
            Positioned(
              top: tooltipTop,
              left: horizontalMargin,
              right: horizontalMargin,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1).animate(curvedAnim),
                alignment: Alignment(alignX, alignY),
                child: FadeTransition(
                  opacity: curvedAnim,
                  child: Material(
                    color: Colors.transparent,
                    child: GestureDetector(
                      onTap: () => Navigator.of(dialogContext).pop(),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: isDark
                                    ? const [
                                        Color(0xFF1E2D25),
                                        Color(0xFF121B16),
                                      ]
                                    : const [
                                        Color(0xFF263D36),
                                        Color(0xFF182A24),
                                      ],
                              ),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: borderColor,
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.35),
                                  blurRadius: 18,
                                  spreadRadius: 1,
                                  offset: const Offset(0, 6),
                                ),
                                BoxShadow(
                                  color:
                                      (isDark
                                              ? const Color(0xFF81C784)
                                              : ThemeColors.brand700)
                                          .withValues(alpha: 0.18),
                                  blurRadius: 12,
                                  spreadRadius: 0,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF81C784)
                                            .withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: const Color(0xFF81C784)
                                              .withValues(alpha: 0.4),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.bolt_rounded,
                                            size: 11,
                                            color: Color(0xFF81C784),
                                          ),
                                          SizedBox(width: 2.5),
                                          Text(
                                            'AUTO-FILL',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              letterSpacing: 0.6,
                                              color: Color(0xFF81C784),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    const Expanded(
                                      child: Text(
                                        'Quick Presets',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: Colors.white.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Tap any preset card below to instantly set the category, urgency, and issue details.',
                                  style: TextStyle(
                                    color: Color(0xFFD4E3DC),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.normal,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Triangle Caret pointing directly to (i) icon
                          Positioned(
                            top: showAbove ? null : -6.0,
                            bottom: showAbove ? -6.0 : null,
                            left: relativeX - 6.0,
                            child: CustomPaint(
                              size: const Size(12, 7),
                              painter: _TooltipCaretPainter(
                                color: baseBgColor,
                                borderColor: borderColor,
                                isPointingUp: !showAbove,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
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

      // Only pass category_id if it's a valid DB UUID
      if (_selectedCategoryId != null &&
          RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(_selectedCategoryId!)) {
        ticketData['category_id'] = _selectedCategoryId;
      }

      final inserted = await _supabase
          .from('tickets')
          .insert(ticketData)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      // Log activity if possible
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

        // Reset form
        _titleController.clear();
        _descController.clear();
        _customLocationController.clear();
        _selectedPresetIndex = null;
        _selectedPriority = 'Medium';
        _selectedCategoryName = _effectiveCategories.first['name'].toString();
        _selectedCategoryId = _effectiveCategories.first['id']?.toString();
        _selectedLocation = _userRoom != null ? 'Room $_userRoom' : 'My Room';

        await _fetchTickets();
        if (!mounted) return;
        setState(() {
          _selectedTab = 0; // Switch to Active tab to view new ticket
        });
      }
    } catch (e) {
      if (mounted) {
        if (AppFailure.from(e).isConnectionFailure) {
          setState(() => _submissionUncertain = true);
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
    if (_uncertainTicketIds.contains(ticketId) ||
        _load.hasCachedSnapshot ||
        !_cancellingTicketIds.add(ticketId)) {
      return;
    }
    setState(() {});
    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: ThemeColors.surface0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Cancel Ticket?',
            style: TextStyle(
              color: ThemeColors.ink900,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          content: Text(
            'Are you sure you want to cancel ticket "$title"? This action will close the request.',
            style: TextStyle(color: ThemeColors.ink700, fontSize: 14),
          ),
          actions: [
            MotionPress(
              enabled: true,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(
                  'Keep Ticket',
                  style: TextStyle(
                    color: ThemeColors.ink500,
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
                  backgroundColor: ThemeColors.statusDanger,
                  foregroundColor: Colors.white,
                  elevation: 0,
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
        ),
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
          unawaited(_fetchTickets());
          if (mounted) {
            unawaited(HapticFeedback.lightImpact());
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Ticket cancelled.')));
          }
        } catch (e) {
          if (mounted) {
            if (AppFailure.from(e).isConnectionFailure) {
              setState(() => _uncertainTicketIds.add(ticketId));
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

  // --- Helpers for Category / Status Styling ---

  static IconData _getCategoryIcon(String? categoryName) {
    final name = (categoryName ?? '').toLowerCase();
    if (name.contains('electr') ||
        name.contains('power') ||
        name.contains('light')) {
      return Icons.bolt_rounded;
    }
    if (name.contains('plumb') ||
        name.contains('water') ||
        name.contains('tap')) {
      return Icons.water_drop_rounded;
    }
    if (name.contains('wifi') ||
        name.contains('internet') ||
        name.contains('network')) {
      return Icons.wifi_rounded;
    }
    if (name.contains('clean') ||
        name.contains('house') ||
        name.contains('sweep')) {
      return Icons.cleaning_services_rounded;
    }
    if (name.contains('furnit') ||
        name.contains('chair') ||
        name.contains('desk') ||
        name.contains('bed')) {
      return Icons.chair_rounded;
    }
    if (name.contains('mess') ||
        name.contains('food') ||
        name.contains('dining')) {
      return Icons.restaurant_rounded;
    }
    if (name.contains('secu') ||
        name.contains('door') ||
        name.contains('lock') ||
        name.contains('gate')) {
      return Icons.shield_rounded;
    }
    if (name.contains('room')) {
      return Icons.swap_horiz_rounded;
    }
    return Icons.handyman_rounded;
  }

  static Color _getCategoryColor(String? categoryName) {
    final name = (categoryName ?? '').toLowerCase();
    if (name.contains('electr') || name.contains('power')) {
      return const Color(0xFFF59E0B);
    }
    if (name.contains('plumb') || name.contains('water')) {
      return const Color(0xFF0284C7);
    }
    if (name.contains('wifi') || name.contains('internet')) {
      return const Color(0xFF8B5CF6);
    }
    if (name.contains('clean') || name.contains('house')) {
      return const Color(0xFF10B981);
    }
    if (name.contains('furnit')) {
      return const Color(0xFFD97706);
    }
    if (name.contains('mess') || name.contains('food')) {
      return const Color(0xFFF97316);
    }
    if (name.contains('secu') ||
        name.contains('door') ||
        name.contains('lock')) {
      return const Color(0xFF6366F1);
    }
    if (name.contains('room')) {
      return const Color(0xFF06B6D4);
    }
    return const Color(0xFF4B5563);
  }

  static Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'open':
        return const Color(0xFFF59E0B); // Amber
      case 'assigned':
      case 'in progress':
        return const Color(0xFF0284C7); // Cyan
      case 'resolved':
      case 'closed':
        return const Color(0xFF10B981); // Emerald
      case 'rejected':
        return const Color(0xFFEF4444); // Crimson
      case 'on hold':
        return const Color(0xFFEA580C); // Orange
      default:
        return const Color(0xFF6B7280);
    }
  }

  static Color _getPriorityColor(String priority) {
    switch (priority.trim().toLowerCase()) {
      case 'urgent':
        return const Color(0xFFEF4444);
      case 'high':
        return const Color(0xFFF97316);
      case 'medium':
        return const Color(0xFF3B82F6);
      case 'low':
      default:
        return const Color(0xFF10B981);
    }
  }

  String _getTimeAgo(DateTime date) {
    final diff = TimeService.nowUtc().difference(date);
    if (diff.inDays > 1) return '${diff.inDays}d ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  }

  // --- Main Build ---

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_load, _formLoad]),
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: Column(
        children: [
          if (_submissionUncertain || _uncertainTicketIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Could not confirm a ticket change. Refresh before trying again.',
                    ),
                  ),
                  MotionPress(
                    enabled: true,
                    child: TextButton(
                      onPressed: _fetchTickets,
                      child: const Text('Refresh tickets'),
                    ),
                  ),
                ],
              ),
            ),
          _buildSegmentedControl(),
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
                onRefresh: _selectedTab == 0 ? _fetchTickets : _fetchFormData,
                color: ThemeColors.brand700,
                backgroundColor: ThemeColors.surface0,
                child: MotionSwitcher(
                  retainOutgoing: false,
                  child: KeyedSubtree(
                    key: ValueKey(_selectedTab),
                    child: _buildCurrentTabView(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --- Segmented Slider Bar ---

  Widget _buildSegmentedControl() {
    final activeCount = _load.hasLoaded ? _activeTickets.length : 0;
    const tabCount = 2;
    final isDark = ThemeColors.isDark;

    return Container(
      color: ThemeColors.surface0,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.standard),
        curve: AppMotion.move,
        height: 44,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF141C18) : ThemeColors.surface100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.05),
            width: 1,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tabWidth = constraints.maxWidth / tabCount;
            return Stack(
              children: [
                // Sliding Active Indicator Pill with Spring Momentum
                AnimatedPositioned(
                  duration: AppMotion.durationOf(context, AppMotion.emphasized),
                  curve: AppMotion.move,
                  left: (_selectedTab * tabWidth) + 3,
                  top: 3,
                  bottom: 3,
                  width: tabWidth - 6,
                  child: AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.standard),
                    curve: AppMotion.enter,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: isDark
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF26332C), Color(0xFF1A2420)],
                            )
                          : null,
                      color: isDark ? null : Colors.white,
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF81C784).withValues(alpha: 0.4)
                            : ThemeColors.brand700.withValues(alpha: 0.25),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.45 : 0.08,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),

                // Interactive Tab Options
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSliderTab(
                      index: 0,
                      title: 'Active Complaints',
                      icon: Icons.pending_actions_rounded,
                      iconTurns: 0.05,
                      badgeCount: activeCount > 0 ? activeCount : null,
                      showLiveDot: activeCount > 0,
                    ),
                    _buildSliderTab(
                      index: 1,
                      title: 'Raise Ticket',
                      icon: Icons.add_circle_outline_rounded,
                      iconTurns: 0.25,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSliderTab({
    required int index,
    required String title,
    required IconData icon,
    double iconTurns = 0.0,
    int? badgeCount,
    bool showLiveDot = false,
  }) {
    final isActive = _selectedTab == index;
    final isDark = ThemeColors.isDark;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onTap: () {
            if (_selectedTab != index) {
              HapticFeedback.selectionClick();
              _selectTab(index);
            }
          },
          child: AnimatedOpacity(
            duration: AppMotion.durationOf(context, AppMotion.standard),
            curve: AppMotion.enter,
            opacity: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Animated Icon with Rotation & Spring Scale Pop
                      AnimatedRotation(
                        turns: isActive ? iconTurns : 0.0,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.emphasized,
                        ),
                        curve: AppMotion.move,
                        child: AnimatedScale(
                          scale: isActive ? 1.08 : 0.95,
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.move,
                          child: Icon(
                            icon,
                            size: 14,
                            color: isActive
                                ? (isDark
                                      ? const Color(0xFF81C784)
                                      : ThemeColors.brand700)
                                : ThemeColors.ink700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),

                      // Animated Label
                      AnimatedDefaultTextStyle(
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.standard,
                        ),
                        curve: AppMotion.enter,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: Theme.of(context).textTheme.labelLarge!.copyWith(
                          fontSize: 11.5,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.w500,
                          letterSpacing: -0.15,
                          color: isActive
                              ? (isDark ? Colors.white : ThemeColors.ink900)
                              : ThemeColors.ink700,
                        ),
                        child: Text(title),
                      ),

                      // Live Dot or Badge Counter
                      if (badgeCount != null) ...[
                        const SizedBox(width: 4),
                        AnimatedContainer(
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? (isDark
                                      ? const Color(0xFF81C784)
                                      : ThemeColors.brand700)
                                : (isDark
                                      ? const Color(0xFF1E2D25)
                                      : ThemeColors.mint100),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color:
                                  (isActive
                                          ? Colors.white
                                          : ThemeColors.brand700)
                                      .withValues(alpha: 0.25),
                              width: 0.8,
                            ),
                            boxShadow: isActive
                                ? [
                                    BoxShadow(
                                      color:
                                          (isDark
                                                  ? const Color(0xFF81C784)
                                                  : ThemeColors.brand700)
                                              .withValues(alpha: 0.25),
                                      blurRadius: 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Text(
                              '$badgeCount',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: isActive
                                    ? (isDark
                                          ? const Color(0xFF0F1A13)
                                          : Colors.white)
                                    : (isDark
                                          ? const Color(0xFF81C784)
                                          : ThemeColors.brand700),
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                      ] else if (showLiveDot) ...[
                        const SizedBox(width: 4),
                        Container(
                          width: 5.5,
                          height: 5.5,
                          decoration: BoxDecoration(
                            color: ThemeColors.brand700,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: ThemeColors.brand700.withValues(
                                  alpha: 0.6,
                                ),
                                blurRadius: 3,
                                spreadRadius: 0.5,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --- Current Tab Router ---

  Widget _buildCurrentTabView() {
    switch (_selectedTab) {
      case 1:
        return _buildRaiseTicketTab();
      case 0:
      default:
        return _buildActiveTab();
    }
  }

  // ==========================================
  // TAB 0: ACTIVE TICKETS
  // ==========================================

  Widget _buildActiveTab() {
    // If student has zero active tickets, show clean empty state immediately
    if (_activeTickets.isEmpty) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
        child: _buildEmptyActiveState(isFiltered: false),
      );
    }

    final filtered = <Map<String, dynamic>>[];
    var openCount = 0;
    var inProgressCount = 0;
    var urgentCount = 0;
    for (final ticket in _activeTickets) {
      final status = (ticket['status'] ?? '').toString().toLowerCase();
      final priority = (ticket['priority'] ?? '').toString().toLowerCase();
      final isOpen = status == 'open';
      final isInProgress = status == 'in progress' || status == 'assigned';
      final isUrgent = priority == 'urgent';
      if (isOpen) openCount++;
      if (isInProgress) inProgressCount++;
      if (isUrgent) urgentCount++;

      if (_activeFilter == 'Open' && !isOpen) continue;
      if (_activeFilter == 'In Progress' && !isInProgress) {
        continue;
      }
      if (_activeFilter == 'Urgent' && !isUrgent) continue;

      if (_activeSearchQuery.isNotEmpty) {
        final matches =
            (ticket['title'] ?? '').toString().toLowerCase().contains(
              _activeSearchQuery,
            ) ||
            (ticket['description'] ?? '').toString().toLowerCase().contains(
              _activeSearchQuery,
            ) ||
            (ticket['location'] ?? '').toString().toLowerCase().contains(
              _activeSearchQuery,
            ) ||
            (ticket['display_id'] ?? '').toString().toLowerCase().contains(
              _activeSearchQuery,
            );
        if (!matches) continue;
      }
      filtered.add(ticket);
    }

    return CustomScrollView(
      controller: _activeScrollController,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MotionEntrance(
                      index: 0,
                      child: _buildActiveStatsBar(
                        openCount,
                        inProgressCount,
                        urgentCount,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
              PinnedHeaderSliver(
                child: Container(
                  color: ThemeColors.surface,
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _buildActiveFilters(
                    openCount,
                    inProgressCount,
                    urgentCount,
                  ),
                ),
              ),
              if (filtered.isEmpty)
                SliverToBoxAdapter(
                  child: _buildEmptyActiveState(isFiltered: true),
                ),
              MotionSliverList<Map<String, dynamic>>(
                items: filtered,
                itemKey: (ticket) =>
                    ticket['id'] ??
                    ticket['display_id'] ??
                    '${ticket['created_at']}-${ticket['title']}',
                itemBuilder: (context, ticket, index) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwipeActionReveal(
                      key: ValueKey('student-ticket-actions-${ticket['id']}'),
                      onAction: () => _openTicketDetail(ticket),
                      child: _buildTicketCard(ticket, isActive: true),
                    ),
                    if (index < filtered.length - 1) const SizedBox(height: 14),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActiveStatsBar(int open, int inProgress, int urgent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
      ),
      child: Row(
        children: [
          _buildStatItem(
            'Queued',
            '$open',
            const Color(0xFFF59E0B),
            Icons.hourglass_top_rounded,
          ),
          Container(width: 1, height: 32, color: ThemeColors.borderCard),
          _buildStatItem(
            'In Progress',
            '$inProgress',
            const Color(0xFF0284C7),
            Icons.construction_rounded,
          ),
          Container(width: 1, height: 32, color: ThemeColors.borderCard),
          _buildStatItem(
            'Urgent',
            '$urgent',
            const Color(0xFFEF4444),
            Icons.priority_high_rounded,
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(
    String label,
    String value,
    Color color,
    IconData icon,
  ) {
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.ink900,
                    height: 1.1,
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: ThemeColors.ink500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFilters(int open, int inProgress, int urgent) {
    return Column(
      children: [
        // Search Input
        Container(
          height: 40,
          decoration: BoxDecoration(
            color: ThemeColors.surface0,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ThemeColors.borderCard),
          ),
          child: TextField(
            controller: _activeSearchController,
            style: TextStyle(fontSize: 13, color: ThemeColors.ink900),
            decoration: InputDecoration(
              hintText: 'Search complaints by title, ID, or room...',
              hintStyle: TextStyle(fontSize: 12.5, color: ThemeColors.ink500),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: ThemeColors.ink500,
              ),
              suffixIcon: _activeSearchQuery.isNotEmpty
                  ? GestureDetector(
                      onTap: () => _activeSearchController.clear(),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: ThemeColors.ink500,
                      ),
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Filter Pills
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              _buildFilterChip(
                'All',
                'All (${_activeTickets.length})',
                _activeFilter == 'All',
                () {
                  setState(() => _activeFilter = 'All');
                },
              ),
              const SizedBox(width: 8),
              _buildFilterChip(
                'Open',
                'Queued ($open)',
                _activeFilter == 'Open',
                () {
                  setState(() => _activeFilter = 'Open');
                },
              ),
              const SizedBox(width: 8),
              _buildFilterChip(
                'In Progress',
                'In Progress ($inProgress)',
                _activeFilter == 'In Progress',
                () {
                  setState(() => _activeFilter = 'In Progress');
                },
              ),
              if (urgent > 0) ...[
                const SizedBox(width: 8),
                _buildFilterChip(
                  'Urgent',
                  'Urgent ($urgent)',
                  _activeFilter == 'Urgent',
                  () {
                    setState(() => _activeFilter = 'Urgent');
                  },
                  isDanger: true,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFilterChip(
    String key,
    String label,
    bool isSelected,
    VoidCallback onTap, {
    bool isDanger = false,
  }) {
    final isDark = ThemeColors.isDark;
    final activeColor = isDanger
        ? ThemeColors.statusDanger
        : (isDark ? const Color(0xFF81C784) : ThemeColors.brand700);

    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.micro),
        curve: AppMotion.enter,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? activeColor.withValues(alpha: 0.15)
              : ThemeColors.surface0,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? activeColor : ThemeColors.borderCard,
            width: isSelected ? 1.2 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? activeColor : ThemeColors.ink700,
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyActiveState({required bool isFiltered}) {
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(32),
      width: double.infinity,
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ThemeColors.borderCard),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: (isFiltered ? ThemeColors.ink300 : const Color(0xFF10B981))
                  .withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isFiltered ? Icons.search_off_rounded : Icons.task_alt_rounded,
              size: 40,
              color: isFiltered ? ThemeColors.ink500 : const Color(0xFF10B981),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isFiltered
                ? 'No complaints match your filters'
                : 'All clear! No active complaints',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: ThemeColors.ink900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Try adjusting your search terms or clearing status filters.'
                : 'Everything in your room is running smoothly. Something broken? Tap below to raise a quick ticket.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: ThemeColors.ink500,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          if (isFiltered)
            MotionPress(
              enabled: true,
              child: TextButton(
                onPressed: () {
                  _activeSearchController.clear();
                  setState(() => _activeFilter = 'All');
                },
                child: const Text('Reset Filters'),
              ),
            )
          else
            BouncingButton(
              onTap: () {
                HapticFeedback.selectionClick();
                _selectTab(1);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [ThemeColors.brand700, const Color(0xFF2E7D32)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: ThemeColors.brand700.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Raise a Maintenance Ticket',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================
  // TICKET CARD COMPONENT (Digital Pass Look)
  // ==========================================

  void _openTicketDetail(Map<String, dynamic> ticket) {
    final ticketId = ticket['id']?.toString();
    if (ticketId == null || ticketId.isEmpty) return;
    final scope = _cacheScope;
    Navigator.push(
      context,
      MotionPageRoute(
        builder: (context) => StudentTicketDetailScreen(
          ticketId: ticketId,
          initialTicket: ticket,
          initialTicketScope: scope,
        ),
      ),
    ).then((_) {
      if (!mounted) return;
      widget.onReturnHome?.call();
      _fetchTickets();
    });
  }

  Widget _buildTicketCard(
    Map<String, dynamic> ticket, {
    required bool isActive,
  }) {
    final isDark = ThemeColors.isDark;
    final status = (ticket['status'] ?? 'Open').toString();
    final priority = (ticket['priority'] ?? 'Medium').toString();
    final s = status.trim().toLowerCase();
    final p = priority.trim().toLowerCase();
    final title = ticket['title'] ?? 'Maintenance Request';
    final desc = ticket['description'] ?? '';
    final loc = ticket['location'] ?? 'Hostel';
    final rawDisplayId = ticket['display_id']?.toString().trim();
    final rawId = ticket['id']?.toString() ?? '';
    final displayId = (rawDisplayId != null && rawDisplayId.isNotEmpty)
        ? rawDisplayId
        : (rawId.isNotEmpty
              ? 'TKT-${rawId.substring(0, rawId.length < 6 ? rawId.length : 6).toUpperCase()}'
              : 'TKT-0000');
    final createdAt =
        DateTime.tryParse(ticket['created_at']?.toString() ?? '') ??
        TimeService.nowUtc();
    final timeAgo = _getTimeAgo(createdAt);

    final catData = ticket['categories'];
    final catName = catData is Map
        ? catData['name']?.toString()
        : 'Maintenance';
    final catIcon = _getCategoryIcon(catName);
    final catColor = _getCategoryColor(catName);

    final statusColor = _getStatusColor(status);
    final priorityColor = _getPriorityColor(priority);

    return BouncingButton(
      onTap: () => _openTicketDetail(ticket),
      child: Container(
        decoration: BoxDecoration(
          color: ThemeColors.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: p == 'urgent'
                ? ThemeColors.statusDanger.withValues(alpha: 0.4)
                : ThemeColors.borderCard,
            width: p == 'urgent' ? 1.4 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row: Display ID, Category, Time, Priority
            Row(
              children: [
                // Category Icon
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: catColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(catIcon, size: 18, color: catColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            displayId,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                              color: ThemeColors.ink700,
                            ),
                          ),
                          Text(
                            '• $catName',
                            style: TextStyle(
                              fontSize: 11,
                              color: ThemeColors.ink500,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 11,
                            color: ThemeColors.ink500,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              timeAgo,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.location_on_outlined,
                            size: 11,
                            color: ThemeColors.ink500,
                          ),
                          const SizedBox(width: 2),
                          Expanded(
                            child: Text(
                              loc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: ThemeColors.ink500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Priority Badge
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: priorityColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: priorityColor.withValues(alpha: 0.25),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p == 'urgent')
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: priorityColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      Text(
                        priority,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: priorityColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Title
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: ThemeColors.ink900,
                letterSpacing: -0.2,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),

            if (desc.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                desc,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: ThemeColors.ink500,
                  height: 1.35,
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Visual Progress Pipeline
            _buildProgressPipeline(status),

            const SizedBox(height: 12),

            // Footer: Status Pill + Actions
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 8,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        s == 'resolved' || s == 'closed'
                            ? Icons.check_circle_rounded
                            : (s == 'in progress' || s == 'assigned'
                                  ? Icons.construction_rounded
                                  : Icons.hourglass_empty_rounded),
                        size: 13,
                        color: statusColor,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        status,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),

                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (s == 'open' && !_load.hasCachedSnapshot) ...[
                      BouncingButton(
                        onTap:
                            _cancellingTicketIds.contains(rawId) ||
                                _uncertainTicketIds.contains(rawId)
                            ? null
                            : () => _cancelTicket(rawId, title, status),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Text(
                            _cancellingTicketIds.contains(rawId)
                                ? 'Cancelling…'
                                : 'Cancel',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: ThemeColors.statusDanger,
                            ),
                          ),
                        ),
                      ),
                    ],
                    TextButton.icon(
                      onPressed: () => _openTicketDetail(ticket),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                      label: const Text('View Details'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // Visual 3-Stage Progress Pipeline
  Widget _buildProgressPipeline(String status) {
    final s = status.trim().toLowerCase();
    int currentStep =
        1; // 1 = Submitted, 2 = Assigned/In Progress, 3 = Resolved
    if (s == 'in progress' || s == 'assigned') currentStep = 2;
    if (s == 'resolved' || s == 'closed') currentStep = 3;

    final isDark = ThemeColors.isDark;
    final activeColor = (s == 'resolved' || s == 'closed')
        ? const Color(0xFF10B981)
        : (isDark ? const Color(0xFF81C784) : ThemeColors.brand700);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: ThemeColors.borderCard.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          _buildPipelineStep(1, 'Logged', currentStep >= 1, activeColor),
          Expanded(
            child: Container(
              height: 2,
              color: currentStep >= 2 ? activeColor : ThemeColors.borderCard,
            ),
          ),
          _buildPipelineStep(2, 'In Progress', currentStep >= 2, activeColor),
          Expanded(
            child: Container(
              height: 2,
              color: currentStep >= 3 ? activeColor : ThemeColors.borderCard,
            ),
          ),
          _buildPipelineStep(3, 'Resolved', currentStep >= 3, activeColor),
        ],
      ),
    );
  }

  Widget _buildPipelineStep(
    int step,
    String label,
    bool isDone,
    Color activeColor,
  ) {
    return Flexible(
      flex: 3,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: isDone ? activeColor : Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: isDone ? activeColor : ThemeColors.ink500,
                width: 1.5,
              ),
            ),
            child: isDone
                ? const Icon(Icons.check, size: 9, color: Colors.white)
                : null,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isDone ? FontWeight.bold : FontWeight.normal,
                color: isDone ? ThemeColors.ink900 : ThemeColors.ink500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: RAISE TICKET FORM
  // ==========================================

  Widget _buildRaiseTicketTab() {
    final isDark = ThemeColors.isDark;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Category Picker
          MotionEntrance(
            index: 0,
            child: Text(
              'Category *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: ThemeColors.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(index: 0, child: _buildCategoryGrid()),
          const SizedBox(height: 20),

          // Quick Issue Presets Title & Info Tooltip
          MotionEntrance(
            index: 1,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    'Quick Issue Presets',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: ThemeColors.ink900,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                BouncingButton(
                  onTap: () => _showFancyPresetTooltip(context),
                  child: Container(
                    key: _presetInfoKey,
                    padding: const EdgeInsets.all(3.5),
                    decoration: BoxDecoration(
                      color:
                          (isDark
                                  ? const Color(0xFF81C784)
                                  : ThemeColors.brand700)
                              .withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color:
                            (isDark
                                    ? const Color(0xFF81C784)
                                    : ThemeColors.brand700)
                                .withValues(alpha: 0.35),
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.info_rounded,
                      size: 13,
                      color: isDark
                          ? const Color(0xFF81C784)
                          : ThemeColors.brand700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Presets Carousel
          MotionEntrance(
            index: 2,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: List.generate(_presets.length, (i) {
                  final preset = _presets[i];
                  final isSelected = _selectedPresetIndex == i;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: BouncingButton(
                      onTap: () => _applyPreset(preset, i),
                      child: AnimatedContainer(
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.micro,
                        ),
                        curve: AppMotion.enter,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? (isDark
                                    ? const Color(0xFF1E2D25)
                                    : ThemeColors.mint100)
                              : ThemeColors.surface0,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? (isDark
                                      ? const Color(0xFF81C784)
                                      : ThemeColors.brand700)
                                : ThemeColors.borderCard,
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              preset.emoji,
                              style: const TextStyle(fontSize: 14),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              preset.label,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isSelected
                                    ? (isDark
                                          ? const Color(0xFF81C784)
                                          : ThemeColors.brand700)
                                    : ThemeColors.ink700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Location Selector
          MotionEntrance(
            index: 3,
            child: Text(
              'Location *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: ThemeColors.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(index: 3, child: _buildLocationSelector()),
          const SizedBox(height: 20),

          // Priority Selector
          MotionEntrance(
            index: 4,
            child: Text(
              'Priority Level *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: ThemeColors.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(index: 4, child: _buildPrioritySelector()),
          const SizedBox(height: 20),

          // Title
          MotionEntrance(
            index: 5,
            child: Text(
              'Complaint Title *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: ThemeColors.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 5,
            child: TextField(
              controller: _titleController,
              style: TextStyle(fontSize: 14, color: ThemeColors.ink900),
              decoration: InputDecoration(
                hintText: 'e.g. Washroom tap is continuously leaking',
                hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 13),
                filled: true,
                fillColor: ThemeColors.surface0,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: ThemeColors.borderCard),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: ThemeColors.borderCard),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: isDark
                        ? const Color(0xFF81C784)
                        : ThemeColors.brand700,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Description
          MotionEntrance(
            index: 6,
            child: Text(
              'Detailed Description *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: ThemeColors.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 6,
            child: TextField(
              controller: _descController,
              maxLines: 4,
              style: TextStyle(fontSize: 13.5, color: ThemeColors.ink900),
              decoration: InputDecoration(
                hintText: 'Please provide extra details (e.g. Which tap? When did it start? Specific floor/room details...)',
                hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 12.5),
                filled: true,
                fillColor: ThemeColors.surface0,
                contentPadding: const EdgeInsets.all(16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: ThemeColors.borderCard),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: ThemeColors.borderCard),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: isDark
                        ? const Color(0xFF81C784)
                        : ThemeColors.brand700,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),

          // Submit Button
          MotionEntrance(
            index: 7,
            child: SizedBox(
              width: double.infinity,
              child: BouncingButton(
                onTap: _isSubmitting || _submissionUncertain
                    ? null
                    : _submitTicket,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isDark
                          ? const [Color(0xFF2E7D32), Color(0xFF1B5E20)]
                          : [ThemeColors.brand700, const Color(0xFF2E7D32)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: ThemeColors.brand700.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: MotionSwitcher(
                      child: _isSubmitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: MotionProgress(
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              ),
                            )
                          : const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.send_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    'Submit Complaint Ticket',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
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

  Widget _buildCategoryGrid() {
    return Wrap(
      spacing: 7,
      runSpacing: 8,
      children: _effectiveCategories.map((cat) {
        final catName = cat['name'] as String;
        final isSelected =
            _selectedCategoryName.toLowerCase() == catName.toLowerCase();
        final icon = _getCategoryIcon(catName);
        final color = _getCategoryColor(catName);

        return BouncingButton(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              _selectedCategoryName = catName;
              _selectedCategoryId = cat['id'];
              _selectedPresetIndex = null;
            });
          },
          child: AnimatedContainer(
            duration: AppMotion.durationOf(context, AppMotion.micro),
            curve: AppMotion.enter,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
            decoration: BoxDecoration(
              color: isSelected
                  ? color.withValues(alpha: 0.15)
                  : ThemeColors.surface0,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected ? color : ThemeColors.borderCard,
                width: 1.2,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: isSelected ? color : ThemeColors.ink500,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    catName,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isSelected ? color : ThemeColors.ink700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildLocationSelector() {
    final roomLabel = _userRoom != null ? 'Room $_userRoom' : 'My Room';
    final locations = [
      roomLabel,
      'Washroom',
      'Corridor / Floor',
      'Mess Hall',
      'Other',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 8,
          children: locations.map((loc) {
            final isSelected = _selectedLocation == loc;
            return BouncingButton(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _selectedLocation = loc);
              },
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.micro),
                curve: AppMotion.enter,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? (ThemeColors.isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                            .withValues(alpha: 0.15)
                      : ThemeColors.surface0,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected
                        ? (ThemeColors.isDark
                              ? const Color(0xFF81C784)
                              : ThemeColors.brand700)
                        : ThemeColors.borderCard,
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      loc == roomLabel
                          ? Icons.hotel_rounded
                          : Icons.location_on_outlined,
                      size: 14,
                      color: isSelected
                          ? (ThemeColors.isDark
                                ? const Color(0xFF81C784)
                                : ThemeColors.brand700)
                          : ThemeColors.ink500,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        loc,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isSelected
                              ? (ThemeColors.isDark
                                    ? const Color(0xFF81C784)
                                    : ThemeColors.brand700)
                              : ThemeColors.ink700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        if (_selectedLocation == 'Other') ...[
          const SizedBox(height: 10),
          TextField(
            controller: _customLocationController,
            style: TextStyle(fontSize: 13, color: ThemeColors.ink900),
            decoration: InputDecoration(
              hintText: 'Specify location (e.g. 2nd Floor Balcony, Gym Area)',
              hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 12.5),
              filled: true,
              fillColor: ThemeColors.surface0,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: ThemeColors.borderCard),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: ThemeColors.borderCard),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPrioritySelector() {
    final priorities = ['Low', 'Medium', 'High', 'Urgent'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: priorities.map((p) {
            final isSelected = _selectedPriority == p;
            final color = _getPriorityColor(p);

            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: BouncingButton(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedPriority = p);
                  },
                  child: AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.micro),
                    curve: AppMotion.enter,
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? color.withValues(alpha: 0.15)
                          : ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? color : ThemeColors.borderCard,
                        width: isSelected ? 1.5 : 1.0,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        p,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.w600,
                          color: isSelected ? color : ThemeColors.ink700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (_selectedPriority == 'Urgent') ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ThemeColors.statusDanger.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: ThemeColors.statusDanger.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: ThemeColors.statusDanger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Urgent alerts are dispatched immediately to maintenance leads. Please use only for safety hazards, sparking, or water flooding.',
                    style: TextStyle(
                      fontSize: 11,
                      color: ThemeColors.statusDanger,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// Preset Model
class _TicketPreset {
  final String label;
  final String emoji;
  final String title;
  final String categoryKeyword;
  final String priority;
  final String defaultDesc;

  const _TicketPreset({
    required this.label,
    required this.emoji,
    required this.title,
    required this.categoryKeyword,
    required this.priority,
    required this.defaultDesc,
  });
}

// Custom Painter for Animated Tooltip Speech Bubble Caret
class _TooltipCaretPainter extends CustomPainter {
  final Color color;
  final Color borderColor;
  final bool isPointingUp;

  const _TooltipCaretPainter({
    required this.color,
    required this.borderColor,
    required this.isPointingUp,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    if (isPointingUp) {
      path.moveTo(0, size.height);
      path.lineTo(size.width / 2, 0);
      path.lineTo(size.width, size.height);
      path.close();

      canvas.drawPath(path, paint);

      final borderPath = Path()
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height);
      canvas.drawPath(borderPath, borderPaint);
    } else {
      path.moveTo(0, 0);
      path.lineTo(size.width / 2, size.height);
      path.lineTo(size.width, 0);
      path.close();

      canvas.drawPath(path, paint);

      final borderPath = Path()
        ..moveTo(0, 0)
        ..lineTo(size.width / 2, size.height)
        ..lineTo(size.width, 0);
      canvas.drawPath(borderPath, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TooltipCaretPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.isPointingUp != isPointingUp;
}
