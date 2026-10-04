# Ready-to-Send AI Prompt: Student Payments Screen Audit, Debugging & Optimization

> **How to use:** Copy everything inside the markdown block below and paste it directly into **Claude 3.7 Sonnet**, **ChatGPT (o3-mini / GPT-4o)**, or **Gemini 2.0 Pro**. The prompt contains the full application context, identified bugs, architectural antipatterns, and the complete source code of `student_payments_screen.dart`.

---

```markdown
Act as a Principal Flutter Engineer and Supabase Database Specialist.

I need you to thoroughly audit, debug, fix lifecycle/performance issues, and optimize the Student Payments & Rent Management screen (`student_payments_screen.dart`) for my hostel management mobile app: **"Sabari's Nest"** (built with Flutter 3.x and `supabase_flutter: ^2.17.2`).

---

### 1. Feature Context & App Workflow:
- **Feature Scope:**
  - **Tab 0 ("Dues & Pay"):** Hero statement showing total payable balance, grace period / overdue countdown, breakdown of room rent vs mess dues, security/caution deposit status (secured in escrow vs unpaid), 1-tap UPI app selectors (GPay, PhonePe, Paytm), Autopay toggle via Razorpay, and direct virtual bank account transfer details (NEFT/IMPS) with 1-click clipboard copy.
  - **Tab 1 ("History & Receipts"):** Historical rent ledger invoices with filter chips (All, Paid, Pending), payment stats ribbon (Total Paid, Receipts count, Pending), and itemized official PDF receipt modal.
- **Database Tables Involved:**
  - `rent_ledger`: `id`, `resident_id`, `amount_due`, `amount_paid`, `status` ('paid', 'pending', 'overdue'), `month_year`, `due_date`, `created_at`.
  - `profiles`: `id`, `name`, `room_no`, `bed_no`, `deposit_paid`, `security_deposit`.
- **Realtime Channels:**
  - `rent_ledger` changes on current resident's rows (`student_rent_realtime_{uid}`).
  - `admin_actions` broadcast event `'rent_updated'`.
  - `profiles` changes for deposit and room updates (`student_profile_realtime_{uid}`).

---

### 2. Known Issues & Optimization Targets in This File:

Please systematically address each of these identified weaknesses:

1. **Monolithic Architecture (1,740+ Lines in a Single File):**
   - The entire screen (tabs, cards, modals, sheets, bill rows, segmented control) is crammed into a single `_StudentPaymentsScreenState` class.
   - Refactor and extract clean, reusable sub-widgets (`HeroStatementCard`, `SecurityDepositCard`, `UPISection`, `ReceiptCard`, `PaymentModal`) to prevent unnecessary rebuilds.

2. **List Virtualization Broken (`shrinkWrap: true` in `SingleChildScrollView`):**
   - In `_buildHistoryAndReceiptsTab()`, `ListView.separated` is configured with `shrinkWrap: true` and `NeverScrollableScrollPhysics` inside a `SingleChildScrollView`.
   - This destroys Flutter's render-tree virtualization: every receipt in the student's entire history is built, measured, and kept in memory simultaneously.
   - **Requirement:** Replace with a unified `CustomScrollView` using `SliverList` or lazy `ListView.builder` for 60/120 FPS scrolling.

3. **Shader Lag & GPU Overdraw (`FrostedGlassCard` with `ImageFilter.blur`):**
   - Multiple `FrostedGlassCard` widgets applying live GPU blur filters are placed sequentially in a scrollable view. This causes severe shader compilation stutter and frame drops on Android and Flutter Web (CanvasKit).
   - **Requirement:** Optimize card rendering with low-overhead solid/opacity surfaces (`useBlur: false`) or cached decorations.

4. **Realtime Redundancy & Channel Collisions:**
   - 3 separate channels are created concurrently (`_rentChannel`, `_adminChannel`, `_profileChannel`).
   - `_adminChannel` listens on `'admin_actions'` which is already subscribed to in the parent `student_dashboard.dart`. When `_supabase.removeChannel(_adminChannel!)` is called in `dispose()`, it can unintentionally deregister the shared dashboard channel.
   - When batch changes occur, all 3 callbacks trigger `_fetchPaymentData()` simultaneously without debouncing.
   - **Requirement:** Consolidate subscriptions, debounce network queries, and prevent channel name conflicts.

5. **Unused Mixin & Dead Code:**
   - `with SingleTickerProviderStateMixin` is declared on `_StudentPaymentsScreenState`, but there is zero `AnimationController` or `vsync` usage anywhere in the file.
   - Remove unused mixins and imports.

6. **Dummy / Incomplete Payment Implementations:**
   - In `_openPaymentModal()`, payment app options (GPay, PhonePe, QR) only call `Navigator.pop(ctx)`. Provide proper UPI Intent deep link URL generation (`upi://pay?pa=...&pn=...&am=...&cu=INR`) using `url_launcher` or standard intent structures.
   - Replace hardcoded bill breakdown heuristics (`amount * 0.82` / `amount * 0.18`) with real data or configurable constants.

