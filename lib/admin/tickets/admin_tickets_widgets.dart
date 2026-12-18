import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/bouncing_button.dart';

class AdminTicketsHeader extends StatelessWidget {
  const AdminTicketsHeader({
    super.key,
    required this.sortBy,
    required this.onSortChanged,
    required this.onRefresh,
  });

  final String sortBy;
  final ValueChanged<String> onSortChanged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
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
                        color: palette.ink900,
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
                      color: palette.brand700.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: palette.brand700.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: palette.brand700,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'LIVE',
                          style: TextStyle(
                            color: palette.brand700,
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
                style: TextStyle(fontSize: 13, color: palette.ink500),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PopupMenuButton<String>(
              initialValue: sortBy,
              tooltip: 'Sort tickets',
              padding: EdgeInsets.zero,
              icon: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: palette.cardColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.borderCard),
                    ),
                    child: Icon(
                      Icons.sort_rounded,
                      size: 20,
                      color: palette.ink700,
                    ),
                  ),
                ),
              ),
              onSelected: onSortChanged,
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'newest', child: Text('Newest First')),
                PopupMenuItem(
                  value: 'priority',
                  child: Text('Priority: High to Low'),
                ),
                PopupMenuItem(
                  value: 'oldest',
                  child: Text('Oldest (Pending Queue)'),
                ),
              ],
            ),
            const SizedBox(width: 4),
            Tooltip(
              message: 'Refresh tickets',
              child: BouncingButton(
                semanticLabel: 'Refresh tickets',
                excludeChildSemantics: true,
                onTap: () {
                  HapticFeedback.lightImpact();
                  onRefresh();
                },
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: palette.cardColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.borderCard),
                  ),
                  child: Icon(
                    Icons.refresh_rounded,
                    size: 20,
                    color: palette.ink700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class AdminTicketsEmptyState extends StatelessWidget {
  const AdminTicketsEmptyState({
    super.key,
    required this.hasFilters,
    required this.onResetFilters,
  });

  final bool hasFilters;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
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
                color: palette.brand700.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                hasFilters
                    ? Icons.search_off_rounded
                    : Icons.check_circle_outline_rounded,
                size: 36,
                color: palette.brand700,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              hasFilters ? 'No matching tickets' : 'All caught up!',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: palette.ink900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasFilters
                  ? 'Try tweaking your search keywords or active filters.'
                  : 'No active maintenance issues currently logged.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: palette.ink500),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Reset All Filters'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.brand700,
                  foregroundColor: palette.onBrand,
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                onPressed: onResetFilters,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
