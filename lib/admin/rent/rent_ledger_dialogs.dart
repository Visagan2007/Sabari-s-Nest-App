import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import 'rent_ledger_models.dart';

Future<T?> _showFinanceDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final callerDirectionality = context
      .getInheritedWidgetOfExactType<Directionality>();
  final callerMedia = context.getInheritedWidgetOfExactType<MediaQuery>();
  final navigatorMedia = navigator.context
      .getInheritedWidgetOfExactType<MediaQuery>();
  final scopedMedia =
      callerMedia != null && !identical(callerMedia, navigatorMedia)
      ? callerMedia.data
      : null;

  final route = MotionDialogRoute<T>(
    context: context,
    builder: (dialogContext) {
      Widget result = Builder(builder: builder);
      if (scopedMedia != null) {
        result = MediaQuery(data: scopedMedia, child: result);
      }
      if (callerDirectionality != null) {
        result = Directionality(
          textDirection: callerDirectionality.textDirection,
          child: result,
        );
      }
      return result;
    },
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

Future<({num? rent, int? deposit, bool depositPaid})?> showEditFinancesDialog(
  BuildContext context, {
  required String residentName,
  required num currentRent,
  required int currentDeposit,
  required bool currentDepositPaid,
}) async {
  final rentController = TextEditingController(
    text: RentMoney.inputText(currentRent),
  );
  final depositController = TextEditingController(
    text: currentDeposit.toString(),
  );
  var isDepositPaid = currentDepositPaid;

  try {
    final confirm = await _showFinanceDialog<bool>(
      context,
      builder: (dialogContext) {
        final palette = AppPalette.of(dialogContext);
        final onPrimary = Theme.of(dialogContext).colorScheme.onPrimary;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              backgroundColor: palette.cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: palette.borderCard, width: 1),
              ),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: palette.brand700.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.account_balance_wallet_rounded,
                      color: palette.brand700,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Edit Finances for $residentName',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                      ),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Update rent amount & security deposit details below:',
                      style: TextStyle(fontSize: 13, color: palette.ink500),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: rentController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: TextStyle(
                        color: palette.ink900,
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
                        color: palette.ink900,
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
                        color: palette.surfaceContainer,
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
                              color: palette.ink900,
                            ),
                          ),
                          contentPadding: EdgeInsets.zero,
                          value: isDepositPaid,
                          activeThumbColor: onPrimary,
                          activeTrackColor: palette.brand700,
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
              ),
              actions: [
                MotionPress(
                  child: TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(
                      'Cancel',
                      style: TextStyle(color: palette.ink500),
                    ),
                  ),
                ),
                MotionPress(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: palette.brand700,
                      foregroundColor: onPrimary,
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

    if (confirm != true) return null;
    final parsedRent = num.tryParse(rentController.text.trim());
    final parsedDeposit = num.tryParse(depositController.text.trim());
    final validDeposit = parsedDeposit != null && parsedDeposit.isFinite
        ? parsedDeposit.toInt()
        : null;
    return (
      rent: parsedRent,
      deposit: validDeposit,
      depositPaid: isDepositPaid,
    );
  } finally {
    rentController.dispose();
    depositController.dispose();
  }
}

Future<({bool confirmed, num? amount})> showGenerateInvoiceDialog(
  BuildContext context, {
  required String residentName,
  required String monthYear,
}) async {
  final amountController = TextEditingController(text: '8500');
  try {
    final confirm = await _showFinanceDialog<bool>(
      context,
      builder: (dialogContext) {
        final palette = AppPalette.of(dialogContext);
        final onPrimary = Theme.of(dialogContext).colorScheme.onPrimary;
        return AlertDialog(
          backgroundColor: palette.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: palette.borderCard, width: 1),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: palette.brand700.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.receipt_long_rounded,
                  color: palette.brand700,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Generate Invoice for $residentName',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: palette.ink900,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_month_rounded,
                        size: 16,
                        color: palette.brand700,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Month: $monthYear',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                            color: palette.ink900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: TextStyle(
                    color: palette.ink900,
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
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text('Cancel', style: TextStyle(color: palette.ink500)),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.brand700,
                  foregroundColor: onPrimary,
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

    if (confirm != true) return (confirmed: false, amount: null);
    return (
      confirmed: true,
      amount: num.tryParse(amountController.text.trim()),
    );
  } finally {
    amountController.dispose();
  }
}

Future<({bool confirmed, num? amount})> showGenerateMissingInvoicesDialog(
  BuildContext context, {
  required int missingCount,
  required String monthYear,
}) async {
  final amountController = TextEditingController(text: '8500');
  try {
    final confirm = await _showFinanceDialog<bool>(
      context,
      builder: (dialogContext) {
        final palette = AppPalette.of(dialogContext);
        final onPrimary = Theme.of(dialogContext).colorScheme.onPrimary;
        return AlertDialog(
          backgroundColor: palette.cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: palette.borderCard, width: 1),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: palette.brand700.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.bolt_rounded,
                  color: palette.brand700,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Generate Missing Invoices',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    color: palette.ink900,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This will generate standard invoices for all $missingCount resident${missingCount == 1 ? '' : 's'} who don\'t have one for $monthYear.',
                  style: TextStyle(
                    color: palette.ink500,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: TextStyle(
                    color: palette.ink900,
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
          ),
          actions: [
            MotionPress(
              child: TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text('Cancel', style: TextStyle(color: palette.ink500)),
              ),
            ),
            MotionPress(
              child: ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.brand700,
                  foregroundColor: onPrimary,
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

    if (confirm != true) return (confirmed: false, amount: null);
    return (
      confirmed: true,
      amount: num.tryParse(amountController.text.trim()),
    );
  } finally {
    amountController.dispose();
  }
}
