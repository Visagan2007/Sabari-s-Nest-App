import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme/motion.dart';
import '../core/theme/app_theme.dart';
import '../core/state/admin_actions_bus.dart';
import '../core/network/app_error_handler.dart';

import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/bouncing_button.dart';
import '../core/state/load_state.dart';
import '../core/state/refresh_coordinator.dart';

class AdminApprovalsScreen extends StatefulWidget {
  const AdminApprovalsScreen({super.key});

  @override
  State<AdminApprovalsScreen> createState() => _AdminApprovalsScreenState();
}

class _AdminApprovalsScreenState extends State<AdminApprovalsScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();

  final _loadState = LoadStateController();
  late final _refresh = RefreshCoordinator(_loadResidents);
  List<Map<String, dynamic>> _allResidents = [];
  RealtimeChannel? _realtimeChannel;

  final Set<String> _processingUsers = {};
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
    _fetchResidents();
    _setupRealtime();
  }

  void _setupRealtime() {
    _realtimeChannel = _supabase
        .channel('admin_approvals_realtime')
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
    _refresh.dispose();
    if (_realtimeChannel != null) {
      _supabase.removeChannel(_realtimeChannel!);
    }
    _tabController.dispose();
    _searchController.dispose();
    _loadState.dispose();
    super.dispose();
  }

  Future<void> _fetchResidents() => _refresh.refresh();

  Future<void> _loadResidents() async {
    if (!mounted) return;
    _loadState.begin();
    try {
      List<dynamic> res;
      try {
        res = await _supabase
            .from('profiles')
            .select(
              'id, name, phone, role, institution, guardian_name, guardian_phone, is_approved, created_at, avatar_url',
            )
            .inFilter('role', ['student', 'professional'])
            .order('created_at', ascending: false)
            .timeout(const Duration(seconds: 15));
      } on PostgrestException catch (e) {
        if (e.code == '42703') {
          // Column is_approved doesn't exist yet; fallback
          res = await _supabase
              .from('profiles')
              .select(
                'id, name, phone, role, institution, guardian_name, guardian_phone, created_at, avatar_url',
              )
              .inFilter('role', ['student', 'professional'])
              .order('created_at', ascending: false)
              .timeout(const Duration(seconds: 15));
        } else {
          rethrow;
        }
      }

      if (!mounted) return;
      setState(() {
        _allResidents = res
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      });
      _loadState.succeed();
    } catch (e) {
      reportAppError(e, source: 'Admin fetch approvals');
      if (mounted) _loadState.fail(e);
    }
  }

  List<Map<String, dynamic>> get _pendingList {
    return _allResidents.where((r) {
      final isApproved = r['is_approved'] != false;
      if (isApproved) return false;
      if (_searchQuery.isEmpty) return true;
      final name = (r['name'] ?? '').toString().toLowerCase();
      final phone = (r['phone'] ?? '').toString().toLowerCase();
      final inst = (r['institution'] ?? '').toString().toLowerCase();
      return name.contains(_searchQuery) ||
          phone.contains(_searchQuery) ||
          inst.contains(_searchQuery);
    }).toList();
  }

  List<Map<String, dynamic>> get _approvedList {
    return _allResidents.where((r) {
      final isApproved = r['is_approved'] != false;
      if (!isApproved) return false;
      if (_searchQuery.isEmpty) return true;
      final name = (r['name'] ?? '').toString().toLowerCase();
      final phone = (r['phone'] ?? '').toString().toLowerCase();
      final inst = (r['institution'] ?? '').toString().toLowerCase();
      return name.contains(_searchQuery) ||
          phone.contains(_searchQuery) ||
          inst.contains(_searchQuery);
    }).toList();
  }

  int get _pendingCount {
    return _allResidents.where((r) => r['is_approved'] == false).length;
  }

  Future<void> _approveUser(Map<String, dynamic> user) async {
    final userId = user['id']?.toString();
    final userName = user['name']?.toString() ?? 'Resident';
    if (userId == null ||
        !mounted ||
        !_loadState.hasLoaded ||
        _processingUsers.contains(userId)) {
      return;
    }

    setState(() => _processingUsers.add(userId));

    try {
      await _supabase
          .from('profiles')
          .update({'is_approved': true})
          .eq('id', userId)
          .select('id')
          .single()
          .timeout(const Duration(seconds: 15));

      // Emit on AdminActionsBus
      try {
        await AdminActionsBus.instance.broadcast('user_approved', {
          'user_id': userId,
        });
      } catch (_) {}

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: Theme.of(context).colorScheme.onPrimary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$userName approved! They can now log in.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimary,
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: ThemeColors.brand700,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );

      // Locally update immediately
      setState(() {
        for (final resident in _allResidents) {
          if (resident['id']?.toString() == userId) {
            resident['is_approved'] = true;
          }
        }
      });
    } catch (e) {
      reportAppError(e, source: 'Admin approve user');
      if (mounted) {
        showAppFailure(
          context,
          e,
          fallback: 'Unable to approve $userName. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingUsers.remove(userId));
      }
    }
  }

  Future<void> _declineUser(Map<String, dynamic> user) async {
    final userId = user['id']?.toString();
    final userName = user['name']?.toString() ?? 'Applicant';
    if (userId == null ||
        !mounted ||
        !_loadState.hasLoaded ||
        !_processingUsers.add(userId)) {
      return;
    }
    setState(() {});

    try {
      final confirm = await showMotionDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text('Decline Registration?'),
          content: Text(
            'Are you sure you want to decline $userName? This will permanently remove their registration and account data.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.statusDanger,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('Decline & Remove'),
            ),
          ],
        ),
      );

      if (confirm != true || !mounted) return;
      await _supabase
          .rpc('delete_user_by_id', params: {'target_user_id': userId})
          .timeout(const Duration(seconds: 15));

      try {
        await AdminActionsBus.instance.broadcast('user_deleted', {
          'user_id': userId,
        });
      } catch (_) {}

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Registration for $userName was declined.'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );

      setState(() {
        _allResidents.removeWhere((r) => r['id'] == userId);
      });
    } catch (e) {
      reportAppError(e, source: 'Admin decline user');
      if (mounted) {
        showAppFailure(
          context,
          e,
          fallback: 'Unable to decline $userName. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _processingUsers.remove(userId));
      }
    }
  }

  Future<void> _makePhoneCall(String? phoneNumber) async {
    if (phoneNumber == null || phoneNumber.trim().isEmpty) return;
    final clean = phoneNumber.replaceAll(RegExp(r'[^\d+]'), '');
    final uri = Uri.parse('tel:$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scaffoldBg = ThemeColors.surface;
    final cardBg = ThemeColors.cardColor;
    final ink900 = ThemeColors.ink900;
    final ink500 = ThemeColors.ink500;
    final ink300 = ThemeColors.ink500;

    final pending = _pendingList;
    final approved = _approvedList;

    return Scaffold(
      backgroundColor: scaffoldBg,
      appBar: AppBar(
        backgroundColor: ThemeColors.surface0,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: ink900),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Resident Approvals',
          style: TextStyle(
            color: ink900,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(104),
          child: Column(
            children: [
              // Search input
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: ThemeColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ThemeColors.borderCard, width: 1),
                  ),
                  child: TextField(
                    controller: _searchController,
                    style: TextStyle(color: ink900, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search by name, phone, institution...',
                      hintStyle: TextStyle(
                        color: ThemeColors.ink500,
                        fontSize: 13.5,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: ink500,
                        size: 20,
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                Icons.clear_rounded,
                                color: ink500,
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
              ),
              const SizedBox(height: 10),

              // Tab Bar
              TabBar(
                controller: _tabController,
                isScrollable:
                    MediaQuery.sizeOf(context).width < 480 ||
                    MediaQuery.textScalerOf(context).scale(14) > 18,
                indicatorColor: ThemeColors.brand700,
                indicatorWeight: 3,
                labelColor: ThemeColors.brand700,
                unselectedLabelColor: ink500,
                labelStyle: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
                tabs: [
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text('Pending'),
                        if (_pendingCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ThemeColors.warningBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$_pendingCount',
                              style: TextStyle(
                                color: ThemeColors.ink900,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text('Verified Residents'),
                        const SizedBox(width: 6),
                        Text(
                          '(${approved.length})',
                          style: TextStyle(
                            color: ink300,
                            fontSize: 12,
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      body: AnimatedBuilder(
        animation: _loadState,
        builder: (context, _) {
          if (_loadState.isLoading && !_loadState.hasLoaded) {
            return Center(
              child: AppLoadingState(
                label: 'Loading applicant signups...',
                slow: _loadState.isSlow,
              ),
            );
          }

          if (_loadState.error != null && !_loadState.hasLoaded) {
            return Center(
              child: AppFailureView(
                error: _loadState.error!,
                onRetry: _fetchResidents,
                fallback: 'Unable to load signups. Please try again.',
              ),
            );
          }

          return TabBarView(
            controller: _tabController,
            children: [
              // Pending Signups Tab
              RefreshIndicator(
                onRefresh: _fetchResidents,
                color: ThemeColors.brand700,
                child: pending.isEmpty
                    ? _buildEmptyState(
                        icon: Icons.verified_user_rounded,
                        title: 'All Caught Up!',
                        subtitle: _searchQuery.isNotEmpty
                            ? 'No pending signups match your search.'
                            : 'No new resident registrations waiting for approval.',
                        ink900: ink900,
                        ink500: ink500,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 90),
                        itemCount: pending.length,
                        itemBuilder: (context, index) {
                          final user = pending[index];
                          return MotionEntrance(
                            index: index,
                            child: _buildApplicantCard(
                              user: user,
                              isPending: true,
                              cardBg: cardBg,
                              ink900: ink900,
                              ink500: ink500,
                              ink300: ink300,
                            ),
                          );
                        },
                      ),
              ),

              // Verified Residents Tab
              RefreshIndicator(
                onRefresh: _fetchResidents,
                color: ThemeColors.brand700,
                child: approved.isEmpty
                    ? _buildEmptyState(
                        icon: Icons.people_outline_rounded,
                        title: 'No Verified Residents',
                        subtitle: _searchQuery.isNotEmpty
                            ? 'No verified residents match your search.'
                            : 'Approved residents will appear here.',
                        ink900: ink900,
                        ink500: ink500,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 90),
                        itemCount: approved.length,
                        itemBuilder: (context, index) {
                          final user = approved[index];
                          return MotionEntrance(
                            index: index,
                            child: _buildApplicantCard(
                              user: user,
                              isPending: false,
                              cardBg: cardBg,
                              ink900: ink900,
                              ink500: ink500,
                              ink300: ink300,
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildApplicantCard({
    required Map<String, dynamic> user,
    required bool isPending,
    required Color cardBg,
    required Color ink900,
    required Color ink500,
    required Color ink300,
  }) {
    final userId = user['id']?.toString() ?? '';
    final name = user['name']?.toString() ?? 'Unnamed Applicant';
    final role = (user['role']?.toString() ?? 'student').toLowerCase();
    final phone = user['phone']?.toString();
    final institution = user['institution']?.toString();
    final guardianName = user['guardian_name']?.toString();
    final guardianPhone = user['guardian_phone']?.toString();
    final isProcessing = _processingUsers.contains(userId);

    String dateStr = '';
    final createdAt = user['created_at']?.toString();
    if (createdAt != null) {
      try {
        final dt = DateTime.parse(createdAt).toLocal();
        dateStr = DateFormat('dd MMM yyyy \u2022 hh:mm a').format(dt);
      } catch (_) {}
    }

    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'R';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isPending
              ? ThemeColors.statusWarning.withValues(alpha: 0.3)
              : ThemeColors.borderCard,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Avatar, Name, Role badge
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar
                CircleAvatar(
                  radius: 24,
                  backgroundColor: isPending
                      ? ThemeColors.warningBg
                      : ThemeColors.brand700.withValues(alpha: 0.15),
                  child: Text(
                    initial,
                    style: TextStyle(
                      color: isPending
                          ? (ThemeColors.isDark
                                ? ThemeColors.statusWarning
                                : const Color(0xFF8A5A00))
                          : ThemeColors.brand700,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: TextStyle(
                          color: ink900,
                          fontSize: 16.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: role == 'student'
                                  ? const Color(0xFF3B82F6)
                                        .withValues(alpha: 0.12)
                                  : const Color(0xFF8B5CF6)
                                        .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              role.toUpperCase(),
                              style: TextStyle(
                                color: role == 'student'
                                    ? (ThemeColors.isDark
                                          ? const Color(0xFF93C5FD)
                                          : const Color(0xFF2563EB))
                                    : (ThemeColors.isDark
                                          ? const Color(0xFFC4B5FD)
                                          : const Color(0xFF7C3AED)),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          if (dateStr.isNotEmpty) ...[
                            Text(
                              dateStr,
                              style: TextStyle(color: ink300, fontSize: 11.5),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),

            // Details List
            if (institution != null && institution.isNotEmpty)
              _buildMetaRow(
                icon: Icons.business_outlined,
                label: institution,
                ink500: ink500,
              ),

            if (phone != null && phone.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildInteractivePhoneRow(
                icon: Icons.phone_android_rounded,
                label: 'Applicant: $phone',
                phone: phone,
                ink500: ink500,
              ),
            ],

            if (guardianName != null && guardianName.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildMetaRow(
                icon: Icons.family_restroom_rounded,
                label: 'Guardian: $guardianName',
                ink500: ink500,
              ),
            ],

            if (guardianPhone != null && guardianPhone.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildInteractivePhoneRow(
                icon: Icons.phone_outlined,
                label: 'Guardian: $guardianPhone',
                phone: guardianPhone,
                ink500: ink500,
              ),
            ],

            // Actions for Pending Users
            if (isPending) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  // Decline Button
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: isProcessing ? null : () => _declineUser(user),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ThemeColors.statusDanger,
                        side: BorderSide(
                          color: ThemeColors.statusDanger.withValues(
                            alpha: 0.4,
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.close_rounded, size: 18),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Decline',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Approve Button
                  Expanded(
                    flex: 3,
                    child: BouncingButton(
                      onTap: isProcessing ? null : () => _approveUser(user),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: ThemeColors.brand700,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Center(
                          child: isProcessing
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Theme.of(context).colorScheme.onPrimary,
                                    ),
                                  ),
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.check_circle_rounded,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onPrimary,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Approve Resident',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onPrimary,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              // Already approved status badge
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.verified_rounded,
                    color: ThemeColors.brand700,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Verified & Active',
                      style: TextStyle(
                        color: ThemeColors.brand700,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  // Allow revoking or deleting if needed
                  TextButton.icon(
                    onPressed: isProcessing ? null : () => _declineUser(user),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 16,
                      color: ink300,
                    ),
                    label: Text(
                      'Remove',
                      style: TextStyle(fontSize: 12.5, color: ink300),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMetaRow({
    required IconData icon,
    required String label,
    required Color ink500,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: ink500),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: ink500, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildInteractivePhoneRow({
    required IconData icon,
    required String label,
    required String phone,
    required Color ink500,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: ink500),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: ink500, fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        InkWell(
          onTap: () => _makePhoneCall(phone),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: ThemeColors.brand700.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.call, size: 13, color: ThemeColors.brand700),
                const SizedBox(width: 4),
                Text(
                  'Call',
                  style: TextStyle(
                    color: ThemeColors.brand700,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color ink900,
    required Color ink500,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: MediaQuery.of(context).size.height * 0.5,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ThemeColors.brand700.withValues(alpha: 0.1),
                    ),
                    child: Icon(icon, size: 36, color: ThemeColors.brand700),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    title,
                    style: TextStyle(
                      color: ink900,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    subtitle,
                    style: TextStyle(color: ink500, fontSize: 14, height: 1.4),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
