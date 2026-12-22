import 'package:material_ui/material_ui.dart';

import '../../core/network/app_connectivity.dart';
import '../../core/network/app_failure.dart';
import '../../core/state/load_state.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/glass/frosted_glass_card.dart';
import '../../shared/widgets/bouncing_button.dart';
import '../payments/payments_models.dart';

/// Compact status pill shown under the resident greeting.
class HomeMicroBadge extends StatelessWidget {
  const HomeMicroBadge({
    super.key,
    required this.text,
    required this.backgroundColor,
    required this.textColor,
    required this.icon,
    required this.iconColor,
  });

  final String text;
  final Color backgroundColor;
  final Color textColor;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Inline loading / retry status row for independent home sections.
class HomeSectionStatus extends StatelessWidget {
  const HomeSectionStatus({
    super.key,
    required this.state,
    required this.loading,
    required this.onRetry,
  });

  final LoadStateController state;
  final String loading;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final error = state.error;
    final offline = AppConnectivityScope.maybeOf(context)?.isOffline ?? false;
    final failure = error == null
        ? null
        : AppFailure.from(error, offline: offline);
    final label =
        failure?.title ??
        (offline
            ? 'Connect to load this information.'
            : state.isSlow
            ? 'Still loading. Check your connection.'
            : loading);
    return Semantics(
      liveRegion: failure != null || state.isSlow,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          if (failure?.canRetry == true)
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// Hero rent card displayed on the student home screen.
class HomeRentSummaryCard extends StatelessWidget {
  const HomeRentSummaryCard({
    super.key,
    required this.rentLoad,
    required this.amountDue,
    required this.billingLabel,
    required this.dueDateStr,
    required this.isPaid,
    required this.onRetry,
    required this.onOpenPayments,
  });

  final LoadStateController rentLoad;
  final num? amountDue;
  final String? billingLabel;
  final String? dueDateStr;
  final bool isPaid;
  final Future<void> Function() onRetry;
  final VoidCallback onOpenPayments;

  @override
  Widget build(BuildContext context) {
    if (!rentLoad.hasLoaded) {
      return FrostedGlassCard(
        useBlur: false,
        borderRadius: 20,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Rent summary', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 6),
            HomeSectionStatus(
              state: rentLoad,
              loading: 'Loading rent summary…',
              onRetry: onRetry,
            ),
          ],
        ),
      );
    }

    if (amountDue == null) {
      return const SizedBox.shrink();
    }

    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final monthLabel = (billingLabel == null || billingLabel!.trim().isEmpty)
        ? 'Monthly'
        : billingLabel!.trim();
    final formattedAmount = Money.format(isPaid ? 0 : amountDue!);

    return BouncingButton(
      onTap: onOpenPayments,
      child: FrostedGlassCard(
        useBlur: false,
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        gradient: LinearGradient(
          colors: isDark
              ? [palette.cardColor, palette.cardColor]
              : (isPaid
                    ? [const Color(0xFF2C5E53), const Color(0xFF3A786B)]
                    : [
                        const Color(0xFF3A655B).withValues(alpha: 0.95),
                        const Color(0xFF4C786D).withValues(alpha: 0.95),
                      ]),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: isDark
              ? palette.borderCard
              : Colors.white.withValues(alpha: 0.25),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.4)
                : const Color(0xFF3A655B).withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "SABARI'S NEST DUES",
                        style: TextStyle(
                          color: isDark ? palette.brand700 : palette.mint500,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$monthLabel Rent',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (!isPaid)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.pink100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        dueDateStr ?? 'Due Soon',
                        style: TextStyle(
                          color: palette.statusDanger,
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'PAID',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Text(
                  formattedAmount,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -1,
                  ),
                ),
                const Padding(
                  padding: EdgeInsetsDirectional.only(bottom: 5.0, start: 4.0),
                  child: Text(
                    '/ month',
                    style: TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (!isPaid)
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isDark ? palette.brand700 : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      color: isDark ? palette.onBrand : palette.statusWarning,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Pay via UPI / GPay',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: isDark
                              ? palette.onBrand
                              : const Color(0xFF3A655B),
                          fontWeight: FontWeight.bold,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle, color: Colors.white, size: 18),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Payment Complete • View Ledger',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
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
}

/// Mess meal plan summary card with responsive chips for large text scales.
class HomeMessMealCard extends StatelessWidget {
  const HomeMessMealCard({
    super.key,
    required this.currentMeal,
    required this.mealLoad,
    required this.attendingMeals,
    required this.isTodayLoaded,
    required this.onOpenMessPlan,
    required this.onRefreshMeals,
  });

  final String currentMeal;
  final LoadStateController mealLoad;
  final Set<String> attendingMeals;
  final bool isTodayLoaded;
  final VoidCallback onOpenMessPlan;
  final Future<void> Function() onRefreshMeals;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final header = Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.mint100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.restaurant_menu, color: palette.brand700, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Mess Meal Plan',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Next meal: $currentMeal • Tap to edit meals',
                style: TextStyle(fontSize: 12, color: palette.ink500),
              ),
            ],
          ),
        ),
        Icon(Icons.chevron_right, color: palette.ink500),
      ],
    );

