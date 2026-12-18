import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/outpass_active_pass_view.dart';
import 'package:hostel_admin/features/outpass/outpass_help_sheet.dart';
import 'package:hostel_admin/features/outpass/outpass_segmented_control.dart';
import 'package:hostel_admin/features/outpass/outpass_ticket_preview.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(TimeService.resetForTesting);

  group('OutpassNoActivePassCard & OutpassActivePassView', () {
    testWidgets(
      'OutpassNoActivePassCard hides request button for admin and invokes callback for student',
      (tester) async {
        var requested = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    OutpassNoActivePassCard(
                      profile: const {'name': '   ', 'room_no': ''},
                      isAdmin: false,
                      onRequestNew: () => requested++,
                    ),
                    OutpassNoActivePassCard(
                      profile: null,
                      isAdmin: true,
                      onRequestNew: () => requested++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Hi Resident, you are currently inside'),
          findsOneWidget,
        );
        expect(
          find.text(
            'No students currently have active or approved gate passes.',
          ),
          findsOneWidget,
        );
        expect(find.text('Request New Outpass'), findsOneWidget);

        await tester.tap(find.text('Request New Outpass'));
        expect(requested, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'OutpassActivePassView handles upcoming, active, overdue, missing-time approved, and blocked pending states',
      (tester) async {
        // 10:00 IST -> 04:30 UTC
        var fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
        TimeService.configureForTesting(clock: () => fakeUtc);

        String? copiedToken;
        String? withdrawnId;
        var helpOpened = 0;

        Widget buildPass(
          Map<String, dynamic> pass, {
          bool actionsBlocked = false,
        }) => MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OutpassActivePassView(
                activePass: pass,
                profile: const {
                  'name': '  Ananya   Rao ',
                  'room_no': '204',
                  'bed_no': 'b',
                },
                actionsBlocked: actionsBlocked,
                onCopyToken: (t) => copiedToken = t,
                onWithdraw: (id) => withdrawnId = id,
                onShowHelp: () => helpOpened++,
              ),
            ),
          ),
        );

        // 1) Approved upcoming (departs in 2h 30m)
        await tester.pumpWidget(
          buildPass(const {
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'City Mall',
            'purpose': 'Errands',
            'leave_type': 'Day Out',
            'departure_time': '2026-10-12T07:00:00Z',
            'return_time': '2026-10-12T15:30:00Z',
          }),
        );
        await tester.pumpAndSettle();
        expect(find.text('APPROVED • UPCOMING'), findsOneWidget);
        expect(find.text('Departs in 2h 30m'), findsOneWidget);
        expect(find.text('Ananya Rao'), findsOneWidget);
        expect(find.text('Room 204 • Bed 2 • Resident'), findsOneWidget);

        await tester.ensureVisible(find.text('Copy Token'));
        await tester.tap(find.text('Copy Token'));
        expect(copiedToken, '#OUT-ABCDEF12');

        await tester.ensureVisible(find.text('Hostel Helpline'));
        await tester.tap(find.text('Hostel Helpline'));
        expect(helpOpened, 1);

        // 2) Approved active outside (within final 1h warning window)
        fakeUtc = DateTime.utc(2026, 10, 12, 14, 45);
        await tester.pumpWidget(
          buildPass(const {
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'City Mall',
            'leave_type': 'Day Out',
            'departure_time': '2026-10-12T07:00:00Z',
            'return_time': '2026-10-12T15:30:00Z',
          }),
        );
        await tester.pumpAndSettle();
        expect(find.text('ACTIVE • OUTSIDE'), findsOneWidget);
        expect(find.text('Curfew in 45m'), findsOneWidget);

        // 3) Approved overdue
        fakeUtc = DateTime.utc(2026, 10, 12, 16, 45);
        await tester.pumpWidget(
          buildPass(const {
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'City Mall',
            'leave_type': 'Day Out',
            'departure_time': '2026-10-12T07:00:00Z',
            'return_time': '2026-10-12T15:30:00Z',
          }),
        );
        await tester.pumpAndSettle();
        expect(find.text('OVERDUE'), findsOneWidget);
        expect(find.text('Curfew Exceeded by 1h 15m'), findsOneWidget);

        // 4) Approved with missing timestamps falls back cleanly
        await tester.pumpWidget(
          buildPass(const {
            'id': 'abcdef123456',
            'status': 'approved',
            'destination': 'Campus',
          }),
        );
        await tester.pumpAndSettle();
        expect(find.text('APPROVED'), findsOneWidget);
        expect(find.text('Gate Pass Approved'), findsOneWidget);

        // 5) Pending: blocked disables withdraw, unblocked fires onWithdraw & urgent help
        await tester.pumpWidget(
          buildPass(const {
            'id': 'pass-pending-9',
            'status': 'pending',
            'destination': 'Home',
          }, actionsBlocked: true),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Cancel & Withdraw Request'));
        await tester.tap(find.text('Cancel & Withdraw Request'));
        expect(withdrawnId, isNull);

        await tester.pumpWidget(
          buildPass(const {
            'id': 'pass-pending-9',
            'status': 'pending',
            'destination': 'Home',
          }, actionsBlocked: false),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Cancel & Withdraw Request'));
        await tester.tap(find.text('Cancel & Withdraw Request'));
        expect(withdrawnId, 'pass-pending-9');

        await tester.ensureVisible(
          find.text('Need Urgent Approval? Contact Warden'),
        );
        await tester.tap(find.text('Need Urgent Approval? Contact Warden'));
        expect(helpOpened, 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OutpassHelpSheet, OutpassSegmentedControl, OutpassTicketPreview', () {
    testWidgets(
      'showOutpassHelpSheet renders narrow dark layout and copies both helpline numbers',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final copied = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copied.add((call.arguments as Map)['text'] as String);
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        final sheetFuture = showOutpassHelpSheet(rootContext);
        await tester.pumpAndSettle();

        final semantics = tester.ensureSemantics();
        try {
          await tester.ensureVisible(find.text('+91 94422 10001'));
          await tester.tap(find.text('+91 94422 10001'));
          await tester.pump();
          expect(find.text('Copied +91 94422 10001'), findsOneWidget);
          // Feedback renders inline inside the sheet with liveRegion semantics (not behind a SnackBar).
          expect(find.byType(SnackBar), findsNothing);
          final feedbackNode = tester
              .getSemantics(find.text('Copied +91 94422 10001'))
              .getSemanticsData();
          expect(feedbackNode.flagsCollection.isLiveRegion, isTrue);

          await tester.ensureVisible(find.text('+91 94422 10002'));
          await tester.tap(find.text('+91 94422 10002'));
          await tester.pump();
          expect(find.text('Copied +91 94422 10002'), findsOneWidget);
          expect(copied, ['+91 94422 10001', '+91 94422 10002']);

          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
          await sheetFuture;
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'OutpassSegmentedControl supports admin 2-tab and student 3-tab selection & badges',
      (tester) async {
        final selectedTabs = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Column(
                children: [
                  OutpassSegmentedControl(
                    selectedTab: 2,
                    isAdmin: true,
                    activeCount: 4,
                    pastCount: 7,
                    onTabSelected: selectedTabs.add,
                  ),
                  OutpassSegmentedControl(
                    selectedTab: 0,
                    isAdmin: false,
                    activeCount: 1,
                    pastCount: 2,
                    onTabSelected: selectedTabs.add,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Admin control omits New Request (1 only from student control) & aligns Past History at end.
        expect(find.text('New Request'), findsOneWidget);
        expect(find.text('4'), findsOneWidget);
        expect(find.text('7'), findsOneWidget);

        // Tapping already-selected tab in admin control must NOT emit callback.
        await tester.tap(find.text('Past History').first);
        expect(selectedTabs, isEmpty);

        // Tapping inactive tabs invokes exact tab indices.
        await tester.tap(find.text('Active Pass').first);
        await tester.tap(find.text('New Request'));
        expect(selectedTabs, [0, 1]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'OutpassActiveBlockedCard and OutpassLiveTicketPreview render approved/loading/live draft states',
      (tester) async {
        final destinationController = TextEditingController(text: '   ');
        addTearDown(destinationController.dispose);
        var viewedActive = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    OutpassActiveBlockedCard(
                      activePass: const {
                        'id': 'approved-99',
                        'status': 'approved',
                        'destination': 'Central Station',
                        'leave_type': 'Weekend',
                      },
                      isLoading: false,
                      enabled: true,
                      onViewActivePass: () => viewedActive++,
                    ),
                    OutpassActiveBlockedCard(
                      activePass: const {
                        'id': 'pending-99',
                        'status': 'pending',
                        'destination': 'Library',
                      },
                      isLoading: true,
                      enabled: true,
                      onWithdraw: (_) {},
                    ),
                    OutpassLiveTicketPreview(
                      destinationListenable: destinationController,
                      leaveType: 'Night Out',
                      studentName: 'Asha',
                      roomNo: '204',
                      depDateStr: 'Mon, 12 Oct',
                      depTimeStr: '6:30 PM',
                      retDateStr: 'Tue, 13 Oct',
                      retTimeStr: '8:00 AM',
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Active Pass in Progress'), findsOneWidget);
        expect(find.text('Approved'), findsOneWidget);
        expect(find.text('Your Destination'), findsOneWidget);
        expect(find.text('NIGHT OUT'), findsOneWidget);

        await tester.tap(find.text('View Active Gate Pass').first);
        expect(viewedActive, 1);

        final withdrawButton = tester.widget<TextButton>(
          find.ancestor(
            of: find.text('Cancel & Withdraw Request'),
            matching: find.byType(TextButton),
          ),
        );
        expect(withdrawButton.onPressed, isNull);

        destinationController.text = '  Anna Nagar  ';
        await tester.pump();
        expect(find.text('Anna Nagar'), findsOneWidget);
        expect(find.text('Your Destination'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
