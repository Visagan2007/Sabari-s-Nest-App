import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme/motion.dart';

import 'package:flutter/services.dart';

import '../core/theme/app_theme.dart';
import '../core/network/app_connectivity.dart';
import '../core/services/time_service.dart';
import '../shared/widgets/app_state_widgets.dart';
import '../shared/widgets/loading_skeletons.dart';
import '../core/state/tab_activity_scope.dart';
import 'payments/payment_config.dart';
import 'payments/payments_controller.dart';
import 'payments/payments_models.dart';
import 'payments/upi_launcher.dart';
import 'payments/widgets/autopay_card.dart';
import 'payments/widgets/bank_transfer_card.dart';
import 'payments/widgets/hero_statement_card.dart';
import 'payments/widgets/history_tab.dart';
import 'payments/widgets/payment_method_sheet.dart';
import 'payments/widgets/payments_segmented_control.dart';
import 'payments/widgets/payments_theme.dart';
import 'payments/widgets/receipt_dialog.dart';
import 'payments/widgets/security_deposit_card.dart';
import 'payments/widgets/upi_section.dart';

/// Student Payments & Rent Management.
///
/// This widget only orchestrates: data and realtime live in
/// [PaymentsController]; every visual block is its own widget under
/// `lib/student/payments/widgets/`.
class StudentPaymentsScreen extends StatefulWidget {
  const StudentPaymentsScreen({super.key, this.accountVerified = true});

  final bool accountVerified;

  @override
  State<StudentPaymentsScreen> createState() => _StudentPaymentsScreenState();
}

class _StudentPaymentsScreenState extends State<StudentPaymentsScreen> {
  final PaymentsController _controller = PaymentsController();
  final Listenable _themeChanges = Listenable.merge([
    appThemeMode,
    isBlackAndWhiteTheme,
  ]);
  late final AppLifecycleListener _lifecycle;

  int _selectedTab = 0;
  bool _launchingPayment = false;
  bool _paymentSheetOpen = false;

  bool get _hasCurrentBalance =>
      widget.accountVerified &&
      _controller.hasVerifiedBalance &&
      !(AppConnectivityScope.maybeOf(context)?.isOffline ?? false);

