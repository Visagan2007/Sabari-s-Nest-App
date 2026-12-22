import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/student_tickets_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  const seededCategories = [
    {'id': '11111111-1111-4111-8111-111111111101', 'name': 'Cleaning'},
    {'id': '11111111-1111-4111-8111-111111111102', 'name': 'Doors & Locks'},
    {'id': '11111111-1111-4111-8111-111111111103', 'name': 'Electrical'},
    {'id': '11111111-1111-4111-8111-111111111104', 'name': 'Food'},
    {'id': '11111111-1111-4111-8111-111111111105', 'name': 'Furniture'},
    {'id': '11111111-1111-4111-8111-111111111106', 'name': 'Other'},
    {'id': '11111111-1111-4111-8111-111111111107', 'name': 'Plumbing'},
    {'id': '11111111-1111-4111-8111-111111111108', 'name': 'Wi-Fi'},
  ];

  Future<MockClient> initializeSupabase(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(respond);
    await tester.runAsync(() async {
      await Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'sb_publishable_test',
        httpClient: transport,
        postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
          detectSessionInUri: false,
        ),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled in test'),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
      );
      await Supabase.instance.client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'test-session-token',
          'token_type': 'bearer',
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

  http.Response jsonResponse(
    http.Request request,
    Object? body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  Future<void> waitForFinder(
    WidgetTester tester,
    Finder finder, {
    bool visible = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isNotEmpty != visible) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, visible ? findsOneWidget : findsNothing);
  }

  Future<void> pullToRefresh(WidgetTester tester) async {
    final scrollable = find.descendant(
      of: find.byType(RefreshIndicator),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.fling(scrollable.first, const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets(
    'aligns strictly to 8 canonical DB categories, fixes Wi-Fi preset matching, and submits real UUID category_id',
    (tester) async {
      Map<String, dynamic>? submittedPayload;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (request.method == 'POST' && path.endsWith('/tickets')) {
          submittedPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return jsonResponse(request, {'id': 'ticket-new'});
        }
        if (request.method == 'POST') return jsonResponse(request, <Object>[]);
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {'room_no': '101'});
        }
        if (path.endsWith('/categories')) {
          return jsonResponse(request, seededCategories);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentTicketsScreen(),
          ),
        );
        await waitForFinder(
          tester,
          find.text('All clear! No active complaints'),
        );

        await tester.tap(find.text('Raise Ticket'));
        await waitForFinder(tester, find.text('Wi-Fi'));
        await tester.pumpAndSettle();

        // Must NOT show legacy non-canonical duplicate aliases.
        expect(find.text('Internet/Wi-Fi'), findsNothing);
        expect(find.text('Housekeeping'), findsNothing);
        expect(find.text('Mess/Food'), findsNothing);
        expect(find.text('Doors/Locks'), findsNothing);

        // All 8 canonical names are shown cleanly. ('Other' also appears in Location.)
        for (final cat in seededCategories) {
          expect(
            find.text(cat['name']!),
            cat['name'] == 'Other' ? findsNWidgets(2) : findsOneWidget,
          );
        }

        // Selecting Wi-Fi Problem preset must match 'Wi-Fi' and submit its UUID.
        await tester.ensureVisible(find.text('Wi-Fi Problem'));
        await tester.tap(find.text('Wi-Fi Problem'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Submit Complaint Ticket'));
        await tester.tap(find.text('Submit Complaint Ticket'));
        await tester.pumpAndSettle();

        expect(submittedPayload, isNotNull);
        expect(
          submittedPayload!['category_id'],
          '11111111-1111-4111-8111-111111111108',
        );
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'revision counters prevent stale reads from clearing newer ambiguity, and cancelled tickets stay disabled/removed cleanly',
    (tester) async {
      final staleReadGate = Completer<void>();
      final staleCancelReadGate = Completer<void>();
      var ticketReadCount = 0;
      var holdFirstRefresh = false;
      var holdCancelRefresh = false;
      var serverCancelled = false;

      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (request.method == 'PATCH') {
          serverCancelled = true;
          return jsonResponse(request, {'id': 'ticket-1'});
        }
        if (request.method == 'POST' && path.endsWith('/tickets')) {
          throw TimeoutException('simulated network loss');
        }
        if (request.method == 'POST') return jsonResponse(request, <Object>[]);
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {'room_no': '101'});
        }
        if (path.endsWith('/categories')) {
          return jsonResponse(request, seededCategories);
        }
        if (path.endsWith('/tickets')) {
          ticketReadCount++;
          if (holdFirstRefresh && ticketReadCount == 2) {
            await staleReadGate.future;
          }
          if (holdCancelRefresh && ticketReadCount == 4) {
            await staleCancelReadGate.future;
            // Simulate a stale snapshot read that predates the PATCH.
            return jsonResponse(request, [
              {
                'id': 'ticket-1',
                'display_id': 'TKT-101',
                'title': 'Broken Chair',
                'description': 'Chair leg loose',
                'location': 'Room 101',
                'status': 'Open',
                'priority': 'Low',
                'created_at': '2026-10-15T10:00:00Z',
                'categories': {'id': 'cat-1', 'name': null},
              },
            ]);
          }
          if (serverCancelled) {
            return jsonResponse(request, <Object>[]);
          }
          return jsonResponse(request, [
            {
              'id': 'ticket-1',
              'display_id': 'TKT-101',
              'title': 'Broken Chair',
              'description': 'Chair leg loose',
              'location': 'Room 101',
              'status': 'Open',
              'priority': 'Low',
              'created_at': '2026-10-15T10:00:00Z',
              'categories': {'id': 'cat-1', 'name': null},
            },
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentTicketsScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Broken Chair'));

        // Null category name must render 'Maintenance', never '• null'.
        expect(find.textContaining('null'), findsNothing);
        expect(find.textContaining('Maintenance'), findsOneWidget);

        // Start a refresh and hold it while an uncertain submission occurs.
        holdFirstRefresh = true;
        await pullToRefresh(tester);
        await waitForFinder(tester, find.text('Raise Ticket'));
        await tester.tap(find.text('Raise Ticket'));
        await waitForFinder(tester, find.text('Submit Complaint Ticket'));
        await tester.enterText(find.byType(TextField).first, 'New Issue');
        await tester.enterText(find.byType(TextField).last, 'Details here');
        await tester.ensureVisible(find.text('Submit Complaint Ticket'));
        await tester.tap(find.text('Submit Complaint Ticket'));
        await waitForFinder(
          tester,
          find.textContaining('Could not confirm a ticket change.'),
        );

        // Now complete the older read that started BEFORE the ambiguity.
        staleReadGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        // Ambiguity banner MUST remain visible because the completed read was older!
        expect(
          find.textContaining('Could not confirm a ticket change.'),
          findsOneWidget,
        );

        // A brand-new refresh started AFTER the ambiguity clears it cleanly.
        await tester.tap(find.text('Refresh tickets'));
        await waitForFinder(
          tester,
          find.textContaining('Could not confirm a ticket change.'),
          visible: false,
        );

        // Switch back to Active Complaints, start a refresh that returns stale Open data,
        // and cancel 'Broken Chair' optimistically while that read is in flight.
        ScaffoldMessenger.of(tester.element(find.byType(StudentTicketsScreen)))
            .clearSnackBars();
        await tester.tap(find.text('Active Complaints'));
        await waitForFinder(tester, find.text('Broken Chair'));
        holdCancelRefresh = true;
        await pullToRefresh(tester);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.ensureVisible(find.text('Cancel'));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await waitForFinder(tester, find.text('Ticket cancelled.'));
        expect(find.text('Broken Chair'), findsNothing);

        staleCancelReadGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        // Cancelled ticket stays removed across stale read and post-cancel refresh.
        expect(find.text('Broken Chair'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!staleReadGate.isCompleted) staleReadGate.complete();
        if (!staleCancelReadGate.isCompleted) staleCancelReadGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'supports category/displayId search, On Hold pipeline, history access, separated card semantics, 48x48 icons, RTL slider & 2.0x text scale',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? categoriesLimit;
      String? activeTicketsLimit;
      String? historyTicketsLimit;
      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        final statusFilter = request.url.queryParameters['status'] ?? '';
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {'room_no': '101'});
        }
        if (path.endsWith('/categories')) {
          categoriesLimit = request.url.queryParameters['limit'];
          return jsonResponse(request, seededCategories);
        }
        if (path.endsWith('/tickets')) {
          if (statusFilter.contains('in.(')) {
            historyTicketsLimit = request.url.queryParameters['limit'];
            return jsonResponse(request, [
              {
                'id': 'hist-1',
                'display_id': 'TKT-050',
                'title': 'Old Resolved Leak',
                'description': 'Fixed earlier',
                'location': 'Washroom',
                'status': 'Closed',
                'priority': 'Low',
                'created_at': '2026-10-01T10:00:00Z',
                'categories': {'id': 'cat-plumb', 'name': 'Plumbing'},
              },
              {
                'id': 'hist-2',
                'display_id': 'TKT-051',
                'title': 'Duplicate Request',
                'description': 'Already filed',
                'location': 'Room 101',
                'status': 'Rejected',
                'priority': 'Low',
                'created_at': '2026-10-02T10:00:00Z',
                'categories': {'id': 'cat-other', 'name': 'Other'},
              },
            ]);
          }
          activeTicketsLimit = request.url.queryParameters['limit'];
          return jsonResponse(request, [
            {
              'id': 'abcd1234',
              'display_id': null,
              'title': 'Router Down',
              'description': 'No signal',
              'location': 'Room 101',
              'status': 'Open',
              'priority': 'Urgent',
              'created_at': '2026-10-15T10:00:00Z',
              'categories': {'id': 'cat-wifi', 'name': 'Wi-Fi'},
            },
            {
              'id': 'hold-1',
              'display_id': 'TKT-202',
              'title': 'Cupboard Hinge',
              'description': 'Waiting for carpenter',
              'location': 'Room 101',
              'status': 'On Hold',
              'priority': 'Medium',
              'created_at': '2026-10-15T09:00:00Z',
              'categories': {'id': 'cat-furn', 'name': 'Furniture'},
            },
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
            home: const StudentTicketsScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Router Down'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Segmented tabs expose single selected semantics with RTL alignment.
        final activeTabSem = find.semantics
            .byLabel(RegExp('Active Complaints'))
            .evaluate()
            .single
            .getSemanticsData();
        final raiseTabSem = find.semantics
            .byLabel(RegExp('Raise Ticket'))
            .evaluate()
            .single
            .getSemanticsData();
        expect(activeTabSem.flagsCollection.isSelected.toBoolOrNull(), isTrue);
        expect(raiseTabSem.flagsCollection.isSelected.toBoolOrNull(), isFalse);
        expect(
          tester.widget<AnimatedAlign>(find.byType(AnimatedAlign)).alignment,
          AlignmentDirectional.centerStart,
        );

        // Card outer action, Cancel, and View Details must have separate Semantics nodes.
        final cancelTextFinder = find.text('Cancel');
        final viewDetailsFinder = find.text('View Details');
        expect(cancelTextFinder, findsOneWidget);
        expect(viewDetailsFinder, findsOneWidget);
        final cancelNode = tester.getSemantics(cancelTextFinder);
        final viewDetailsNode = tester.getSemantics(viewDetailsFinder);
        expect(cancelNode.id, isNot(equals(viewDetailsNode.id)));
        expect(cancelNode.flagsCollection.isButton, isTrue);
        expect(viewDetailsNode.flagsCollection.isButton, isTrue);

        // Search by categories.name ('Wi-Fi') and fallback displayId ('TKT-ABCD12').
        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'Wi-Fi');
        await tester.pumpAndSettle();
        expect(find.text('Router Down'), findsOneWidget);
        expect(find.text('Cupboard Hinge'), findsNothing);

        // Clear search IconButton is >= 48x48 with tooltip.
        final clearBtn = find.byTooltip('Clear search');
        expect(clearBtn, findsOneWidget);
        expect(tester.getSize(clearBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(clearBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(clearBtn);
        await tester.pumpAndSettle();

        await tester.enterText(searchField, 'TKT-ABCD12');
        await tester.pumpAndSettle();
        expect(find.text('Router Down'), findsOneWidget);
        await tester.tap(clearBtn);
        await tester.pumpAndSettle();

        // Check On Hold filter chip & pipeline indicator.
        await tester.ensureVisible(find.text('On Hold (1)'));
        await tester.tap(find.text('On Hold (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Cupboard Hinge'), findsOneWidget);
        expect(find.text('Router Down'), findsNothing);
        expect(find.text('On Hold'), findsWidgets);

        await tester.ensureVisible(find.text('All (2)'));
        await tester.tap(find.text('All (2)'));
        await tester.pumpAndSettle();

        // Open Past History and verify Closed & Rejected tickets appear without Cancel.
        await tester.ensureVisible(find.textContaining('Past'));
        await tester.tap(find.textContaining('Past'));
        await waitForFinder(tester, find.text('Old Resolved Leak'));
        expect(activeTicketsLimit, '100');
        expect(historyTicketsLimit, '100');
        await tester.scrollUntilVisible(
          find.text('Duplicate Request'),
          200,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('Duplicate Request'), findsOneWidget);
        expect(find.text('Cancel'), findsNothing);

        // Switch to Raise Ticket and check RTL slider alignment + 48x48 info icon + scaled tooltip.
        await tester.tap(find.text('Raise Ticket'));
        await waitForFinder(tester, find.byTooltip('Quick preset info'));
        expect(categoriesLimit, '100');
        expect(
          tester.widget<AnimatedAlign>(find.byType(AnimatedAlign)).alignment,
          AlignmentDirectional.centerEnd,
        );
        final infoBtn = find.byTooltip('Quick preset info');
        expect(tester.getSize(infoBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(infoBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(infoBtn);
        await tester.pumpAndSettle();
        await tester.tap(infoBtn);
        await tester.pumpAndSettle();
        expect(find.text('Quick Presets'), findsOneWidget);
        final dismissBtn = find.byTooltip('Dismiss');
        expect(dismissBtn, findsOneWidget);
        expect(tester.getSize(dismissBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(dismissBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(dismissBtn);
        await tester.pumpAndSettle();
        expect(find.text('Quick Presets'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'binds _formRefresh in didChangeDependencies so connectivity restore refreshes form data',
    (tester) async {
      final changes = StreamController<List<ConnectivityResult>>.broadcast(
        sync: true,
      );
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: changes.stream,
      );
      var categoryReads = 0;
      final transport = await initializeSupabase(tester, (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {'room_no': '101'});
        }
        if (request.url.path.endsWith('/categories')) {
          categoryReads++;
          return jsonResponse(request, seededCategories);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: connectivity,
              child: const StudentTicketsScreen(),
            ),
          ),
        );
        await waitForFinder(
          tester,
          find.text('All clear! No active complaints'),
        );

        await tester.tap(find.text('Raise Ticket'));
        await waitForFinder(tester, find.text('Wi-Fi'));
        final readsAfterOpen = categoryReads;

        changes.add([ConnectivityResult.none]);
        await tester.pump();
        changes.add([ConnectivityResult.wifi]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(categoryReads, greaterThan(readsAfterOpen));
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
        connectivity.dispose();
        await changes.close();
      }
    },
  );

  testWidgets(
    'cancelTicket re-verifies currentUser post-PATCH before mutating local tickets',
    (tester) async {
      final patchGate = Completer<void>();
      var activityInsertCalls = 0;

      final transport = await initializeSupabase(tester, (request) async {
        final path = request.url.path;
        if (request.method == 'PATCH' && path.endsWith('/tickets')) {
          await patchGate.future;
          return jsonResponse(request, {'id': 'ticket-1'});
        }
        if (request.method == 'POST' && path.endsWith('/ticket_activity')) {
          activityInsertCalls++;
          return jsonResponse(request, <Object>[]);
        }
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, {'room_no': '101'});
        }
        if (path.endsWith('/categories')) {
          return jsonResponse(request, seededCategories);
        }
        if (path.endsWith('/tickets')) {
          return jsonResponse(request, [
            {
              'id': 'ticket-1',
              'display_id': 'TKT-101',
              'title': 'Broken Chair',
              'description': 'Chair leg loose',
              'location': 'Room 101',
              'status': 'Open',
              'priority': 'Low',
              'created_at': '2026-10-15T10:00:00Z',
              'categories': {'id': 'cat-1', 'name': 'Furniture'},
            },
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentTicketsScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Broken Chair'));

        await tester.ensureVisible(find.text('Cancel'));
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await tester.pump();

        // Sign out while PATCH is in flight.
        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        patchGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(activityInsertCalls, 0);
        expect(find.text('Ticket cancelled.'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        if (!patchGate.isCompleted) patchGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );
}
