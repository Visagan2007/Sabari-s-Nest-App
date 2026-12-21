import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_avatar.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'rent_ledger_models.dart';

class RentMonthSelector extends StatelessWidget {
  const RentMonthSelector({
    super.key,
    required this.monthLabel,
    required this.isCurrentMonth,
    required this.disabled,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onResetToCurrentMonth,
  });

  final String monthLabel;
  final bool isCurrentMonth;
  final bool disabled;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onResetToCurrentMonth;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.brand700.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.brand700.withValues(alpha: 0.25)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MergeSemantics(
                child: Semantics(
                  button: true,
                  enabled: !disabled,
                  label: 'Previous month',
                  child: Tooltip(
                    message: 'Previous month',
                    excludeFromSemantics: true,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: disabled ? null : onPreviousMonth,
                        borderRadius: BorderRadius.circular(10),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          child: Center(
                            child: Icon(
                              Icons.chevron_left_rounded,
                              size: 20,
                              color: disabled
                                  ? palette.ink300
                                  : palette.brand700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Icon(
                Icons.calendar_month_rounded,
                size: 13,
                color: palette.brand700,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  monthLabel.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: palette.brand700,
                  ),
                ),
              ),
              MergeSemantics(
                child: Semantics(
                  button: true,
                  enabled: !disabled,
                  label: 'Next month',
                  child: Tooltip(
                    message: 'Next month',
                    excludeFromSemantics: true,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: disabled ? null : onNextMonth,
                        borderRadius: BorderRadius.circular(10),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          child: Center(
                            child: Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: disabled
                                  ? palette.ink300
                                  : palette.brand700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!isCurrentMonth)
          MergeSemantics(
            child: Semantics(
              button: true,
              enabled: !disabled,
              label: 'Jump to current month',
              child: Tooltip(
                message: 'Jump to current month',
                excludeFromSemantics: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: disabled ? null : onResetToCurrentMonth,
                    borderRadius: BorderRadius.circular(10),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      child: Center(
                        child: ExcludeSemantics(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surfaceContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Today',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: palette.ink700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class RentExecutiveHeroCard extends StatelessWidget {
  const RentExecutiveHeroCard({
    super.key,
    required this.monthLabel,
    required this.isCurrentMonth,
    required this.monthSwitchDisabled,
    required this.actionsDisabled,
    required this.summary,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onResetToCurrentMonth,
    required this.onRefresh,
    required this.onGenerateMissing,
    this.onExportPdf,
    this.onExportCsv,
    this.csvExportDisabled = false,
  });

  final String monthLabel;
  final bool isCurrentMonth;
  final bool monthSwitchDisabled;
  final bool actionsDisabled;
  final RentLedgerSummary summary;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onResetToCurrentMonth;
  final VoidCallback onRefresh;
  final VoidCallback onGenerateMissing;
  final VoidCallback? onExportPdf;
  final VoidCallback? onExportCsv;
  final bool csvExportDisabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final ratio = summary.collectionRatio;
    final missingCount = summary.missingInvoicesCount;
    final liveGreen = palette.isDark
        ? palette.mint500
        : const Color(0xFF059669);

    return Container(
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: palette.borderCard, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.28 : 0.05),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                RentMonthSelector(
                  monthLabel: monthLabel,
                  isCurrentMonth: isCurrentMonth,
                  disabled: monthSwitchDisabled,
                  onPreviousMonth: onPreviousMonth,
                  onNextMonth: onNextMonth,
                  onResetToCurrentMonth: onResetToCurrentMonth,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onExportCsv != null || csvExportDisabled) ...[
                      IconButton(
                        tooltip: 'Export monthly ledger CSV',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: csvExportDisabled ? null : onExportCsv,
                        icon: Icon(
                          Icons.table_view_rounded,
                          color: csvExportDisabled
                              ? palette.ink300
                              : palette.brand700,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (onExportPdf != null) ...[
                      IconButton(
                        tooltip: 'Export monthly ledger PDF',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: onExportPdf,
                        icon: Icon(
                          Icons.picture_as_pdf_rounded,
                          color: palette.brand700,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    BouncingButton(
                      onTap: onRefresh,
                      semanticLabel: 'Live status, refresh rent ledger',
                      excludeChildSemantics: true,
                      child: Tooltip(
                        message: 'Refresh rent ledger',
                        excludeFromSemantics: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceContainer,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: palette.borderCard,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: liveGreen,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'LIVE',
                                style: TextStyle(
                                  color: liveGreen,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Icon(
                                Icons.refresh_rounded,
                                size: 15,
                                color: palette.ink500,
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
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    title: 'Collected',
                    amount: RentMoney.formatCompact(summary.totalCollected),
                    subtitle: '${summary.paidResidentsCount} paid',
                    accentColor: palette.brand700,
                    icon: Icons.check_circle_outline_rounded,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    title: 'Pending',
                    amount: RentMoney.formatCompact(summary.totalPending),
                    subtitle: '${summary.pendingResidentsCount} due',
                    accentColor: palette.statusWarning,
                    icon: Icons.hourglass_top_rounded,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricTile(
                    title: 'Total',
                    amount: RentMoney.formatCompact(summary.totalExpected),
                    subtitle: '${(ratio * 100).round()}% recovery',
                    accentColor: palette.brand700,
                    icon: Icons.account_balance_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Collection Recovery Rate',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: palette.ink500,
                        ),
                      ),
                    ),
                    Text(
                      '${(ratio * 100).toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: liveGreen,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Semantics(
                  label: 'Collection recovery rate',
                  value: '${(ratio * 100).toStringAsFixed(1)}%',
                  child: ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: ratio,
                        minHeight: 7,
                        backgroundColor: palette.isDark
                            ? palette.surface50
                            : palette.surface100,
                        color: liveGreen,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (missingCount > 0) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.warningBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: palette.statusWarning.withValues(alpha: 0.35),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final message = Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: palette.statusWarning,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '$missingCount resident${missingCount > 1 ? 's have' : ' has'} no invoice for $monthLabel',
                            style: TextStyle(
                              color: palette.statusWarning,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    );
                    final generateButton = BouncingButton(
                      onTap: actionsDisabled ? null : onGenerateMissing,
                      semanticLabel: 'Generate all missing invoices',
                      excludeChildSemantics: true,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: palette.statusWarning,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'Generate All',
                          style: TextStyle(
                            color: palette.isDark
                                ? palette.surface
                                : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    );
                    final stackBanner =
                        constraints.maxWidth < 260 ||
                        (constraints.maxWidth < 380 &&
                            MediaQuery.textScalerOf(context).scale(12.5) > 16);
                    if (stackBanner) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          message,
                          const SizedBox(height: 8),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: generateButton,
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: message),
                        const SizedBox(width: 8),
                        generateButton,
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.title,
    required this.amount,
    required this.subtitle,
    required this.accentColor,
    required this.icon,
  });

  final String title;
  final String amount;
  final String subtitle;
  final Color accentColor;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surface50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.22),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: accentColor),
              const SizedBox(width: 5),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: palette.ink500,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amount,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.bold,
                color: palette.ink900,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              subtitle,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RentFilterBar extends StatelessWidget {
  const RentFilterBar({
    super.key,
    required this.searchController,
    required this.availableFloors,
    required this.selectedFloor,
    required this.selectedStatusFilter,
    required this.totalResidents,
    required this.summary,
    required this.onFloorChanged,
    required this.onStatusChanged,
  });

  final TextEditingController searchController;
  final List<String> availableFloors;
  final String selectedFloor;
  final String selectedStatusFilter;
  final int totalResidents;
  final RentLedgerSummary summary;
  final ValueChanged<String> onFloorChanged;
  final ValueChanged<String> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final currentFloorValue = availableFloors.contains(selectedFloor)
        ? selectedFloor
        : 'All';

    return Column(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.borderCard, width: 1),
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: searchController,
              builder: (context, value, _) => TextField(
                controller: searchController,
                style: TextStyle(color: palette.ink900, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'Search resident, room number, or bed...',
                  hintStyle: TextStyle(color: palette.ink500, fontSize: 13),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: palette.ink500,
                    size: 20,
                  ),
                  suffixIcon: value.text.isNotEmpty
                      ? IconButton(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          tooltip: 'Clear search',
                          icon: Icon(
                            Icons.clear_rounded,
                            color: palette.ink500,
                            size: 18,
                          ),
                          onPressed: searchController.clear,
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              _FloorDropdownChip(
                availableFloors: availableFloors,
                currentFloorValue: currentFloorValue,
                onChanged: onFloorChanged,
              ),
              const SizedBox(width: 8),
              _StatusFilterChip(
                label: 'All ($totalResidents)',
                isSelected: selectedStatusFilter == 'all',
                activeColor: palette.brand700,
                onTap: () => onStatusChanged('all'),
              ),
              const SizedBox(width: 6),
              _StatusFilterChip(
                label: 'Due (${summary.pendingResidentsCount})',
                isSelected: selectedStatusFilter == 'pending',
                activeColor: palette.statusWarning,
                onTap: () => onStatusChanged('pending'),
              ),
              const SizedBox(width: 6),
              _StatusFilterChip(
                label: 'Paid (${summary.paidResidentsCount})',
                isSelected: selectedStatusFilter == 'paid',
                activeColor: palette.brand700,
                onTap: () => onStatusChanged('paid'),
              ),
              const SizedBox(width: 6),
              _StatusFilterChip(
                label: 'No Invoice (${summary.missingInvoicesCount})',
                isSelected: selectedStatusFilter == 'unbilled',
                activeColor: palette.statusDanger,
                onTap: () => onStatusChanged('unbilled'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FloorDropdownChip extends StatelessWidget {
  const _FloorDropdownChip({
    required this.availableFloors,
    required this.currentFloorValue,
    required this.onChanged,
  });

  final List<String> availableFloors;
  final String currentFloorValue;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isFiltered = currentFloorValue != 'All';
    final activeColor = palette.brand700;

    return Semantics(
      label: 'Filter by floor',
      value: currentFloorValue == 'All' ? 'All Floors' : currentFloorValue,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(
            color: isFiltered
                ? activeColor.withValues(alpha: 0.15)
                : palette.surfaceContainer.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFiltered ? activeColor : palette.borderCard,
              width: isFiltered ? 1.5 : 1,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: currentFloorValue,
              icon: Icon(
                Icons.arrow_drop_down_rounded,
                color: isFiltered ? activeColor : palette.ink500,
                size: 20,
              ),
              isDense: true,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: isFiltered ? activeColor : palette.ink900,
              ),
              dropdownColor: palette.cardColor,
              items: availableFloors
                  .map(
                    (floor) => DropdownMenuItem<String>(
                      value: floor,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.layers_outlined,
                            size: 14,
                            color: palette.brand700,
                          ),
                          const SizedBox(width: 6),
                          Text(floor == 'All' ? 'All Floors' : floor),
                        ],
                      ),
                    ),
                  )
                  .toList(growable: false),
              selectedItemBuilder: (context) => availableFloors
                  .map(
                    (floor) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.layers_outlined,
                          size: 13,
                          color: isFiltered ? activeColor : palette.ink500,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          floor == 'All' ? 'All Floors' : floor,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: isFiltered ? activeColor : palette.ink900,
                          ),
                        ),
                      ],
                    ),
                  )
                  .toList(growable: false),
              onChanged: (newVal) {
                if (newVal != null) onChanged(newVal);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusFilterChip extends StatelessWidget {
  const _StatusFilterChip({
    required this.label,
    required this.isSelected,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      child: BouncingButton(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.durationOf(context, AppMotion.micro),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? activeColor.withValues(alpha: 0.18)
                : palette.surfaceContainer.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? activeColor : palette.borderCard,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
              color: isSelected ? activeColor : palette.ink500,
            ),
          ),
        ),
      ),
    );
  }
}

class RentRoomCard extends StatelessWidget {
  const RentRoomCard({
    super.key,
    required this.roomNo,
    required this.residentsInRoom,
    required this.invoicesByResidentId,
    required this.actionsDisabled,
    required this.onAddRent,
    required this.onEditFinances,
    required this.onMarkPaid,
    this.onRecordPayment,
  });

  final String roomNo;
  final List<Map<String, dynamic>> residentsInRoom;
  final Map<String, Map<String, dynamic>> invoicesByResidentId;
  final bool actionsDisabled;
  final void Function(String residentId, String name) onAddRent;
  final void Function(
    String residentId,
    String name,
    String invoiceId,
    num amountDue,
    int deposit,
    bool depositPaid,
  )
  onEditFinances;
  final void Function(String invoiceId, String name) onMarkPaid;
  final void Function(
    String invoiceId,
    Map<String, dynamic> resident,
    Map<String, dynamic> invoice,
  )?
  onRecordPayment;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    var paidInRoom = 0;
    var pendingInRoom = 0;

    for (final resident in residentsInRoom) {
      final residentId = (resident['id'] ?? '').toString().trim();
      final inv = residentId.isEmpty ? null : invoicesByResidentId[residentId];
      if (inv != null) {
        final metrics = RentInvoiceMetrics.fromRow(inv);
        if (metrics.isPaid) {
          paidInRoom++;
        } else {
          pendingInRoom++;
        }
      }
    }

    final allSettled =
        residentsInRoom.isNotEmpty && paidInRoom == residentsInRoom.length;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: allSettled
              ? palette.brand700.withValues(alpha: 0.35)
              : palette.borderCard,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.2 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: palette.isDark
                  ? palette.surface50
                  : palette.surfaceContainer,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              border: Border(
                bottom: BorderSide(color: palette.borderCard, width: 1),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.meeting_room_rounded,
                  size: 17,
                  color: palette.brand700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        roomNo == 'Unassigned' ? 'Unassigned' : 'Room $roomNo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                          color: palette.ink900,
                        ),
                      ),
                      Text(
                        '\u2022 ${residentsInRoom.length} Bed${residentsInRoom.length > 1 ? 's' : ''}',
                        style: TextStyle(color: palette.ink500, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (allSettled)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.mint100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: palette.brand700,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'All Settled',
                          style: TextStyle(
                            color: palette.brand700,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (pendingInRoom > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.warningBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$pendingInRoom Due',
                      style: TextStyle(
                        color: palette.statusWarning,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.pink100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Unbilled',
                      style: TextStyle(
                        color: palette.statusDanger,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < residentsInRoom.length; i++)
            RentResidentRow(
              resident: residentsInRoom[i],
              invoice:
                  invoicesByResidentId[(residentsInRoom[i]['id'] ?? '')
                      .toString()
                      .trim()],
              isLast: i == residentsInRoom.length - 1,
              actionsDisabled: actionsDisabled,
              onAddRent: onAddRent,
              onEditFinances: onEditFinances,
              onMarkPaid: onMarkPaid,
              onRecordPayment: onRecordPayment,
            ),
        ],
      ),
    );
  }
}

class RentResidentRow extends StatelessWidget {
  const RentResidentRow({
    super.key,
    required this.resident,
    required this.invoice,
    required this.isLast,
    required this.actionsDisabled,
    required this.onAddRent,
    required this.onEditFinances,
    required this.onMarkPaid,
    this.onRecordPayment,
  });

  final Map<String, dynamic> resident;
  final Map<String, dynamic>? invoice;
  final bool isLast;
  final bool actionsDisabled;
  final void Function(String residentId, String name) onAddRent;
  final void Function(
    String residentId,
    String name,
    String invoiceId,
    num amountDue,
    int deposit,
    bool depositPaid,
  )
  onEditFinances;
  final void Function(String invoiceId, String name) onMarkPaid;
  final void Function(
    String invoiceId,
    Map<String, dynamic> resident,
    Map<String, dynamic> invoice,
  )?
  onRecordPayment;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final residentId = (resident['id'] ?? '').toString().trim();
    final rawName = (resident['name'] ?? '').toString().trim();
    final name = rawName.isEmpty ? 'Unknown' : rawName;
    final bedNo = rentBedLabel(resident['bed_no']);
    final depositRaw = RentMoney.parseNum(resident['security_deposit']);
    final deposit = depositRaw.round();
    final depositPaid =
        resident['deposit_paid'] == true ||
        resident['deposit_paid']?.toString().toLowerCase() == 'true';

    final metrics = RentInvoiceMetrics.fromRow(invoice);
    final invoiceId = (invoice?['id'] ?? '').toString().trim();
    final rowDisabled = actionsDisabled || residentId.isEmpty;

    final avatarBadge = Stack(
      clipBehavior: Clip.none,
      children: [
        AppAvatar(
          radius: 20,
          imageUrl: resident['avatar_url']?.toString(),
          name: name,
          backgroundColor: metrics.isPaid
              ? palette.mint100
              : palette.brand700.withValues(alpha: 0.15),
          foregroundColor: palette.brand700,
          fontSize: 15,
        ),
        Positioned(
          bottom: -4,
          right: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: palette.brand700,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.cardColor, width: 1.2),
            ),
            child: Text(
              bedNo,
              style: TextStyle(
                color: onPrimary,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );

    final residentInfo = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 15,
            color: palette.ink900,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: depositPaid ? palette.mint100 : palette.pink100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Dep: ${RentMoney.format(deposit)} ${depositPaid ? '(Paid)' : '(Unpaid)'}',
                style: TextStyle(
                  color: depositPaid ? palette.brand700 : palette.statusDanger,
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (metrics.roomRent != null || metrics.messCharges != null)
              Text(
                'Room ${RentMoney.format(metrics.roomRent ?? 0)} + Mess ${RentMoney.format(metrics.messCharges ?? 0)}',
                style: TextStyle(fontSize: 11, color: palette.ink500),
              ),
            if (metrics.isPartial)
              Text(
                'Paid ${RentMoney.format(metrics.settled)} · Due ${RentMoney.format(metrics.outstanding)}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: palette.statusWarning,
                ),
              ),
            if (metrics.paymentMethod != null || metrics.upiReference != null)
              Text(
                [
                  if (metrics.paymentMethod != null) metrics.paymentMethod!,
                  if (metrics.upiReference != null) metrics.upiReference!,
                ].join(' · '),
                style: TextStyle(fontSize: 11, color: palette.ink500),
              ),
          ],
        ),
      ],
    );

    final actionArea = !metrics.hasInvoice
        ? BouncingButton(
            onTap: rowDisabled ? null : () => onAddRent(residentId, name),
            semanticLabel: 'Add rent invoice for $name',
            excludeChildSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: palette.brand700.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.brand700.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 15, color: palette.brand700),
                  const SizedBox(width: 4),
                  Text(
                    'Add Rent',
                    style: TextStyle(
                      color: palette.brand700,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        RentMoney.format(metrics.amountDue),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15.5,
                          color: palette.ink900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  MergeSemantics(
                    child: Semantics(
                      button: true,
                      enabled: !rowDisabled && invoiceId.isNotEmpty,
                      label: 'Edit finances for $name',
                      child: Tooltip(
                        message: 'Edit finances for $name',
                        excludeFromSemantics: true,
                        child: MotionPress(
                          enabled: !rowDisabled && invoiceId.isNotEmpty,
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              onTap: (rowDisabled || invoiceId.isEmpty)
                                  ? null
                                  : () => onEditFinances(
                                      residentId,
                                      name,
                                      invoiceId,
                                      metrics.amountDue,
                                      deposit,
                                      depositPaid,
                                    ),
                              borderRadius: BorderRadius.circular(8),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                child: Center(
                                  widthFactor: 1,
                                  heightFactor: 1,
                                  child: Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: palette.surfaceContainer,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Icon(
                                      Icons.edit,
                                      size: 15,
                                      color: palette.brand700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (metrics.isPaid)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: palette.mint100,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 11,
                        color: palette.brand700,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        'PAID',
                        style: TextStyle(
                          color: palette.brand700,
                          fontWeight: FontWeight.w800,
                          fontSize: 10.5,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (metrics.isPartial)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'PARTIAL',
                          style: TextStyle(
                            color: palette.statusWarning,
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    if (onRecordPayment != null && invoice != null)
                      MergeSemantics(
                        child: Semantics(
                          button: true,
                          enabled: !rowDisabled && invoiceId.isNotEmpty,
                          label: 'Record payment for $name',
                          child: InkWell(
                            onTap: (rowDisabled || invoiceId.isEmpty)
                                ? null
                                : () => onRecordPayment!(
                                    invoiceId,
                                    resident,
                                    invoice!,
                                  ),
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              child: Center(
                                widthFactor: 1,
                                heightFactor: 1,
                                child: ExcludeSemantics(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.surfaceContainer,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: palette.borderCard,
                                      ),
                                    ),
                                    child: Text(
                                      'PAY',
                                      style: TextStyle(
                                        color: palette.ink900,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10.5,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    MergeSemantics(
                      child: Semantics(
                        button: true,
                        enabled: !rowDisabled && invoiceId.isNotEmpty,
                        label: 'Mark rent paid for $name',
                        child: MotionPress(
                          enabled: !rowDisabled && invoiceId.isNotEmpty,
                          child: Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              onTap: (rowDisabled || invoiceId.isEmpty)
                                  ? null
                                  : () => onMarkPaid(invoiceId, name),
                              borderRadius: BorderRadius.circular(8),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                child: Center(
                                  widthFactor: 1,
                                  heightFactor: 1,
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.brand700,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'MARK PAID',
                                        style: TextStyle(
                                          color: onPrimary,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 10.5,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : Border(
                bottom: BorderSide(
                  color: palette.isDark
                      ? palette.surface50
                      : palette.surfaceContainer,
                  width: 1,
                ),
              ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackActions =
              constraints.maxWidth < 260 ||
              (constraints.maxWidth < 380 &&
                  MediaQuery.textScalerOf(context).scale(14) > 18);
          if (stackActions) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    avatarBadge,
                    const SizedBox(width: 14),
                    Expanded(child: residentInfo),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actionArea,
                ),
              ],
            );
          }
          return Row(
            children: [
              avatarBadge,
              const SizedBox(width: 14),
              Expanded(child: residentInfo),
              const SizedBox(width: 8),
              Flexible(flex: 0, child: actionArea),
            ],
          );
        },
      ),
    );
  }
}
