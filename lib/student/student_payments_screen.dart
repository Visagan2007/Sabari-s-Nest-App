import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../shared/time_service.dart';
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
  const StudentPaymentsScreen({super.key});

  @override
  State<StudentPaymentsScreen> createState() => _StudentPaymentsScreenState();
}

class _StudentPaymentsScreenState extends State<StudentPaymentsScreen> {
  final PaymentsController _controller = PaymentsController();
  final Listenable _themeChanges =
      Listenable.merge([appThemeMode, isBlackAndWhiteTheme]);
  late final AppLifecycleListener _lifecycle;

  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _controller.start();
    // Returning from a UPI app (or the background) is the most likely moment
    // for a payment to have been reconciled — re-sync once, debounced.
    _lifecycle = AppLifecycleListener(onResume: _controller.requestRefresh);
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

  void _openPaymentSheet(PaymentsSnapshot data, {bool showQr = false}) {
    if (!data.hasDues) return;
    HapticFeedback.mediumImpact();
    final now = TimeService.now();
    PaymentMethodSheet.show(
      context,
      billingLabel: data.billingLabel(now),
      request: _requestFor(data, now),
      showQr: showQr,
      onSelect: (app) => _payWith(app, data),
    );
  }

  Future<void> _payWith(UpiApp app, PaymentsSnapshot data) async {
    if (!data.hasDues) return;
    HapticFeedback.selectionClick();
    final result = await UpiLauncher.launch(
      app,
      _requestFor(data, TimeService.now()),
    );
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
        _openPaymentSheet(data, showQr: true);
      case UpiLaunchResult.unsupportedPlatform:
        _openPaymentSheet(data, showQr: true);
    }
  }

  void _shareWithParent(PaymentsSnapshot data) {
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
            backgroundColor: palette.surface,
            body: SafeArea(
              child: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) => _buildBody(context),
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
    final error = _controller.error;
    final now = TimeService.now();

    return Column(
      children: [
        PaymentsSegmentedControl(
          selectedIndex: _selectedTab,
          snapshot: data,
          onChanged: (index) => setState(() => _selectedTab = index),
        ),
        if (data != null && error != null)
          _StaleDataBanner(onRetry: _controller.refresh),
        Expanded(
          child: data == null
              ? (error == null
                    ? Center(child: CircularProgressIndicator(color: p.brand))
                    : _LoadErrorView(onRetry: _controller.refresh))
              : RefreshIndicator(
                  onRefresh: _controller.refresh,
                  color: p.brand,
                  backgroundColor: p.surface0,
                  child: KeyedSubtree(
                    key: ValueKey(_selectedTab),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                      builder: (context, progress, child) {
                        return Transform.translate(
                          offset: Offset(0, 18 * (1.0 - progress)),
                          child: Opacity(
                            opacity: progress.clamp(0.0, 1.0),
                            child: child,
                          ),
                        );
                      },
                      child: _selectedTab == 0
                          ? _DuesTab(
                              key: const ValueKey('dues'),
                              snapshot: data,
                              now: now,
                              onPay: () => _openPaymentSheet(data),
                              onPayWith: (app) => _payWith(app, data),
                              onShare: () => _shareWithParent(data),
                              onOpenReceipt: (inv) => _openReceipt(inv, data.profile),
                            )
                          : HistoryTab(
                              key: const ValueKey('history'),
                              snapshot: data,
                              now: now,
                              onOpenReceipt: (inv) => _openReceipt(inv, data.profile),
                            ),
                    ),
                  ),
                ),
        ),
      ],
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
    required this.onPay,
    required this.onPayWith,
    required this.onShare,
    required this.onOpenReceipt,
  });

  final PaymentsSnapshot snapshot;
  final DateTime now;
  final VoidCallback onPay;
  final ValueChanged<UpiApp> onPayWith;
  final VoidCallback onShare;
  final ValueChanged<RentInvoice> onOpenReceipt;

  @override
  Widget build(BuildContext context) {
    final primary = snapshot.primaryInvoice;

    return ListView(
      key: const PageStorageKey('payments-dues'),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
      children: [
        HeroStatementCard(
          snapshot: snapshot,
          now: now,
          onPay: onPay,
          onShare: onShare,
          onViewInvoice: primary == null ? null : () => onOpenReceipt(primary),
        ),
        const SizedBox(height: 16),
        SecurityDepositCard(profile: snapshot.profile),
        const SizedBox(height: 16),
        UPISection(enabled: snapshot.hasDues, onPay: onPayWith),
        const SizedBox(height: 16),
        const AutopayCard(),
        const SizedBox(height: 16),
        BankTransferCard(profile: snapshot.profile),
      ],
    );
  }
}


class _StaleDataBanner extends StatelessWidget {
  const _StaleDataBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return Material(
      color: p.isDark ? const Color(0xFF332A1C) : const Color(0xFFFEF7E8),
      child: InkWell(
        onTap: onRetry,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.cloud_off_rounded, size: 16, color: p.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Couldn't sync — showing last loaded balance.",
                  style: TextStyle(fontSize: 12, color: p.ink700),
                ),
              ),
              Text(
                'Retry',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: p.brand,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown when the first load fails. The old screen swallowed the error and
/// rendered "₹0 · All Cleared · Account in Good Standing" instead.
class _LoadErrorView extends StatelessWidget {
  const _LoadErrorView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final p = PaymentsTheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 48, color: p.ink300),
            const SizedBox(height: 12),
            Text(
              "Couldn't load your payments",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: p.ink900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Check your connection and try again. Your balance has not changed.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: p.ink500),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
              style: FilledButton.styleFrom(backgroundColor: p.brand),
            ),
          ],
        ),
      ),
    );
  }
}