    if (isTodayLoaded) {
      return BouncingButton(
        onTap: onOpenMessPlan,
        child: FrostedGlassCard(
          useBlur: false,
          borderRadius: 20,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 14),
              _MealChipsGrid(attendingMeals: attendingMeals),
            ],
          ),
        ),
      );
    }

    return FrostedGlassCard(
      useBlur: false,
      borderRadius: 20,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BouncingButton(onTap: onOpenMessPlan, child: header),
          const SizedBox(height: 14),
          if (mealLoad.hasLoaded)
            TextButton(
              onPressed: onRefreshMeals,
              child: const Text('Refresh meal choices'),
            )
          else
            HomeSectionStatus(
              state: mealLoad,
              loading: 'Loading meal choices…',
              onRetry: onRefreshMeals,
            ),
        ],
      ),
    );
  }
}

class _MealChipsGrid extends StatelessWidget {
  const _MealChipsGrid({required this.attendingMeals});

  final Set<String> attendingMeals;

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        const spacing = 8.0;
        final threeColMinWidth = textScaler.scale(86) * 3 + spacing * 2;
        final twoColMinWidth = textScaler.scale(62) * 2 + spacing;
        final columns = maxWidth >= threeColMinWidth
            ? 3
            : (maxWidth >= twoColMinWidth ? 2 : 1);
        final chipWidth = ((maxWidth - spacing * (columns - 1)) / columns)
            .clamp(0.0, maxWidth)
            .floorToDouble();

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            SizedBox(
              width: chipWidth,
              child: _MealChip(
                label: 'Breakfast',
                isAttending: attendingMeals.contains('breakfast'),
              ),
            ),
            SizedBox(
              width: chipWidth,
              child: _MealChip(
                label: 'Lunch',
                isAttending: attendingMeals.contains('lunch'),
              ),
            ),
            SizedBox(
              width: chipWidth,
              child: _MealChip(
                label: 'Dinner',
                isAttending: attendingMeals.contains('dinner'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MealChip extends StatelessWidget {
  const _MealChip({required this.label, required this.isAttending});

  final String label;
  final bool isAttending;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: isAttending ? palette.mint100 : palette.surface100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isAttending
              ? palette.brand700.withValues(alpha: 0.3)
              : palette.borderCard,
        ),
      ),
      child: Column(
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: palette.ink900,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isAttending
                    ? Icons.check_circle_rounded
                    : Icons.cancel_outlined,
                size: 11,
                color: isAttending ? palette.brand700 : palette.ink500,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  isAttending ? 'Going' : 'Skip',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    color: isAttending ? palette.brand700 : palette.ink500,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Discreet helpdesk / SOS card opening the warden emergency bottom sheet.
class HomeSupportDeskCard extends StatelessWidget {
  const HomeSupportDeskCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return BouncingButton(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
        decoration: BoxDecoration(
          color: palette.surface50,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: palette.borderCard),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: palette.brand700.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.shield_outlined,
                color: palette.brand700,
                size: 17,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Campus Support Desk',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.ink900,
                    ),
                  ),
                  Text(
                    'Warden & Security Gate assistance',
                    style: TextStyle(fontSize: 11, color: palette.ink500),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: palette.ink500),
          ],
        ),
      ),
    );
  }
}
