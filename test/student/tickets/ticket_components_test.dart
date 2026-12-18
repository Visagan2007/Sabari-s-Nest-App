import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/state/load_state.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/tickets/active_tickets_tab.dart';
import 'package:hostel_admin/student/tickets/raise_ticket_form.dart';
import 'package:hostel_admin/student/tickets/ticket_card.dart';
import 'package:hostel_admin/student/tickets/ticket_styles.dart';
import 'package:hostel_admin/student/tickets/tickets_segmented_control.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(TimeService.resetForTesting);

  group('ticket_styles', () {
    test('matchPresetCategory, formatTicketDisplayId, and formatTicketTimeAgo handle edge cases', () {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 15, 6, 30), // 12:00 IST
      );

      final categories = [
        {'id': 'c1', 'name': 'Electrical'},
        {'id': 'c2', 'name': 'Wi-Fi'},
        {'id': 'c3', 'name': 'Doors & Locks'},
      ];

      expect(matchPresetCategory(ticketPresets.first, categories)?['id'], 'c1');
      expect(
        matchPresetCategory(
          const TicketPreset(
            label: 'Net',
            emoji: '📶',
            title: 'Net',
            categoryKeyword: 'wifi',
            priority: 'High',
            defaultDesc: '',
          ),
          categories,
        )?['id'],
        'c2',
      );
      expect(matchPresetCategory(ticketPresets[2], categories), isNull);

      expect(formatTicketDisplayId({'display_id': ' TKT-9 '}), 'TKT-9');
      expect(formatTicketDisplayId({'id': 'abcd1234'}), 'TKT-ABCD12');
      expect(formatTicketDisplayId({'id': '   '}), 'TKT-0000');

      expect(formatTicketTimeAgo(null), 'Time unavailable');
      expect(formatTicketTimeAgo('2026-10-15T07:00:00Z'), 'Just now');
      expect(formatTicketTimeAgo('2026-10-15T06:29:30Z'), 'Just now');
      expect(formatTicketTimeAgo('2026-10-15T06:15:00Z'), '15m ago');
      expect(formatTicketTimeAgo('2026-10-15T04:30:00Z'), '2h ago');
      expect(formatTicketTimeAgo('2026-10-14T06:30:00Z'), 'Yesterday');
      expect(formatTicketTimeAgo('2026-10-12T06:30:00Z'), '3d ago');
    });

    test('category icons/colors and status/priority colors resolve cleanly across light & dark', () {
      for (final palette in [AppPalette.light, AppPalette.dark]) {
        for (final name in [
          'Electrical',
          'Plumbing',
          'Wi-Fi',
          'Cleaning',
          'Furniture',
          'Food',
          'Doors & Locks',
          'Room Shift',
          'Other',
        ]) {
          expect(ticketCategoryIcon(name), isA<IconData>());
          expect(ticketCategoryColor(palette, name), isA<Color>());
        }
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
          expect(ticketStatusColor(palette, status), isA<Color>());
        }
        for (final priority in ['Urgent', 'High', 'Medium', 'Low']) {
          expect(ticketPriorityColor(palette, priority), isA<Color>());
        }
      }
    });
  });

  group('TicketsSegmentedControl & TicketCard', () {
    testWidgets(
      'TicketsSegmentedControl skips no-op tap and fires onTabSelected for inactive tab',
      (tester) async {
        final selected = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Column(
                children: [
                  TicketsSegmentedControl(
                    selectedTab: 0,
                    activeCount: 0,
                    onTabSelected: selected.add,
                  ),
                  TicketsSegmentedControl(
                    selectedTab: 0,
                    activeCount: 3,
                    onTabSelected: selected.add,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('3'), findsOneWidget);
        await tester.tap(find.text('Active Complaints').first);
        expect(selected, isEmpty);

        await tester.tap(find.text('Raise Ticket').last);
        expect(selected, [1]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TicketCard & TicketProgressPipeline handle cancelling/uncertain locks, Rejected/On Hold/Resolved, and compact width',
      (tester) async {
        tester.view.physicalSize = const Size(240, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var detailOpens = 0;
        var cancelCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    TicketCard(
                      ticket: const {
                        'id': 't-1',
                        'status': 'Open',
                        'priority': 'Urgent',
                        'title': 'Sparking switch',
                        'description': 'Near desk',
                        'location': 'Room 101',
                      },
                      canCancel: true,
                      isCancelling: true,
                      isUncertain: false,
                      onOpenDetail: () => detailOpens++,
                      onCancel: () => cancelCalls++,
                    ),
                    TicketCard(
                      ticket: const {
                        'id': 't-2',
                        'status': 'Open',
                        'priority': 'High',
                        'title': 'Fan wobble',
                      },
                      canCancel: true,
                      isCancelling: false,
                      isUncertain: true,
                      onOpenDetail: () => detailOpens++,
                      onCancel: () => cancelCalls++,
                    ),
                    const TicketProgressPipeline(status: 'On Hold'),
                    const TicketProgressPipeline(status: 'Rejected'),
                    const TicketProgressPipeline(status: 'Resolved'),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cancelling…'), findsOneWidget);
        expect(find.text('Rejected'), findsOneWidget);
        expect(find.text('On Hold'), findsOneWidget);

        await tester.tap(find.text('Cancelling…'));
        await tester.tap(find.text('Cancel'));
        expect(cancelCalls, 0);

        await tester.tap(find.text('View Details').first);
        expect(detailOpens, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ActiveTicketsTab & RaiseTicketForm', () {
    testWidgets(
      'ActiveTicketsTab covers empty state, filtered reset, cached snapshot guard, and history error retry',
      (tester) async {
        final searchController = TextEditingController();
        final scrollController = ScrollController();
        final historyState = LoadStateController()
          ..fail(TimeoutException('offline'));
        addTearDown(searchController.dispose);
        addTearDown(scrollController.dispose);
        addTearDown(historyState.dispose);

        var filter = 'All';
        var raiseCount = 0;
        var toggleCount = 0;
        var historyRetries = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ActiveTicketsTab(
                activeTickets: const [],
                historyTickets: const [],
                showHistory: false,
                historyState: historyState,
                onToggleHistory: (_) => toggleCount++,
                onRetryHistory: () async => historyRetries++,
                activeFilter: filter,
                onFilterChanged: (f) => filter = f,
                searchController: searchController,
                searchQuery: '',
                scrollController: scrollController,
                hasCachedSnapshot: false,
                cancellingIds: const {},
                cancelledIds: const {},
                uncertainIds: const {},
                onOpenDetail: (_) {},
                onCancelTicket: (_, _, _) {},
                onRaiseTicket: () => raiseCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Raise a Maintenance Ticket'));
        expect(raiseCount, 1);

        // Filtered empty state resets search & activeFilter.
        searchController.text = 'nonexistent';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ActiveTicketsTab(
                activeTickets: const [
                  {
                    'id': 't-open',
                    'status': 'Open',
                    'priority': 'Low',
                    'title': 'Bulb dim',
                  },
                ],
                historyTickets: const [],
                showHistory: false,
                historyState: historyState,
                onToggleHistory: (_) => toggleCount++,
                onRetryHistory: () async => historyRetries++,
                activeFilter: 'In Progress',
                onFilterChanged: (f) => filter = f,
                searchController: searchController,
                searchQuery: 'nonexistent',
                scrollController: scrollController,
                hasCachedSnapshot: true,
                cancellingIds: const {},
                cancelledIds: const {},
                uncertainIds: const {},
                onOpenDetail: (_) {},
                onCancelTicket: (_, _, _) {},
                onRaiseTicket: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Reset Filters'));
        await tester.tap(find.text('Reset Filters'));
        expect(searchController.text, isEmpty);
        expect(filter, 'All');

        // Cached snapshot disables Cancel on Open tickets.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ActiveTicketsTab(
                activeTickets: const [
                  {
                    'id': 't-open',
                    'status': 'Open',
                    'priority': 'Low',
                    'title': 'Bulb dim',
                  },
                ],
                historyTickets: const [],
                showHistory: false,
                historyState: historyState,
                onToggleHistory: (_) => toggleCount++,
                onRetryHistory: () async => historyRetries++,
                activeFilter: 'All',
                onFilterChanged: (_) {},
                searchController: searchController,
                searchQuery: '',
                scrollController: scrollController,
                hasCachedSnapshot: true,
                cancellingIds: const {},
                cancelledIds: const {},
                uncertainIds: const {},
                onOpenDetail: (_) {},
                onCancelTicket: (_, _, _) {},
                onRaiseTicket: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Cancel'), findsNothing);

        // History mode surfaces error Retry and Back to Active.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ActiveTicketsTab(
                activeTickets: const [],
                historyTickets: const [],
                showHistory: true,
                historyState: historyState,
                onToggleHistory: (_) => toggleCount++,
                onRetryHistory: () async => historyRetries++,
                activeFilter: 'All',
                onFilterChanged: (_) {},
                searchController: searchController,
                searchQuery: '',
                scrollController: scrollController,
                hasCachedSnapshot: false,
                cancellingIds: const {},
                cancelledIds: const {},
                uncertainIds: const {},
                onOpenDetail: (_) {},
                onCancelTicket: (_, _, _) {},
                onRaiseTicket: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retry'));
        await tester.tap(find.text('Back to Active'));
        expect(historyRetries, 1);
        expect(toggleCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RaiseTicketForm renders Urgent warning, Other custom field, and disabled states during submission',
      (tester) async {
        final presetInfoKey = GlobalKey();
        final customLoc = TextEditingController();
        final titleCtrl = TextEditingController();
        final descCtrl = TextEditingController();
        addTearDown(customLoc.dispose);
        addTearDown(titleCtrl.dispose);
        addTearDown(descCtrl.dispose);

        var selectedCat = 'Electrical';
        var selectedLoc = 'Other';
        var selectedPriority = 'Urgent';
        var submitCalls = 0;

        Widget buildForm({bool isSubmitting = false, bool uncertain = false}) =>
            MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: Scaffold(
                body: RaiseTicketForm(
                  categories: const [
                    {'id': 'c1', 'name': 'Electrical'},
                    {'id': 'c2', 'name': 'Plumbing'},
                  ],
                  selectedCategoryName: selectedCat,
                  onSelectCategory: (name, _) => selectedCat = name,
                  selectedPresetIndex: 0,
                  onApplyPreset: (_, _) {},
                  presetInfoKey: presetInfoKey,
                  userRoom: '204',
                  selectedLocation: selectedLoc,
                  onSelectLocation: (loc) => selectedLoc = loc,
                  customLocationController: customLoc,
                  selectedPriority: selectedPriority,
                  onSelectPriority: (p) => selectedPriority = p,
                  titleController: titleCtrl,
                  descController: descCtrl,
                  isSubmitting: isSubmitting,
                  submissionUncertain: uncertain,
                  onSubmit: () => submitCalls++,
                ),
              ),
            );

        await tester.pumpWidget(buildForm());
        await tester.pumpAndSettle();

        expect(find.text('Room 204'), findsOneWidget);
        expect(find.textContaining('Specify location'), findsOneWidget);
        expect(
          find.textContaining('Urgent alerts are dispatched immediately'),
          findsOneWidget,
        );

        await tester.tap(find.text('Plumbing'));
        expect(selectedCat, 'Plumbing');

        await tester.ensureVisible(find.text('Submit Complaint Ticket'));
        await tester.tap(find.text('Submit Complaint Ticket'));
        expect(submitCalls, 1);

        // Disabled during submitting & uncertain states.
        await tester.pumpWidget(buildForm(isSubmitting: true));
        await tester.pump();
        expect(
          find.bySemanticsLabel('Submitting complaint ticket'),
          findsWidgets,
        );
        await tester.tap(
          find.bySemanticsLabel('Submitting complaint ticket').first,
          warnIfMissed: false,
        );

        await tester.pumpWidget(buildForm(uncertain: true));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Submit Complaint Ticket'));
        await tester.tap(find.text('Submit Complaint Ticket'));
        expect(submitCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ActiveTicketsTab trims whitespace-only ticket IDs for itemKey and disables cancel',
      (tester) async {
        final searchController = TextEditingController();
        final scrollController = ScrollController();
        final historyState = LoadStateController();
        addTearDown(searchController.dispose);
        addTearDown(scrollController.dispose);
        addTearDown(historyState.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: ActiveTicketsTab(
                activeTickets: const [
                  {
                    'id': '   ',
                    'display_id': 'TKT-BLANK-1',
                    'status': 'Open',
                    'priority': 'Low',
                    'title': 'First blank id',
                  },
                  {
                    'id': '   ',
                    'display_id': 'TKT-BLANK-2',
                    'status': 'Open',
                    'priority': 'Low',
                    'title': 'Second blank id',
                  },
                ],
                historyTickets: const [],
                showHistory: false,
                historyState: historyState,
                onToggleHistory: (_) {},
                onRetryHistory: () async {},
                activeFilter: 'All',
                onFilterChanged: (_) {},
                searchController: searchController,
                searchQuery: '',
                scrollController: scrollController,
                hasCachedSnapshot: false,
                cancellingIds: const {'   '},
                cancelledIds: const {},
                uncertainIds: const {},
                onOpenDetail: (_) {},
                onCancelTicket: (_, _, _) {},
                onRaiseTicket: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('First blank id'), findsOneWidget);
        expect(find.text('Second blank id'), findsOneWidget);
        expect(find.text('Cancel'), findsNothing);
        expect(find.text('Cancelling…'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
