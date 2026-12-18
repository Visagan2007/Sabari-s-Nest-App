import 'package:material_ui/material_ui.dart';

import '../../core/state/load_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/bouncing_button.dart';

String formatCompactRupees(num amount) {
  if (!amount.isFinite || amount <= 0) return '\u20B90';
  final rounded = amount.round();
  if (rounded >= 99950) {
    final trimmed = (rounded / 100000)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '\u20B9${trimmed}L';
  }
  if (rounded >= 1000) {
    final formatted = (rounded / 1000).toStringAsFixed(1);
    final trimmed = formatted.endsWith('.0')
        ? formatted.substring(0, formatted.length - 2)
        : formatted;
    return '\u20B9${trimmed}k';
  }
  return '\u20B9$rounded';
}

class DashboardTrackedStatCard extends StatelessWidget {
  const DashboardTrackedStatCard({
    super.key,
    required this.state,
    required this.onRetry,
    required this.child,
  });

  final LoadStateController state;
  final Future<void> Function() onRetry;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (state.hasLoaded) {
          return MotionSwitcher(
            retainOutgoing: false,
            child: KeyedSubtree(
              key: const ValueKey('briefing-content'),
              child: child,
            ),
          );
        }
        if (state.error != null) {
          return MotionSwitcher(
            retainOutgoing: false,
            child: AppFailureView(
              key: const ValueKey('briefing-error'),
              error: state.error!,
              onRetry: onRetry,
              fallback: 'Could not load this briefing.',
            ),
          );
        }
        return MotionSwitcher(
          retainOutgoing: false,
          child: Column(
            key: const ValueKey('briefing-loading'),
            children: [
              MotionShimmer(child: _DashboardSkeletonCard(palette: palette)),
              Text(
                state.isSlow
                    ? 'This briefing is taking longer than expected. Please wait or check your connection.'
                    : 'Loading briefing...',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DashboardSkeletonCard extends StatelessWidget {
  const _DashboardSkeletonCard({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final tint = palette.ink300.withValues(alpha: 0.18);
    return Container(
      width: double.infinity,
      height: 140,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(width: 60, height: 14, color: tint),
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(shape: BoxShape.circle, color: tint),
              ),
            ],
          ),
          Container(width: 80, height: 32, color: tint),
          Container(width: 100, height: 12, color: tint),
        ],
      ),
    );
  }
}

class DashboardStatCard extends StatelessWidget {
  const DashboardStatCard({
    super.key,
    required this.title,
    required this.mainValue,
    required this.suffixValue,
    required this.subValue,
    required this.icon,
    required this.iconColor,
    required this.dotColor,
  });

  final String title;
  final String mainValue;
  final String suffixValue;
  final String subValue;
  final IconData icon;
  final Color iconColor;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.borderCard, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.ink900,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MotionSwitcher(
                retainOutgoing: false,
                child: FittedBox(
                  key: ValueKey(mainValue + suffixValue),
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: RichText(
                    text: TextSpan(
                      children: [
                        TextSpan(
                          text: mainValue,
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: palette.ink900,
                            height: 1.1,
                          ),
                        ),
                        if (suffixValue.isNotEmpty)
                          TextSpan(
                            text: suffixValue,
                            style: TextStyle(
                              fontSize: 18,
                              color: palette.ink500,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      subValue,
                      style: TextStyle(
                        fontSize: 11,
                        color: dotColor,
                        fontWeight: FontWeight.w600,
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
}

class DashboardActionTile extends StatelessWidget {
  const DashboardActionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.badgeCount,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final int? badgeCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return BouncingButton(
      onTap: onTap,
      semanticLabel: badgeCount != null && badgeCount! > 0
          ? '$title, $subtitle, $badgeCount pending'
          : '$title, $subtitle',
      excludeChildSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          color: palette.cardColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: palette.borderCard, width: 1.0),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.mint100,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: palette.brand700, size: 24),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: palette.ink900,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(color: palette.ink500, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (badgeCount != null && badgeCount! > 0) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: palette.warningBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$badgeCount',
                  style: TextStyle(
                    color: palette.ink900,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Icon(Icons.arrow_forward_rounded, size: 22, color: palette.ink700),
          ],
        ),
      ),
    );
  }
}