  @override
  void initState() {
    super.initState();
    _controller.start();
    // Returning from a UPI app (or the background) is the most likely moment
    // for a payment to have been reconciled — re-sync once, debounced.
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) =>
          _controller.setForeground(state == AppLifecycleState.resumed),
    );
    final state = WidgetsBinding.instance.lifecycleState;
    _controller.setForeground(
      state == null || state == AppLifecycleState.resumed,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.setActive(TabActivityScope.isActiveOf(context));
    _controller.setNetworkAvailability(
      AppConnectivityScope.maybeOf(context)?.availability,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  UpiPaymentRequest _requestFor(PaymentsSnapshot data, DateTime now) {
    final room = data.profile.roomNo;
    return UpiPaymentRequest(
      amount: data.totalDue,
      note: 'Rent ${data.billingLabel(now)}${room == null ? '' : ' Rm $room'}',
      reference: data.oldestUnpaid?.receiptNumber,
    );
  }

  Future<void> _openPaymentSheet({bool showQr = false}) async {
    if (_paymentSheetOpen || !mounted || !_hasCurrentBalance) return;
    final currentData = _controller.data!;
    if (!currentData.hasDues) return;
    _paymentSheetOpen = true;
    unawaited(HapticFeedback.mediumImpact());
    final now = TimeService.now();
    try {
      await PaymentMethodSheet.show(
        context,
        billingLabel: currentData.billingLabel(now),
        request: _requestFor(currentData, now),
        showQr: showQr,
        onSelect: (app) => _payWith(app),
      );
    } finally {
      _paymentSheetOpen = false;
    }
  }

  Future<void> _payWith(UpiApp app) async {
    if (_launchingPayment || !mounted || !_hasCurrentBalance) {
      return;
    }
    final currentData = _controller.data!;
    if (!currentData.hasDues) return;
    setState(() => _launchingPayment = true);
    unawaited(HapticFeedback.selectionClick());
    UpiLaunchResult result;
    try {
      result = await UpiLauncher.launch(
        app,
        _requestFor(currentData, TimeService.now()),
      );
    } catch (error) {
      if (mounted) {
        showAppFailure(
          context,
          error,
          fallback: "Couldn't open the payment app. Please try again.",
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _launchingPayment = false);
    }
    if (!mounted) return;

    switch (result) {
      case UpiLaunchResult.launched:
        showPaymentSnack(
          context,
          'Finish the payment in your UPI app. Your receipt will appear here '
          'once the hostel confirms it.',
        );
      case UpiLaunchResult.appNotFound:
        showPaymentSnack(context, 'No UPI app found — scan the QR instead.');
        unawaited(_openPaymentSheet(showQr: true));
      case UpiLaunchResult.unsupportedPlatform:
        unawaited(_openPaymentSheet(showQr: true));
    }
  }

  void _shareWithParent(PaymentsSnapshot data) {
    if (!_hasCurrentBalance) return;
    final now = TimeService.now();
    final profile = data.profile;
    final who =
        '${profile.name} (Room ${profile.roomNo ?? '-'}) at ${HostelPaymentConfig.hostelName}';
    final text = data.hasDues
        ? 'Hi, hostel dues of ${Money.format(data.totalDue)} for '
              '${data.billingLabel(now)} for $who can be paid via UPI to '
              '${HostelPaymentConfig.upiId} (${HostelPaymentConfig.payeeName}).'
        : 'Hi, all hostel dues for $who are cleared as of '
              '${PaymentDates.full.format(now)}.';
    copyWithFeedback(context, text, 'Payment note');
  }

  void _openReceipt(RentInvoice invoice, ResidentProfile profile) {
    HapticFeedback.lightImpact();
    ReceiptDialog.show(context, invoice: invoice, profile: profile);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Rebuild the palette only when the theme actually changes. Previously
    // this screen never listened to theme changes, so a `const` instance in
    // the dashboard's IndexedStack could keep stale colours.
    return ListenableBuilder(
      listenable: _themeChanges,
      builder: (context, _) {
        final palette = PaymentsPalette.resolve();
        return PaymentsTheme(
          palette: palette,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => _buildBody(context),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    final p = PaymentsTheme.of(context);
    final data = _controller.data;
    final now = TimeService.now();
    final hasCurrentBalance = _hasCurrentBalance;

    return LoadStateView(
      state: _controller.loadState,
      onRetry: _controller.refresh,
      loadingLabel: 'Loading payments…',
      loadingSkeleton: const AppLoadingSkeleton.payments(),
      child: Column(
        children: [
          MotionEntrance(
            child: PaymentsSegmentedControl(
              selectedIndex: _selectedTab,
              snapshot: data,
              onChanged: (index) => setState(() => _selectedTab = index),
            ),
          ),
          MotionSwitcher(
            animateSize: true,
            retainOutgoing: false,
            child: _launchingPayment
                ? const Column(
                    key: ValueKey('launching-payment'),
                    children: [
                      MotionProgress(child: LinearProgressIndicator()),
                      Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('Opening payment app…'),
                      ),
                    ],
                  )
                : const SizedBox.shrink(key: ValueKey('payment-idle')),
          ),
          Expanded(
            child: data == null
                ? const SizedBox.shrink()
                : RefreshIndicator(
                    onRefresh: _controller.refresh,
                    color: p.brand,
                    backgroundColor: p.surface0,
                    child: MotionSwitcher(
                      child: AbsorbPointer(
                        key: ValueKey(_selectedTab),
                        absorbing: _launchingPayment,
                        child: _selectedTab == 0
                            ? _DuesTab(
                                key: const ValueKey('dues'),
                                snapshot: data,
                                now: now,
                                hasCurrentBalance: hasCurrentBalance,
                                onPay: _openPaymentSheet,
                                onPayWith: _payWith,
                                onShare: () => _shareWithParent(data),
                                onOpenReceipt: (inv) =>
                                    _openReceipt(inv, data.profile),
                              )
                            : HistoryTab(
                                key: const ValueKey('history'),
                                snapshot: data,
                                now: now,
                                onOpenReceipt: (inv) =>
                                    _openReceipt(inv, data.profile),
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

/// Tab 0 — Dues & Pay. A plain `ListView` gives each card its own
/// RepaintBoundary, so scrolling recomposites instead of repainting.
class _DuesTab extends StatelessWidget {
  const _DuesTab({
    super.key,
    required this.snapshot,
    required this.now,
    required this.hasCurrentBalance,
    required this.onPay,
    required this.onPayWith,
    required this.onShare,
    required this.onOpenReceipt,
  });

  final PaymentsSnapshot snapshot;
  final DateTime now;
  final bool hasCurrentBalance;
  final VoidCallback onPay;
  final ValueChanged<UpiApp> onPayWith;
  final VoidCallback onShare;
  final ValueChanged<RentInvoice> onOpenReceipt;

  @override
  Widget build(BuildContext context) {
    final primary = snapshot.primaryInvoice;
    final bottomPadding = (MediaQuery.paddingOf(context).bottom + 16)
        .clamp(100.0, double.infinity)
        .toDouble();

    return ListView(
      key: const PageStorageKey('payments-dues'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(20, 16, 20, bottomPadding),
      children: [
        MotionEntrance(
          index: 1,
          child: HeroStatementCard(
            snapshot: snapshot,
            now: now,
            hasCurrentBalance: hasCurrentBalance,
            onPay: onPay,
            onShare: onShare,
            onViewInvoice: primary == null
                ? null
                : () => onOpenReceipt(primary),
          ),
        ),
        const SizedBox(height: 16),
        MotionEntrance(
          index: 2,
          child: SecurityDepositCard(profile: snapshot.profile),
        ),
        if (hasCurrentBalance) ...[
          const SizedBox(height: 16),
          MotionEntrance(
            index: 3,
            child: UPISection(enabled: snapshot.hasDues, onPay: onPayWith),
          ),
          const SizedBox(height: 16),
          const MotionEntrance(index: 4, child: AutopayCard()),
          const SizedBox(height: 16),
          MotionEntrance(
            index: 5,
            child: BankTransferCard(profile: snapshot.profile),
          ),
        ],
      ],
    );
  }
}
