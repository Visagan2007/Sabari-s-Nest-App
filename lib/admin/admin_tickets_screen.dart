import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/motion.dart';
import '../main.dart';
import '../shared/refresh_coordinator.dart';
import '../shared/load_state.dart';
import '../shared/app_state_widgets.dart';
import '../shared/app_failure.dart';
import '../shared/app_error_handler.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import 'admin_ticket_detail_screen.dart';

class AdminTicketsScreen extends StatefulWidget {
  const AdminTicketsScreen({super.key, this.onReturnHome});

  final VoidCallback? onReturnHome;

  @override
  State<AdminTicketsScreen> createState() => _AdminTicketsScreenState();
}

class _AdminTicketsScreenState extends State<AdminTicketsScreen> {
  final _supabase = Supabase.instance.client;
  final _loadState = LoadStateController();
  final _actionState = LoadStateController();
  final Set<String> _uncertainUpdates = {};
  late final _refresh = RefreshCoordinator(_loadTickets);
  final Set<String> _updatingTickets = {};

  List<Map<String, dynamic>> _tickets = [];
  RealtimeChannel? _realtimeChannel;

  // Filter state
  String _statusFilter =
      'All'; // 'All', 'Open', 'In Progress', 'Urgent', 'On Hold'
  String _categoryFilter = 'All';
  String _sortBy = 'newest'; // 'newest', 'priority', 'oldest'

  // Search state
  final _searchController = TextEditingController();
  String _searchQuery = '';

  // Stats
  int _openCount = 0;
  int _inProgressCount = 0;
  int _urgentCount = 0;

  // Categories list
  final List<String> _categories = [
    'All',
    'Electrical',
    'Plumbing',
    'Internet/Wi-Fi',
    'Housekeeping',
    'Furniture',
    'Mess/Food',
    'Doors & Locks',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _fetchTickets();
    _setupRealtime();

    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
  }

