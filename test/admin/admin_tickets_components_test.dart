import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/tickets/admin_ticket_styles.dart';
import 'package:hostel_admin/admin/tickets/admin_tickets_filters.dart';
import 'package:hostel_admin/admin/tickets/admin_tickets_widgets.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(TimeService.resetForTesting);

  group('admin_ticket_styles', () {
    test('status/priority/category styles and formatAdminTicketTimeAgo cover all branches', () {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 15, 12, 0),
      );

      for (final palette in [AppPalette.light, AppPalette.dark]) {
        for (final status in [
          'Open',
          'Assigned',
          'In Progress',
          'Resolved',
          'Closed',
          'Rejected',
          'On Hold',
          'Unknown',
        ]) {
          expect(adminTicketStatusColor(palette, status), isA<Color>());
        }
        for (final priority in ['Urgent', 'High', 'Medium', 'Low', 'Other']) {
          expect(adminTicketPriorityColor(palette, priority), isA<Color>());
          expect(adminTicketPriorityIcon(priority), isA<IconData>());
        }
        for (final category in [...defaultTicketCategories, 'Solar Heater']) {
          expect(adminTicketCategoryColor(palette, category), isA<Color>());
          expect(adminTicketCategoryIcon(category), isA<IconData>());
        }
      }

      expect(
        formatAdminTicketTimeAgo(DateTime.utc(2026, 10, 15, 11, 59, 40)),
        'Just now',
      );
      expect(
        formatAdminTicketTimeAgo(DateTime.utc(2026, 10, 15, 11, 45)),
        '15m ago',
      );
      expect(
        formatAdminTicketTimeAgo(DateTime.utc(2026, 10, 15, 10, 0)),
        '2h ago',
      );
      expect(
        formatAdminTicketTimeAgo(DateTime.utc(2026, 10, 14, 12, 0)),
        'Yesterday',
      );
      expect(
        formatAdminTicketTimeAgo(DateTime.utc(2026, 10, 12, 12, 0)),
        '3d ago',
      );
    });
  });

  group('AdminTicketsFilters & AdminTicketsWidgets', () {
    testWidgets(
      'AdminTicketStatsOverview, SearchBar, FilterDropdowns, and ResultsHeader handle selections, resets, and >=48dp targets',
      (tester) async {
        final searchController = TextEditingController(text: 'fan');
        addTearDown(searchController.dispose);

        final statusSelections = <String>[];
        final categorySelections = <String>[];
        var resetCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Column(
                children: [
                  AdminTicketStatsOverview(
                    openCount: 3,
                    inProgressCount: 2,
                    urgentCount: 1,
                    statsAvailable: true,
                    statusFilter: 'Open',
                    onToggleStatus: statusSelections.add,
                  ),
                  AdminTicketStatsOverview(
                    openCount: 0,
                    inProgressCount: 0,
                    urgentCount: 0,
                    statsAvailable: false,
                    statusFilter: 'All',
                    onToggleStatus: statusSelections.add,
                  ),
                  AdminTicketSearchBar(
                    controller: searchController,
                    hasQuery: true,
                  ),
                  AdminTicketFilterDropdowns(
                    statusFilter: 'InvalidStatus',
                    categoryFilter: 'InvalidCategory',
                    categories: const ['Electrical', 'Plumbing'],
                    openCount: 3,
                    inProgressCount: 2,
                    urgentCount: 1,
                    onStatusChanged: statusSelections.add,
                    onCategoryChanged: categorySelections.add,
                  ),
                  AdminTicketResultsHeader(
                    count: 1,
                    hasMore: true,
                    hasActiveFilters: true,
                    onResetFilters: () => resetCalls++,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('—'), findsNWidgets(3));
        expect(find.text('1 ticket loaded · more available'), findsOneWidget);

        // Tapping active 'Open' stat toggles back to 'All'; tapping 'Urgent & High' selects 'Urgent'.
        await tester.tap(find.text('Open Issues').first);
        await tester.tap(find.text('Urgent & High').first);
        expect(statusSelections, ['All', 'Urgent']);

        // Search clear button clears controller.
        await tester.tap(find.byTooltip('Clear search'));
        expect(searchController.text, isEmpty);

        // Invalid filter defaults coerce cleanly to All Active / All Categories and switch via dropdown.
        await tester.tap(find.text('All Active'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('In Progress (2)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('All Categories'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Plumbing').last);
        await tester.pumpAndSettle();

        expect(statusSelections.last, 'In Progress');
        expect(categorySelections, ['Plumbing']);

        final resetBtn = find.widgetWithText(TextButton, 'Reset filters');
        expect(tester.getSize(resetBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(resetBtn);
        expect(resetCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AdminTicketsHeader and AdminTicketsEmptyState cover sort selection, refresh >=48dp, and empty/filtered variants',
      (tester) async {
        String? selectedSort;
        var refreshes = 0;
        var resets = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: Column(
                children: [
                  AdminTicketsHeader(
                    sortBy: 'newest',
                    onSortChanged: (s) => selectedSort = s,
                    onRefresh: () => refreshes++,
                  ),
                  AdminTicketsEmptyState(
                    hasFilters: false,
                    onResetFilters: () => resets++,
                  ),
                  AdminTicketsEmptyState(
                    hasFilters: true,
                    onResetFilters: () => resets++,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('All caught up!'), findsOneWidget);
        expect(find.text('No matching tickets'), findsOneWidget);

        final refreshBtn = find.bySemanticsLabel('Refresh tickets');
        expect(tester.getSize(refreshBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(refreshBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(refreshBtn);
        expect(refreshes, 1);

        await tester.tap(find.byTooltip('Sort tickets'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Priority: High to Low'));
        await tester.pumpAndSettle();
        expect(selectedSort, 'priority');

        final resetAllBtn = find.widgetWithText(
          ElevatedButton,
          'Reset All Filters',
        );
        expect(tester.getSize(resetAllBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(resetAllBtn);
        expect(resets, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