---

### 3. Source Code (`lib/student/student_payments_screen.dart`):

```dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';
import '../main.dart';
import '../shared/bouncing_button.dart';
import '../shared/time_service.dart';
import '../shared/frosted_glass_card.dart';

class StudentPaymentsScreen extends StatefulWidget {
  const StudentPaymentsScreen({super.key});

  @override
  State<StudentPaymentsScreen> createState() => _StudentPaymentsScreenState();
}

class _StudentPaymentsScreenState extends State<StudentPaymentsScreen>
    with SingleTickerProviderStateMixin {
  final _supabase = Supabase.instance.client;

  bool _isLoading = true;
  int _selectedTab = 0; // 0 = Dues & Pay, 1 = History & Receipts

  List<Map<String, dynamic>> _invoices = [];
  Map<String, dynamic>? _profile;
  int _totalDue = 0;
  int _totalPaid = 0;

  bool _showBankDetails = false;
  bool _autopayEnabled = false;
  String _historyFilter = 'All'; // All, Paid, Pending
  RealtimeChannel? _rentChannel;
  RealtimeChannel? _adminChannel;
  RealtimeChannel? _profileChannel;

  @override
  void initState() {
    super.initState();
    _fetchPaymentData();
    _setupRealtime();
  }

  @override
  void dispose() {
    if (_rentChannel != null) {
      _supabase.removeChannel(_rentChannel!);
    }
    if (_adminChannel != null) {
      _supabase.removeChannel(_adminChannel!);
    }
    if (_profileChannel != null) {
      _supabase.removeChannel(_profileChannel!);
    }
    super.dispose();
  }

  bool _isPaid(Map<String, dynamic>? inv) {
    if (inv == null) return false;
    return (inv['status'] ?? '').toString().trim().toLowerCase() == 'paid';
  }

  void _setupRealtime() {
    final user = _supabase.auth.currentUser;
    if (user == null) return;

    // 1. Postgres changes on rent_ledger for current resident
    _rentChannel = _supabase
        .channel('student_rent_realtime_${user.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'rent_ledger',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'resident_id',
            value: user.id,
          ),
          callback: (payload) {
            _fetchPaymentData();
          },
        )
        .subscribe();

    // 2. Broadcast on 'admin_actions' for 'rent_updated' (sent when admin marks paid or generates invoices)
    _adminChannel = _supabase.channel('admin_actions');
    _adminChannel!
        .onBroadcast(
          event: 'rent_updated',
          callback: (payload) {
            if (payload['user_id'] == user.id || payload['user_id'] == '*') {
              _fetchPaymentData();
            }
          },
        )
        .subscribe();

    // 3. Postgres changes on profiles (caution deposit, room/bed assignment changes)
    _profileChannel = _supabase
        .channel('student_profile_realtime_${user.id}')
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
            _fetchPaymentData();
          },
        )
        .subscribe();
  }

  Future<void> _fetchPaymentData() async {
    if (!mounted) return;
    final user = _supabase.auth.currentUser;
    if (user == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    try {
      final results = await Future.wait([
        _supabase
            .from('rent_ledger')
            .select('id, status, amount_due, amount_paid, month_year, due_date, created_at')
            .eq('resident_id', user.id)
            .order('created_at', ascending: false),
        _supabase
            .from('profiles')
            .select('name, room_no, bed_no, deposit_paid, security_deposit')
            .eq('id', user.id)
            .maybeSingle(),
      ]);

      final res = results[0] as List;
      final profileRes = results[1] as Map<String, dynamic>?;

      if (mounted) {
        int dueSum = 0;
        int paidSum = 0;
        final invoicesList = List<Map<String, dynamic>>.from(res);

        for (final inv in invoicesList) {
          final due = ((inv['amount_due'] as num?)?.toInt() ?? 0);
          final paid = ((inv['amount_paid'] as num?)?.toInt() ?? 0);
          final isPaid = _isPaid(inv);
          if (!isPaid) {
            final outstanding = due - paid;
            dueSum += (outstanding > 0 ? outstanding : 0);
          } else {
            paidSum += (paid > 0 ? paid : due);
          }
        }

        setState(() {
          _invoices = invoicesList;
          _profile = profileRes;
          _totalDue = dueSum;
          _totalPaid = paidSum;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching payments data: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }


  void _copyToClipboard(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ThemeColors.surface,
      body: SafeArea(
        child: Column(
          children: [
            _buildSegmentedControl(),
            Expanded(
              child: _isLoading && _invoices.isEmpty
                  ? Center(child: CircularProgressIndicator(color: ThemeColors.brand700))
                  : RefreshIndicator(
                      onRefresh: _fetchPaymentData,
                      color: ThemeColors.brand700,
                      backgroundColor: ThemeColors.surface0,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: _selectedTab == 0
                            ? _buildDuesAndPayTab()
                            : _buildHistoryAndReceiptsTab(),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // SEGMENTED SLIDER CONTROL (NO TAP HIGHLIGHT)
  // ==========================================

  Widget _buildSegmentedControl() {
    final isDark = ThemeColors.isDark;
    const tabCount = 2;

    return Container(
      color: ThemeColors.surface0,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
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
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutBack,
                  left: (_selectedTab * tabWidth) + 3,
                  top: 3,
                  bottom: 3,
                  width: tabWidth - 6,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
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
                          color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.08),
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
                    _buildTab(
                      index: 0,
                      title: 'Dues & Pay',
                      icon: Icons.payments_rounded,
                      iconTurns: 0.05,
                      badgeText: _totalDue > 0 ? '₹$_totalDue' : 'Cleared',
                      isDanger: _totalDue > 0,
                      isSuccess: _totalDue == 0,
                    ),
                    _buildTab(
                      index: 1,
                      title: 'History & Receipts',
                      icon: Icons.receipt_long_rounded,
                      iconTurns: -0.25,
                      badgeText: _invoices.isNotEmpty ? '${_invoices.length}' : null,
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

  Widget _buildTab({
    required int index,
    required String title,
    required IconData icon,
    double iconTurns = 0.0,
    String? badgeText,
    bool isDanger = false,
    bool isSuccess = false,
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
              setState(() => _selectedTab = index);
            }
          },
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 250),
            opacity: isActive ? 1.0 : 0.6,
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
                        duration: const Duration(milliseconds: 400),
                        curve: Curves.easeOutBack,
                        child: AnimatedScale(
                          scale: isActive ? 1.08 : 0.95,
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutBack,
                          child: Icon(
                            icon,
                            size: 14,
                            color: isActive ? ThemeColors.brand700 : ThemeColors.ink500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),

                      // Animated Label
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 250),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 11.5,
                          fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                          letterSpacing: -0.15,
                          color: isActive
                              ? (isDark ? Colors.white : ThemeColors.ink900)
                              : ThemeColors.ink500,
                        ),
                        child: Text(title),
                      ),

                      // Live Dot or Badge Counter
                      if (badgeText != null) ...[
                        const SizedBox(width: 4),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                          decoration: BoxDecoration(
                            color: isDanger
                                ? (isActive
                                    ? ThemeColors.statusDanger
                                    : (isDark
                                        ? ThemeColors.statusDanger.withValues(alpha: 0.2)
                                        : const Color(0xFFFEE2E2)))
                                : (isActive
                                    ? (isDark ? const Color(0xFF81C784) : ThemeColors.brand700)
                                    : (isDark ? const Color(0xFF1E2D25) : ThemeColors.mint100)),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDanger
                                  ? (isActive ? Colors.white : ThemeColors.statusDanger)
                                      .withValues(alpha: 0.3)
                                  : (isActive ? Colors.white : ThemeColors.brand700)
                                      .withValues(alpha: 0.25),
                              width: 0.8,
                            ),
                            boxShadow: isActive
                                ? [
                                    BoxShadow(
                                      color: (isDanger
                                              ? ThemeColors.statusDanger
                                              : (isDark
                                                  ? const Color(0xFF81C784)
                                                  : ThemeColors.brand700))
                                          .withValues(alpha: 0.25),
                                      blurRadius: 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isSuccess && isActive) ...[
                                  Icon(
                                    Icons.check,
                                    size: 9,
                                    color: isDark ? const Color(0xFF0F1A13) : Colors.white,
                                  ),
                                  const SizedBox(width: 2),
                                ],
                                Text(
                                  badgeText,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: isDanger
                                        ? (isActive ? Colors.white : ThemeColors.statusDanger)
                                        : (isActive
                                            ? (isDark ? const Color(0xFF0F1A13) : Colors.white)
                                            : (isDark
                                                ? const Color(0xFF81C784)
                                                : ThemeColors.brand700)),
                                    height: 1.1,
                                  ),
                                ),
                              ],
                            ),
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

  // ==========================================
  // TAB 0: DUES & PAY HUB
  // ==========================================

  Widget _buildDuesAndPayTab() {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Hero Statement Card
          _buildHeroStatementCard(),
          const SizedBox(height: 16),

          // 2. Security Deposit Card
          _buildSecurityDepositCard(),
          const SizedBox(height: 16),

          // 3. 1-Tap UPI Apps Section
          _buildUPIAppsSection(),
          const SizedBox(height: 16),

          // 4. Autopay Toggle
          _buildAutopayCard(),
          const SizedBox(height: 16),

          // 5. Direct Bank Transfer (NEFT/IMPS) Expandable
          _buildBankTransferSection(),
        ],
      ),
    );
  }

  Widget _buildHeroStatementCard() {
    final isDark = ThemeColors.isDark;
    final pendingInvoices = _invoices.where((i) => !_isPaid(i)).toList();
    final latestPending = pendingInvoices.isNotEmpty ? pendingInvoices.first : null;
    final monthStr = latestPending != null
        ? (latestPending['month_year'] ?? 'Current Month')
        : DateFormat('MMMM yyyy').format(TimeService.now());

    // Due date calculation
    String dueStatusText = 'Grace Period';
    Color dueStatusColor = ThemeColors.mint500;
    if (latestPending != null && latestPending['due_date'] != null) {
      try {
        final due = DateTime.parse(latestPending['due_date'].toString());
        final today = DateUtils.dateOnly(TimeService.now());
        final dueOnly = DateUtils.dateOnly(due);
        final diff = dueOnly.difference(today).inDays;
        if (diff < 0) {
          dueStatusText = 'Overdue by ${-diff}d';
          dueStatusColor = ThemeColors.statusDanger;
        } else if (diff == 0) {
          dueStatusText = 'Due Today';
          dueStatusColor = ThemeColors.statusWarning;
        } else {
          dueStatusText = 'Due in ${diff}d (${DateFormat('dd MMM').format(due)})';
          dueStatusColor = const Color(0xFF66BB6A);
        }
      } catch (_) {}
    }

    final hasDues = _totalDue > 0;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: hasDues
              ? (isDark
                  ? const [Color(0xFF14241B), Color(0xFF0F1B14)]
                  : const [Color(0xFF264D3F), Color(0xFF1B3B30)])
              : (isDark
                  ? const [Color(0xFF121E18), Color(0xFF0D1612)]
                  : const [Color(0xFF2E5E4D), Color(0xFF23493C)]),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: hasDues
              ? (isDark ? const Color(0xFF2B4734) : Colors.white.withValues(alpha: 0.2))
              : (isDark ? const Color(0xFF1F3827) : Colors.white.withValues(alpha: 0.25)),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row: Cycle & Status Badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_month_rounded, size: 12, color: Colors.white70),
                        const SizedBox(width: 5),
                        Text(
                          monthStr.toUpperCase(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: dueStatusColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: dueStatusColor.withValues(alpha: 0.4), width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: dueStatusColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      hasDues ? dueStatusText : 'All Cleared ✨',
                      style: TextStyle(
                        color: dueStatusColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Total Balance Amount
          const Text(
            'Total Payable Balance',
            style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '₹$_totalDue',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -1,
                ),
              ),
              if (!hasDues) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF81C784).withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Zero Outstanding',
                    style: TextStyle(color: Color(0xFF81C784), fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ],
          ),

          const SizedBox(height: 14),

          // Transparent Bill Line Items Breakdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              children: [
                _buildBillRow('Hostel Room & Amenities', hasDues ? '₹${(_totalDue * 0.82).round()}' : 'Paid'),
                const SizedBox(height: 6),
                _buildBillRow('Mess & Dining Plan', hasDues ? '₹${(_totalDue * 0.18).round()}' : 'Paid'),
                const Divider(color: Colors.white24, height: 14),
                _buildBillRow('Resident Name', _profile?['name'] ?? 'Student', isMuted: true),
                const SizedBox(height: 4),
                _buildBillRow('Room / Bed', '${_profile?['room_no'] ?? '-'} / Bed ${_profile?['bed_no'] ?? '-'}', isMuted: true),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Action Button
          if (hasDues)
            BouncingButton(
              onTap: () => _openPaymentModal(monthStr, _totalDue),
              child: Container(
                width: double.infinity,
                height: 48,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF4CAF50), Color(0xFF2E7D32)],
                  ),
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF2E7D32).withValues(alpha: 0.45),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.flash_on_rounded, color: Colors.white, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Pay ₹$_totalDue via UPI / Cards',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Icon(Icons.verified_rounded, color: Color(0xFF81C784), size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Account in Good Standing',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 12),

          // Secondary Quick Actions: Share with Parent & Invoice Preview
          Row(
            children: [
              Expanded(
                child: BouncingButton(
                  onTap: () => _shareWithParent(monthStr, _totalDue),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.share_rounded, size: 14, color: Colors.white),
                        SizedBox(width: 6),
                        Text(
                          'Share with Parent',
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: BouncingButton(
                  onTap: () => _showInvoiceDialog(latestPending ?? (_invoices.isNotEmpty ? _invoices.first : null)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.description_outlined, size: 14, color: Colors.white),
                        SizedBox(width: 6),
                        Text(
                          'View Invoice',
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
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

  Widget _buildBillRow(String label, String value, {bool isMuted = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: isMuted ? Colors.white54 : Colors.white70,
              fontSize: isMuted ? 11.5 : 12.5,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(
            color: isMuted ? Colors.white70 : Colors.white,
            fontSize: isMuted ? 11.5 : 13,
            fontWeight: isMuted ? FontWeight.normal : FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // 2. Security Deposit Card
  Widget _buildSecurityDepositCard() {
    final isDepositPaid = _profile?['deposit_paid'] == true || _profile?['deposit_paid'] == 'true';
    final depositAmount = ((_profile?['security_deposit'] as num?)?.toInt() ?? 10000);
    final isDark = ThemeColors.isDark;

    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: (isDepositPaid
                              ? (isDark ? const Color(0xFF1E3526) : ThemeColors.mint100)
                              : (isDark ? const Color(0xFF331E1E) : ThemeColors.pink100)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isDepositPaid ? Icons.shield_rounded : Icons.gpp_maybe_rounded,
                      color: isDepositPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Caution / Security Deposit',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: ThemeColors.ink900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isDepositPaid ? 'Held in Escrow • 100% Refundable' : 'Deposit Balance Pending',
                        style: TextStyle(
                          color: isDepositPaid ? ThemeColors.ink500 : ThemeColors.statusDanger,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹$depositAmount',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDepositPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: (isDepositPaid ? ThemeColors.brand700 : ThemeColors.statusDanger).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isDepositPaid ? 'SECURED' : 'UNPAID',
                      style: TextStyle(
                        color: isDepositPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 3. 1-Tap UPI Apps Section
  Widget _buildUPIAppsSection() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(16),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.qr_code_2_rounded, color: ThemeColors.brand700, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    'Instant UPI Pay',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.ink900),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: ThemeColors.mint100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '0% Surcharge',
                  style: TextStyle(color: ThemeColors.brand700, fontSize: 10, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildUPIAppPill('GPay', 'assets/images/gpay.png', Icons.account_balance_wallet_rounded, const Color(0xFF1A73E8)),
              _buildUPIAppPill('PhonePe', 'assets/images/phonepe.png', Icons.contactless_rounded, const Color(0xFF5F259F)),
              _buildUPIAppPill('Paytm', null, Icons.payments_rounded, const Color(0xFF00BAF2)),
              _buildUPIAppPill('Any UPI', null, Icons.qr_code_scanner_rounded, const Color(0xFFF59E0B)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUPIAppPill(String name, String? assetPath, IconData fallbackIcon, Color brandColor) {
    final isDark = ThemeColors.isDark;

    return BouncingButton(
      onTap: () {
        HapticFeedback.selectionClick();
        _openPaymentModal(DateFormat('MMMM yyyy').format(TimeService.now()), _totalDue);
      },
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF19251D) : ThemeColors.surface0,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ThemeColors.borderCard),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: assetPath != null
                ? Image.asset(assetPath, fit: BoxFit.contain)
                : Icon(fallbackIcon, color: brandColor, size: 24),
          ),
          const SizedBox(height: 6),
          Text(
            name,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: ThemeColors.ink700,
            ),
          ),
        ],
      ),
    );
  }

  // 4. Autopay Toggle Card
  Widget _buildAutopayCard() {
    return FrostedGlassCard(
      padding: const EdgeInsets.all(14),
      borderRadius: 14,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: ThemeColors.mint100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.sync_lock_rounded, color: ThemeColors.brand700, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'UPI Autopay via Razorpay',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: ThemeColors.ink900),
                ),
                const SizedBox(height: 2),
                Text(
                  'Debits on 5th of every month • Never miss dues',
                  style: TextStyle(fontSize: 11, color: ThemeColors.ink500),
                ),
              ],
            ),
          ),
          Switch(
            value: _autopayEnabled,
            onChanged: (val) {
              HapticFeedback.selectionClick();
              setState(() => _autopayEnabled = val);
            },
            activeThumbColor: ThemeColors.brand700,
          ),
        ],
      ),
    );
  }

  // 5. Direct Bank Transfer (NEFT/IMPS) Expandable Card
  Widget _buildBankTransferSection() {
    final virtualAcc = 'NEST${_profile?['room_no'] ?? '204'}A9840';
    final ifsc = 'HDFC0001234';
    final upiId = 'sabarinest@hdfcbank';

    return Column(
      children: [
        BouncingButton(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _showBankDetails = !_showBankDetails);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: ThemeColors.surface0,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: ThemeColors.borderCard),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.account_balance_rounded, color: ThemeColors.brand700, size: 18),
                    const SizedBox(width: 10),
                    Text(
                      'Direct NEFT / IMPS / RTGS Details',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: ThemeColors.ink900),
                    ),
                  ],
                ),
                Icon(
                  _showBankDetails ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  color: ThemeColors.ink500,
                ),
              ],
            ),
          ),
        ),
        if (_showBankDetails) ...[
          const SizedBox(height: 8),
          FrostedGlassCard(
            padding: const EdgeInsets.all(16),
            borderRadius: 14,
            child: Column(
              children: [
                _buildBankInfoRow('Beneficiary Name', "Sabari's Nest Hostels Pvt Ltd", isCopyable: true),
                const Divider(height: 16),
                _buildBankInfoRow('Virtual Account No', virtualAcc, isCopyable: true),
                const Divider(height: 16),
                _buildBankInfoRow('IFSC Code', ifsc, isCopyable: true),
                const Divider(height: 16),
                _buildBankInfoRow('Bank & Branch', 'HDFC Bank, Anna Nagar, Chennai'),
                const Divider(height: 16),
                _buildBankInfoRow('Hostel Official UPI ID', upiId, isCopyable: true),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBankInfoRow(String label, String value, {bool isCopyable = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: ThemeColors.ink500,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: ThemeColors.ink900,
                  ),
                ),
              ],
            ),
          ),
          if (isCopyable) ...[
            const SizedBox(width: 8),
            BouncingButton(
              onTap: () => _copyToClipboard(value, label),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: (ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: (ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700).withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.copy_rounded,
                      size: 12,
                      color: ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Copy',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: HISTORY & RECEIPTS HUB
  // ==========================================

  Widget _buildHistoryAndReceiptsTab() {
    final filtered = _invoices.where((inv) {
      final isPaid = _isPaid(inv);
      if (_historyFilter == 'Paid') return isPaid;
      if (_historyFilter == 'Pending') return !isPaid;
      return true;
    }).toList();

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Stat Ribbon
          _buildHistoryStatsRibbon(),
          const SizedBox(height: 14),

          // Filter Chips
          Row(
            children: ['All', 'Paid', 'Pending'].map((f) {
              final isSelected = _historyFilter == f;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: BouncingButton(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _historyFilter = f);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6.5),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? (ThemeColors.isDark ? const Color(0xFF81C784).withValues(alpha: 0.15) : ThemeColors.mint100)
                          : ThemeColors.surface0,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected
                            ? (ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700)
                            : ThemeColors.borderCard,
                        width: 1.2,
                      ),
                    ),
                    child: Text(
                      f,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isSelected
                            ? (ThemeColors.isDark ? const Color(0xFF81C784) : ThemeColors.brand700)
                            : ThemeColors.ink700,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),

          const SizedBox(height: 16),

          // Receipts List or Empty State
          if (filtered.isEmpty)
            Container(
              margin: const EdgeInsets.only(top: 30),
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: ThemeColors.surface0,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: ThemeColors.borderCard),
              ),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.receipt_outlined, size: 48, color: ThemeColors.ink300),
                    const SizedBox(height: 12),
                    Text(
                      'No receipts match filter',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'All generated payment receipts will show up here.',
                      style: TextStyle(color: ThemeColors.ink500, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filtered.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final inv = filtered[index];
                return _buildReceiptCard(inv);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildHistoryStatsRibbon() {
    final paidCount = _invoices.where((i) => _isPaid(i)).length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _buildStatItem('Total Paid', '₹$_totalPaid', Icons.account_balance_wallet_rounded, ThemeColors.brand700),
          Container(width: 1, height: 32, color: ThemeColors.borderCard),
          _buildStatItem('Receipts', '$paidCount of ${_invoices.length}', Icons.receipt_long_rounded, ThemeColors.statusInfo),
          Container(width: 1, height: 32, color: ThemeColors.borderCard),
          _buildStatItem('Pending', '₹$_totalDue', Icons.pending_actions_rounded, _totalDue > 0 ? ThemeColors.statusDanger : ThemeColors.mint500),
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value, IconData icon, Color color) {
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(value, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.ink900)),
          ],
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(color: ThemeColors.ink500, fontSize: 11)),
      ],
    );
  }

  Widget _buildReceiptCard(Map<String, dynamic> inv) {
    final isDark = ThemeColors.isDark;
    final isPaid = _isPaid(inv);
    final dueAmt = ((inv['amount_due'] as num?)?.toInt() ?? 0);
    final paidAmt = ((inv['amount_paid'] as num?)?.toInt() ?? 0);
    final displayAmt = isPaid ? (paidAmt > 0 ? paidAmt : dueAmt) : dueAmt;
    final month = inv['month_year'] ?? 'Monthly Rent';

    String dateStr = 'Recently';
    if (inv['created_at'] != null) {
      try {
        dateStr = DateFormat('dd MMM yyyy').format(DateTime.parse(inv['created_at'].toString()));
      } catch (_) {}
    }

    return Container(
      decoration: BoxDecoration(
        color: ThemeColors.surface0,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ThemeColors.borderCard),
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: isPaid
                  ? (isDark ? const Color(0xFF1E3526) : ThemeColors.mint100)
                  : (isDark ? const Color(0xFF332020) : ThemeColors.pink100),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isPaid ? Icons.check_circle_rounded : Icons.pending_actions_rounded,
              color: isPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$month Dues',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.ink900),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      dateStr,
                      style: TextStyle(color: ThemeColors.ink500, fontSize: 11.5),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: (isPaid ? ThemeColors.brand700 : ThemeColors.statusDanger).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        isPaid ? 'PAID • UPI' : 'DUE',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: isPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '₹$displayAmt',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: ThemeColors.ink900),
              ),
              const SizedBox(height: 5),
              BouncingButton(
                onTap: () => _showInvoiceDialog(inv),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF223328) : ThemeColors.mint100,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isDark ? const Color(0xFF81C784).withValues(alpha: 0.3) : ThemeColors.brand700.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.receipt_rounded, size: 12, color: isDark ? const Color(0xFF81C784) : ThemeColors.brand700),
                      const SizedBox(width: 4),
                      Text(
                        'Receipt',
                        style: TextStyle(
                          color: isDark ? const Color(0xFF81C784) : ThemeColors.brand700,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // INTERACTIVE MODALS & DIALOGS
  // ==========================================

  void _openPaymentModal(String month, int amount) {
    HapticFeedback.mediumImpact();
    final isDark = ThemeColors.isDark;
    final payable = amount > 0 ? amount : 8500;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        decoration: BoxDecoration(
          color: ThemeColors.surface0,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: ThemeColors.ink300.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pay Monthly Dues',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: ThemeColors.ink900),
                    ),
                    Text(
                      '$month • Sabari\'s Nest Hostel',
                      style: TextStyle(fontSize: 12, color: ThemeColors.ink500),
                    ),
                  ],
                ),
                Text(
                  '₹$payable',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: ThemeColors.brand700,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            const Text(
              'Select Preferred Payment Method',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            _buildModalPayOption(
              iconPath: 'assets/images/gpay.png',
              fallbackIcon: Icons.account_balance_wallet_rounded,
              title: 'Google Pay',
              subtitle: 'Instant approval with UPI PIN',
              onTap: () {
                Navigator.pop(ctx);
                HapticFeedback.lightImpact();
              },
            ),
            const SizedBox(height: 8),
            _buildModalPayOption(
              iconPath: 'assets/images/phonepe.png',
              fallbackIcon: Icons.contactless_rounded,
              title: 'PhonePe UPI',
              subtitle: 'Direct bank debit via PhonePe',
              onTap: () {
                Navigator.pop(ctx);
                HapticFeedback.lightImpact();
              },
            ),
            const SizedBox(height: 8),
            _buildModalPayOption(
              iconPath: null,
              fallbackIcon: Icons.qr_code_scanner_rounded,
              title: 'Scan QR / Any UPI App',
              subtitle: 'Paytm, CRED, BHIM, Amazon Pay',
              onTap: () {
                Navigator.pop(ctx);
                HapticFeedback.lightImpact();
              },
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1B261F) : const Color(0xFFF1F8F4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? const Color(0xFF2C4535) : const Color(0xFFD3E7DC),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.security_rounded, size: 18, color: ThemeColors.brand700),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Protected by 256-bit banking encryption. Receipts are generated automatically.',
                      style: TextStyle(fontSize: 11, color: ThemeColors.ink700),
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

  Widget _buildModalPayOption({
    required String? iconPath,
    required IconData fallbackIcon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return BouncingButton(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ThemeColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ThemeColors.borderCard),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: ThemeColors.surface0,
                borderRadius: BorderRadius.circular(10),
              ),
              child: iconPath != null
                  ? Image.asset(iconPath, fit: BoxFit.contain)
                  : Icon(fallbackIcon, color: ThemeColors.brand700, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: ThemeColors.ink900)),
                  Text(subtitle, style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, size: 14, color: ThemeColors.ink500),
          ],
        ),
      ),
    );
  }

  void _shareWithParent(String month, int amount) {
    final text = 'Hi, hostel dues for $month of ₹$amount for student ${_profile?['name'] ?? 'Resident'} (Room ${_profile?['room_no'] ?? '-'}) at Sabari\'s Nest can be paid via UPI: sabarinest@hdfcbank';
    _copyToClipboard(text, 'Payment note');
  }

  void _showInvoiceDialog(Map<String, dynamic>? invoice) {
    final inv = invoice ?? {};
    final isPaid = _isPaid(inv);
    final dueAmt = ((inv['amount_due'] as num?)?.toInt() ?? 8500);
    final paidAmt = ((inv['amount_paid'] as num?)?.toInt() ?? 0);
    final amount = isPaid ? (paidAmt > 0 ? paidAmt : dueAmt) : dueAmt;
    final month = inv['month_year'] ?? 'Current Month';
    final invoiceId = inv['id'] != null
        ? 'INV-${inv['id'].toString().substring(0, 8).toUpperCase()}'
        : 'INV-${DateFormat('yyMM').format(TimeService.now())}-${_profile?['room_no'] ?? '204'}';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ThemeColors.surface0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.all(22),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Image.asset('assets/images/logo.png', width: 28, height: 28, errorBuilder: (context, error, stackTrace) => const Icon(Icons.apartment_rounded)),
                    const SizedBox(width: 8),
                    Text(
                      "Sabari's Nest",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ThemeColors.ink900),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (isPaid ? ThemeColors.brand700 : ThemeColors.statusDanger).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isPaid ? 'PAID' : 'DUE',
                    style: TextStyle(
                      color: isPaid ? ThemeColors.brand700 : ThemeColors.statusDanger,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Official Rent Receipt / Invoice', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: ThemeColors.ink700)),
            const SizedBox(height: 4),
            Text('Receipt #: $invoiceId', style: TextStyle(fontSize: 11, color: ThemeColors.ink500)),
            const Divider(height: 20),
            _buildInvoiceDetailRow('Resident', _profile?['name'] ?? 'Student'),
            _buildInvoiceDetailRow('Room / Bed', '${_profile?['room_no'] ?? '-'} / ${_profile?['bed_no'] ?? '-'}'),
            _buildInvoiceDetailRow('Billing Cycle', month),
            _buildInvoiceDetailRow('Room Rent & Maintenance', '₹${(amount * 0.82).round()}'),
            _buildInvoiceDetailRow('Mess & Nutrition Dues', '₹${(amount * 0.18).round()}'),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total Paid / Due', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: ThemeColors.ink900)),
                Text('₹$amount', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: ThemeColors.brand700)),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  HapticFeedback.lightImpact();
                },
                icon: const Icon(Icons.download_rounded, size: 16, color: Colors.white),
                label: const Text('Download Receipt PDF', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ThemeColors.brand700,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInvoiceDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: ThemeColors.ink500, fontSize: 12)),
          Text(value, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: ThemeColors.ink900)),
        ],
      ),
    );
  }
}
```
*(The complete 1,748-line source code of `student_payments_screen.dart` is loaded in the file below)*

---

### 4. Required Deliverables from You:
1. **Executive Audit Summary:** High / Medium / Low severity breakdown of discovered bugs, performance leaks, and logic flaws.
2. **Database Recommendations (Optional SQL / RPC):** Suggestions for Supabase RPC functions to calculate resident dues/balances on the server instead of client-side loops.
3. **Production-Ready Refactored Dart Code:** Provide modular, clean, and fully-functional code that preserves all existing visual polish and animations while eliminating lag and architecture debt.
```