  void _setupRealtime() {
    _realtimeChannel = _supabase
        .channel('admin_tickets_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tickets',
          callback: (payload) {
            _refresh.schedule();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'profiles',
          callback: (payload) {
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
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchTickets() => _refresh.refresh();

  Future<void> _loadTickets() async {
    if (!mounted) return;
    _loadState.begin();
    final uncertainAtStart = Set<String>.of(_uncertainUpdates);

    try {
      final res = await _supabase
          .from('tickets')
          .select(
            'id, display_id, title, description, location, status, priority, created_at, updated_at, categories(id, name), profiles:student_id(id, name, room_no, bed_no, phone, avatar_url)',
          )
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 15));

      if (mounted) {
        setState(() {
          _tickets = List<Map<String, dynamic>>.from(res);
          _uncertainUpdates.removeAll(uncertainAtStart);
          _calculateStats();
        });
        _loadState.succeed(empty: _tickets.isEmpty);
      }
    } catch (e) {
      reportAppError(e, source: 'Admin tickets');
      if (mounted) {
        _loadState.fail(e);
      }
    }
  }

  void _calculateStats() {
    int open = 0;
    int inProgress = 0;
    int urgent = 0;

    for (final t in _tickets) {
      final s = (t['status'] ?? '').toString().trim().toLowerCase();
      final p = (t['priority'] ?? '').toString().trim().toLowerCase();

      if (s != 'resolved' && s != 'closed') {
        if (s == 'open') open++;
        if (s == 'in progress' || s == 'assigned') inProgress++;
        if (p == 'urgent' || p == 'high') urgent++;
      }
    }

    _openCount = open;
    _inProgressCount = inProgress;
    _urgentCount = urgent;
  }

  Color _getStatusColor(String status) {
    switch (status.trim().toLowerCase()) {
      case 'open':
        return const Color(0xFFF59E0B);
      case 'assigned':
      case 'in progress':
        return const Color(0xFF0284C7);
      case 'resolved':
      case 'closed':
        return const Color(0xFF10B981);
      case 'rejected':
        return ThemeColors.statusDanger;
      case 'on hold':
        return const Color(0xFF8B5CF6);
      default:
        return ThemeColors.ink500;
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority.trim().toLowerCase()) {
      case 'urgent':
        return ThemeColors.statusDanger;
      case 'high':
        return const Color(0xFFEA580C);
      case 'medium':
        return const Color(0xFFD97706);
      case 'low':
      default:
        return ThemeColors.ink500;
    }
  }

  IconData _getPriorityIcon(String priority) {
    switch (priority.trim().toLowerCase()) {
      case 'urgent':
        return Icons.emergency_rounded;
      case 'high':
        return Icons.warning_amber_rounded;
      case 'medium':
        return Icons.remove_rounded;
      case 'low':
      default:
        return Icons.arrow_downward_rounded;
    }
  }

  IconData _getCategoryIcon(String category) {
    final c = category.toLowerCase();
    if (c.contains('electric') || c.contains('fan') || c.contains('light')) {
      return Icons.bolt_rounded;
    }
    if (c.contains('plumb') ||
        c.contains('tap') ||
        c.contains('water') ||
        c.contains('geyser')) {
      return Icons.water_drop_rounded;
    }
    if (c.contains('wi-fi') || c.contains('wifi') || c.contains('internet')) {
      return Icons.wifi_rounded;
    }
    if (c.contains('clean') || c.contains('sweep') || c.contains('housekeep')) {
      return Icons.cleaning_services_rounded;
    }
    if (c.contains('furnit') ||
        c.contains('chair') ||
        c.contains('table') ||
        c.contains('bed')) {
      return Icons.chair_rounded;
    }
    if (c.contains('food') || c.contains('mess')) {
      return Icons.restaurant_rounded;
    }
    if (c.contains('door') || c.contains('lock')) return Icons.lock_rounded;
    return Icons.build_circle_rounded;
  }

  Color _getCategoryColor(String category) {
    final c = category.toLowerCase();
    if (c.contains('electric')) return const Color(0xFFF59E0B);
    if (c.contains('plumb')) return const Color(0xFF0284C7);
    if (c.contains('wi-fi') || c.contains('wifi')) {
      return const Color(0xFF8B5CF6);
    }
    if (c.contains('clean')) return const Color(0xFF10B981);
    if (c.contains('furnit')) return const Color(0xFFD97706);
    if (c.contains('food') || c.contains('mess')) {
      return const Color(0xFFEC4899);
    }
    if (c.contains('door') || c.contains('lock')) {
      return const Color(0xFF6366F1);
    }
    return ThemeColors.brand700;
  }

  Future<void> _callStudent(String? phone) async {
    if (!mounted) return;
    if (phone == null || phone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No phone number available for this resident.'),
        ),
      );
      return;
    }
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri.parse('tel:$cleanPhone');
    try {
      if (await launchUrl(uri)) return;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open phone dialer for $phone')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the phone dialer.')),
        );
      }
    }
  }

  Future<void> _quickUpdateStatus(
    Map<String, dynamic> ticket,
    String newStatus,
  ) async {
    final ticketId = ticket['id'].toString();
    final oldStatus = ticket['status']?.toString();
    if (!mounted ||
        !_loadState.hasLoaded ||
        _uncertainUpdates.contains(ticketId) ||
        _updatingTickets.isNotEmpty ||
        oldStatus == newStatus ||
        !_updatingTickets.add(ticketId)) {
      return;
    }

    _actionState.begin();
    setState(() {
      ticket['status'] = newStatus;
      _calculateStats();
    });

    try {
      await _supabase
          .from('tickets')
          .update({
            'status': newStatus,
            'updated_at': TimeService.nowUtc().toIso8601String(),
          })
          .eq('id', ticketId)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      _actionState.succeed();
      final user = _supabase.auth.currentUser;
      if (user != null) {
        try {
          await _supabase
              .from('ticket_activity')
              .insert({
                'ticket_id': ticketId,
                'actor_id': user.id,
                'action': 'status_changed',
                'old_value': oldStatus,
                'new_value': newStatus,
              })
              .timeout(const Duration(seconds: 15));
        } catch (_) {}
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${ticket['display_id'] ?? 'Ticket'} updated to $newStatus',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      reportAppError(e, source: 'Ticket status');
      _actionState.fail(e);
      if (mounted) {
        setState(() {
          if (AppFailure.from(e).isConnectionFailure) {
            _uncertainUpdates.add(ticketId);
          }
          // Refreshes can replace the map originally passed by the card.
          for (final current in _tickets) {
            if (current['id'].toString() == ticketId &&
                current['status'] == newStatus) {
              current['status'] = oldStatus;
            }
          }
          _calculateStats();
        });
        showActionFailure(
          context,
          e,
          fallback: 'Could not update ticket status.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingTickets.remove(ticketId));
        await _fetchTickets();
      } else {
        _updatingTickets.remove(ticketId);
      }
    }
  }

  void _openTicketDetail(Map<String, dynamic> ticket) {
    Navigator.push(
      context,
      MotionPageRoute(
        builder: (context) =>
            AdminTicketDetailScreen(ticketId: ticket['id'].toString()),
      ),
    ).then((_) {
      if (!mounted) return;
      widget.onReturnHome?.call();
      _fetchTickets();
    });
  }

  List<Map<String, dynamic>> _getFilteredTickets() {
    final filtered = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().trim().toLowerCase();
      // Exclude resolved and closed tickets
      if (s == 'resolved' || s == 'closed') return false;

      // 2. Status filter
      if (_statusFilter == 'Open' && s != 'open') return false;
      if (_statusFilter == 'In Progress' &&
          s != 'in progress' &&
          s != 'assigned') {
        return false;
      }
      final p = (t['priority'] ?? '').toString().trim().toLowerCase();
      if (_statusFilter == 'Urgent' && p != 'urgent' && p != 'high') {
        return false;
      }
      if (_statusFilter == 'On Hold' && s != 'on hold') return false;

      // 3. Category filter
      if (_categoryFilter != 'All') {
        final cat = t['categories'] is Map
            ? (t['categories']['name'] ?? '')
            : '';
        if (!cat.toString().toLowerCase().contains(
          _categoryFilter.toLowerCase(),
        )) {
          return false;
        }
      }

      // 4. Search query
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery;
        final displayId = (t['display_id'] ?? '').toString().toLowerCase();
        final title = (t['title'] ?? '').toString().toLowerCase();
        final desc = (t['description'] ?? '').toString().toLowerCase();
        final location = (t['location'] ?? '').toString().toLowerCase();
        final profile = t['profiles'] is Map ? t['profiles'] as Map : null;
        final studentName = (profile?['name'] ?? '').toString().toLowerCase();
        final roomNo = (profile?['room_no'] ?? '').toString().toLowerCase();

        final matches =
            displayId.contains(q) ||
            title.contains(q) ||
            desc.contains(q) ||
            location.contains(q) ||
            studentName.contains(q) ||
            roomNo.contains(q);
        if (!matches) return false;
      }

      return true;
    }).toList();

    if (filtered.length < 2) return filtered;

    final fallbackDate = DateTime(2000);
    final createdAtByTicket = {
      for (final ticket in filtered)
        ticket:
            DateTime.tryParse(ticket['created_at']?.toString() ?? '') ??
            fallbackDate,
    };
    const priorityWeights = {'urgent': 4, 'high': 3, 'medium': 2, 'low': 1};

    filtered.sort((a, b) {
      if (_sortBy == 'priority') {
        final pA =
            priorityWeights[(a['priority'] ?? '').toString().toLowerCase()] ??
            0;
        final pB =
            priorityWeights[(b['priority'] ?? '').toString().toLowerCase()] ??
            0;
        if (pA != pB) return pB.compareTo(pA);
      } else if (_sortBy == 'oldest') {
        return createdAtByTicket[a]!.compareTo(createdAtByTicket[b]!);
      }
      return createdAtByTicket[b]!.compareTo(createdAtByTicket[a]!);
    });

    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final filteredTickets = _getFilteredTickets();

    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: LoadStateView(
        state: _loadState,
        onRetry: _fetchTickets,
        loadingLabel: 'Loading tickets…',
        child: Column(
          children: [
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _updatingTickets.isNotEmpty
                  ? ListenableBuilder(
                      listenable: _actionState,
                      builder: (context, _) => Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _actionState.isSlow
                              ? 'The ticket update is taking longer than expected. Please wait before trying again.'
                              : 'Updating ticket…',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            MotionSwitcher(
              animateSize: true,
              retainOutgoing: false,
              child: _uncertainUpdates.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          const Text(
                            'Refresh tickets to confirm the last result before changing it again.',
                            textAlign: TextAlign.center,
                          ),
                          MotionPress(
                            child: TextButton(
                              onPressed: _fetchTickets,
                              child: const Text('Refresh tickets'),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _fetchTickets,
                color: ThemeColors.brand700,
                backgroundColor: ThemeColors.surface0,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            MotionEntrance(index: 0, child: _buildHeader()),
                            const SizedBox(height: 20),
                            MotionEntrance(
                              index: 1,
                              child: _buildStatsOverview(),
                            ),
                            const SizedBox(height: 20),
                            MotionEntrance(index: 2, child: _buildSearchBar()),
                            const SizedBox(height: 14),
                            MotionEntrance(
                              index: 3,
                              child: _buildFilterDropdowns(),
                            ),
                            const SizedBox(height: 16),
                            MotionEntrance(
                              index: 4,
                              child: _buildResultsHeader(
                                filteredTickets.length,
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                        ),
                      ),
                    ),

                    // Tickets Grid / List
                    SliverPadding(
                      padding: filteredTickets.isEmpty
                          ? EdgeInsets.zero
                          : const EdgeInsets.fromLTRB(20, 0, 20, 120),
                      sliver: SliverLayoutBuilder(
                        builder: (context, constraints) {
                          final isWide = constraints.crossAxisExtent >= 900;
                          if (isWide) {
                            final cardHeight =
                                ((constraints.crossAxisExtent - 16) / 2 / 2.1)
                                    .clamp(
                                      MediaQuery.textScalerOf(context)
                                              .scale(140) +
                                          60,
                                      double.infinity,
                                    );
                            return SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 2,
                                    mainAxisExtent: cardHeight,
                                    crossAxisSpacing: 16,
                                    mainAxisSpacing: 16,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) => MotionEntrance(
                                  key: ValueKey(filteredTickets[index]['id']),
                                  index: index,
                                  child: _buildAdminTicketCard(
                                    filteredTickets[index],
                                  ),
                                ),
                                childCount: filteredTickets.length,
                                findChildIndexCallback: (key) {
                                  if (key is! ValueKey) return null;
                                  final index = filteredTickets.indexWhere(
                                    (ticket) => ticket['id'] == key.value,
                                  );
                                  return index < 0 ? null : index;
                                },
                              ),
                            );
                          } else {
                            return MotionSliverList<Map<String, dynamic>>(
                              items: filteredTickets,
                              itemKey: (ticket) => ticket['id'].toString(),
                              itemBuilder: (context, ticket, index) => Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: _buildAdminTicketCard(ticket),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    if (filteredTickets.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 120),
                          child: MotionEntrance(child: _buildEmptyState()),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Ticket Hub',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.ink900,
                        letterSpacing: -0.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: ThemeColors.brand700.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: ThemeColors.brand700.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: ThemeColors.brand700,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'LIVE',
                          style: TextStyle(
                            color: ThemeColors.brand700,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Maintenance requests & resident assistance',
                style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Sort menu button
            PopupMenuButton<String>(
              initialValue: _sortBy,
              tooltip: 'Sort tickets',
              icon: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ThemeColors.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ThemeColors.borderCard),
                ),
                child: Icon(
                  Icons.sort_rounded,
                  size: 20,
                  color: ThemeColors.ink700,
                ),
              ),
              onSelected: (val) => setState(() => _sortBy = val),
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'newest',
                  child: Text('Newest First'),
                ),
                const PopupMenuItem(
                  value: 'priority',
                  child: Text('Priority: High to Low'),
                ),
                const PopupMenuItem(
                  value: 'oldest',
                  child: Text('Oldest (Pending Queue)'),
                ),
              ],
            ),
            const SizedBox(width: 8),
            // Refresh button
            BouncingButton(
              onTap: () {
                HapticFeedback.lightImpact();
                _fetchTickets();
              },
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ThemeColors.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ThemeColors.borderCard),
                ),
                child: Icon(
                  Icons.refresh_rounded,
                  size: 20,
                  color: ThemeColors.ink700,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatsOverview() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildMetricCard(
            title: 'Open Issues',
            count: _openCount,
            subtext: 'Needs triage',
            icon: Icons.pending_actions_rounded,
            color: const Color(0xFFF59E0B),
            isActive: _statusFilter == 'Open',
            onTap: () {
              setState(() {
                _statusFilter = _statusFilter == 'Open' ? 'All' : 'Open';
              });
            },
          ),
          const SizedBox(width: 12),
          _buildMetricCard(
            title: 'In Progress',
            count: _inProgressCount,
            subtext: 'Active repairs',
            icon: Icons.engineering_rounded,
            color: const Color(0xFF0284C7),
            isActive: _statusFilter == 'In Progress',
            onTap: () {
              setState(() {
                _statusFilter = _statusFilter == 'In Progress'
                    ? 'All'
                    : 'In Progress';
              });
            },
          ),
          const SizedBox(width: 12),
          _buildMetricCard(
            title: 'Urgent & High',
            count: _urgentCount,
            subtext: 'Immediate action',
            icon: Icons.emergency_rounded,
            color: ThemeColors.statusDanger,
            hasPulseDot: _urgentCount > 0,
            isActive: _statusFilter == 'Urgent',
            onTap: () {
              setState(() {
                _statusFilter = _statusFilter == 'Urgent' ? 'All' : 'Urgent';
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required int count,
    required String subtext,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    bool isActive = false,
    bool hasPulseDot = false,
  }) {
    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: AppMotion.durationOf(context, AppMotion.standard),
        curve: AppMotion.enter,
        width: 155,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isActive
              ? color.withValues(alpha: 0.08)
              : ThemeColors.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isActive ? color : ThemeColors.borderCard,
            width: isActive ? 1.8 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: ThemeColors.isDark ? 0.2 : 0.03,
              ),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 16, color: color),
                ),
                if (hasPulseDot)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            MotionSwitcher(
              retainOutgoing: false,
              child: Text(
                key: ValueKey(count),
                count.toString(),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: ThemeColors.ink900,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ThemeColors.ink700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtext,
              style: TextStyle(fontSize: 10, color: ThemeColors.ink500),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      decoration: BoxDecoration(
        color: ThemeColors.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: ThemeColors.isDark ? 0.15 : 0.02,
            ),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: ThemeColors.ink900, fontSize: 14),
        decoration: InputDecoration(
          hintText: 'Search by ticket ID, resident, room, or issue...',
          hintStyle: TextStyle(color: ThemeColors.ink500, fontSize: 13),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: ThemeColors.ink500,
            size: 20,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? MotionPress(
                  child: IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    color: ThemeColors.ink500,
                    onPressed: () => _searchController.clear(),
                  ),
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
      ),
    );
  }

  Widget _buildFilterDropdowns() {
    return Row(
      children: [
        Expanded(child: _buildStatusDropdown()),
        const SizedBox(width: 10),
        Expanded(child: _buildCategoryDropdown()),
      ],
    );
  }

  Widget _buildStatusDropdown() {
    final isFiltered = _statusFilter != 'All';
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ThemeColors.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFiltered ? ThemeColors.brand700 : ThemeColors.borderCard,
          width: isFiltered ? 1.5 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _statusFilter,
          isExpanded: true,
          dropdownColor: ThemeColors.surface0,
          borderRadius: BorderRadius.circular(12),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: ThemeColors.ink500,
            size: 20,
          ),
          style: TextStyle(
            color: ThemeColors.ink900,
            fontSize: 13,
            fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
          ),
          items: [
            DropdownMenuItem(
              value: 'All',
              child: Row(
                children: [
                  Icon(
                    Icons.filter_list_rounded,
                    size: 16,
                    color: ThemeColors.brand700,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('All Active', overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'Open',
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ThemeColors.statusWarning,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Open ($_openCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'In Progress',
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ThemeColors.statusInfo,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'In Progress ($_inProgressCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            DropdownMenuItem(
              value: 'Urgent',
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: ThemeColors.statusDanger,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Urgent Only ($_urgentCount)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          onChanged: (val) {
            if (val != null) {
              HapticFeedback.selectionClick();
              setState(() => _statusFilter = val);
            }
          },
        ),
      ),
    );
  }

  Widget _buildCategoryDropdown() {
    final isFiltered = _categoryFilter != 'All';
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: ThemeColors.cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isFiltered ? ThemeColors.brand700 : ThemeColors.borderCard,
          width: isFiltered ? 1.5 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _categoryFilter,
          isExpanded: true,
          dropdownColor: ThemeColors.surface0,
          borderRadius: BorderRadius.circular(12),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: ThemeColors.ink500,
            size: 20,
          ),
          style: TextStyle(
            color: ThemeColors.ink900,
            fontSize: 13,
            fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
          ),
          items: _categories.map((cat) {
            final isAll = cat == 'All';
            final catColor = _getCategoryColor(cat);
            final icon = isAll ? Icons.category_rounded : _getCategoryIcon(cat);

            return DropdownMenuItem<String>(
              value: cat,
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: isAll ? ThemeColors.brand700 : catColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isAll ? 'All Categories' : cat,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) {
              HapticFeedback.selectionClick();
              setState(() => _categoryFilter = val);
            }
          },
        ),
      ),
    );
  }

  Widget _buildResultsHeader(int count) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            '$count ${count == 1 ? 'ticket' : 'tickets'} found',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: ThemeColors.ink700,
            ),
          ),
        ),
        if (_searchQuery.isNotEmpty ||
            _statusFilter != 'All' ||
            _categoryFilter != 'All')
          GestureDetector(
            onTap: () {
              setState(() {
                _searchController.clear();
                _statusFilter = 'All';
                _categoryFilter = 'All';
              });
            },
            child: Text(
              'Reset filters',
              style: TextStyle(
                fontSize: 12,
                color: ThemeColors.brand700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAdminTicketCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'Open';
    final priority = ticket['priority']?.toString() ?? 'Medium';
    final displayId = ticket['display_id']?.toString() ?? 'TKT-0000';
    final title = ticket['title']?.toString() ?? 'Untitled Request';
    final description = ticket['description']?.toString() ?? '';
    final location = ticket['location']?.toString();

    final profile = ticket['profiles'] is Map
        ? ticket['profiles'] as Map
        : null;
    final category = ticket['categories'] is Map
        ? ticket['categories'] as Map
        : null;

    final studentName = profile?['name']?.toString() ?? 'Student';
    final studentRoom = profile?['room_no']?.toString();
    final studentPhone = profile?['phone']?.toString();
    final studentAvatar = profile?['avatar_url']?.toString();

    final catName = category?['name']?.toString() ?? 'General';
    final createdAt = DateTime.tryParse(ticket['created_at']?.toString() ?? '');
    final timeAgo = createdAt != null ? _getTimeAgo(createdAt) : '';

    final priorityColor = _getPriorityColor(priority);
    final statusColor = _getStatusColor(status);
    final catColor = _getCategoryColor(catName);

    // Is it past 24 hours and still open?
    final bool isOverdue =
        createdAt != null &&
        TimeService.nowUtc().difference(createdAt).inHours > 24 &&
        status.toLowerCase() == 'open';

    return BouncingButton(
      onTap: () => _openTicketDetail(ticket),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ThemeColors.cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isOverdue
                ? ThemeColors.statusDanger.withValues(alpha: 0.4)
                : ThemeColors.borderCard,
            width: isOverdue ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: ThemeColors.isDark ? 0.25 : 0.04,
              ),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Top Meta Bar
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Category Icon Badge
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: catColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            _getCategoryIcon(catName),
                            size: 14,
                            color: catColor,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          displayId,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                            fontSize: 13,
                          ),
                        ),
                        if (isOverdue) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ThemeColors.statusDanger.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.timer_outlined,
                                  size: 10,
                                  color: ThemeColors.statusDanger,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'OVERDUE',
                                  style: TextStyle(
                                    color: ThemeColors.statusDanger,
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),

                    // Priority Pill
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: priorityColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: priorityColor.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _getPriorityIcon(priority),
                            size: 11,
                            color: priorityColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            priority.toUpperCase(),
                            style: TextStyle(
                              color: priorityColor,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Title
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.ink900,
                    height: 1.25,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),

                if (description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 12,
                      color: ThemeColors.ink500,
                      height: 1.3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],

                const SizedBox(height: 8),

                // Location & Category chip
                Row(
                  children: [
                    if (location != null && location.isNotEmpty) ...[
                      Icon(
                        Icons.location_on_outlined,
                        size: 12,
                        color: ThemeColors.ink500,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        flex: 2,
                        child: Text(
                          location,
                          style: TextStyle(
                            fontSize: 11,
                            color: ThemeColors.ink500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '•',
                        style: TextStyle(
                          color: ThemeColors.ink300,
                          fontSize: 10,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        catName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: catColor,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      timeAgo,
                      style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: 12),
            Divider(color: ThemeColors.borderCard, height: 1),
            const SizedBox(height: 10),

            // Bottom Resident & Actions Row
            LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  // Resident Avatar
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: ThemeColors.brand700.withValues(
                      alpha: 0.15,
                    ),
                    backgroundImage:
                        studentAvatar != null && studentAvatar.isNotEmpty
                        ? NetworkImage(studentAvatar)
                        : null,
                    child: studentAvatar == null || studentAvatar.isEmpty
                        ? Text(
                            studentName.isNotEmpty
                                ? studentName[0].toUpperCase()
                                : 'S',
                            style: TextStyle(
                              color: ThemeColors.brand700,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          studentName,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: ThemeColors.ink900,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          studentRoom != null
                              ? 'Room $studentRoom'
                              : 'No room assigned',
                          style: TextStyle(
                            fontSize: 11,
                            color: ThemeColors.ink500,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Quick Call Button
                  if (studentPhone != null && studentPhone.isNotEmpty)
                    MotionPress(
                      child: IconButton(
                        icon: Icon(
                          Icons.phone_outlined,
                          size: 18,
                          color: ThemeColors.brand700,
                        ),
                        tooltip: 'Call $studentName',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        onPressed: () => _callStudent(studentPhone),
                      ),
                    ),

                  const SizedBox(width: 4),

                  // Quick Status Chip / Dropdown
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.6,
                    ),
                    child: _buildQuickStatusDropdown(
                      ticket,
                      status,
                      statusColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickStatusDropdown(
    Map<String, dynamic> ticket,
    String currentStatus,
    Color statusColor,
  ) {
    return PopupMenuButton<String>(
      tooltip: 'Change status',
      offset: const Offset(0, 36),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      enabled:
          _updatingTickets.isEmpty &&
          !_uncertainUpdates.contains(ticket['id'].toString()),
      onSelected: (newStatus) => _quickUpdateStatus(ticket, newStatus),
      itemBuilder: (context) => [
        _buildPopupMenuItem(
          'Open',
          Icons.hourglass_top_rounded,
          const Color(0xFFF59E0B),
        ),
        _buildPopupMenuItem(
          'In Progress',
          Icons.engineering_rounded,
          const Color(0xFF0284C7),
        ),
        _buildPopupMenuItem(
          'Resolved',
          Icons.check_circle_rounded,
          const Color(0xFF10B981),
        ),
        _buildPopupMenuItem(
          'On Hold',
          Icons.pause_circle_rounded,
          const Color(0xFF8B5CF6),
        ),
        _buildPopupMenuItem('Closed', Icons.cancel_rounded, ThemeColors.ink500),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: statusColor.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                currentStatus,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: statusColor,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down, size: 14, color: statusColor),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildPopupMenuItem(
    String status,
    IconData icon,
    Color color,
  ) {
    return PopupMenuItem<String>(
      value: status,
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Text(
            status,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final bool hasFilters =
        _searchQuery.isNotEmpty ||
        _statusFilter != 'All' ||
        _categoryFilter != 'All';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: ThemeColors.brand700.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                hasFilters
                    ? Icons.search_off_rounded
                    : Icons.check_circle_outline_rounded,
                size: 36,
                color: ThemeColors.brand700,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasFilters ? 'No matching tickets' : 'All caught up!',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: ThemeColors.ink900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasFilters
                  ? 'Try tweaking your search keywords or active filters.'
                  : 'No active maintenance issues currently logged.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: ThemeColors.ink500),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Reset All Filters'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                onPressed: () {
                  setState(() {
                    _searchController.clear();
                    _statusFilter = 'All';
                    _categoryFilter = 'All';
                  });
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _getTimeAgo(DateTime date) {
    final diff = TimeService.nowUtc().difference(date);
    if (diff.inDays > 1) return '${diff.inDays}d ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  }
}
