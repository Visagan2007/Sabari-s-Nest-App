import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/student/student_ticket_detail_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  Future<MockClient> initializeSupabase(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond, {
    String accessToken = 'opaque-token-1',
  }) async {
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
          'access_token': accessToken,
          'refresh_token': 'refresh-1',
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

  Future<void> waitForFinder(WidgetTester tester, Finder finder) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isEmpty) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, findsOneWidget);
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets(
    'token refresh for same owner preserves screen instead of Access denied',
    (tester) async {
      final transport = await initializeSupabase(tester, (request) async {
        if (request.url.path.endsWith('/auth/v1/token')) {
          return jsonResponse(request, {
            'access_token': 'opaque-token-2',
            'refresh_token': 'refresh-2',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {'id': userId},
          });
        }
        if (request.url.path.endsWith('/ticket_activity') ||
            request.url.path.endsWith('/ticket_comments')) {
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, {
          'id': 'ticket-1',
          'display_id': 'TKT-101',
          'title': 'Broken fan',
          'status': 'Open',
          'priority': 'Medium',
          'location': 'Room 101',
          'description': 'Fan stopped working',
          'categories': {'name': 'Electrical'},
        });
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentTicketDetailScreen(ticketId: 'ticket-1'),
          ),
        );
        await waitForFinder(tester, find.text('TKT-101'));

        await tester.runAsync(() async {
          await Supabase.instance.client.auth.refreshSession();
        });
        await tester.pumpAndSettle();

        expect(find.text('Access denied'), findsNothing);
        expect(find.text('Broken fan'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'requires confirmation dialog before closing Open ticket and enforces Open-only guard',
    (tester) async {
      var patchCalls = 0;
      var ticketStatus = 'Open';
      final transport = await initializeSupabase(tester, (request) async {
        if (request.method == 'PATCH') {
          patchCalls++;
          ticketStatus = 'Closed';
          return jsonResponse(request, {'id': 'ticket-1'});
        }
        if (request.method == 'POST') return jsonResponse(request, <Object>[]);
        if (request.url.path.endsWith('/ticket_activity') ||
            request.url.path.endsWith('/ticket_comments')) {
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, {
          'id': 'ticket-1',
          'display_id': 'TKT-102',
          'title': 'Leaking tap',
          'status': ticketStatus,
          'priority': 'Urgent',
          'location': 'Washroom',
          'description': 'Tap dripping continuously',
          'categories': {'name': 'Plumbing'},
        });
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) =>
                    const StudentTicketDetailScreen(ticketId: 'ticket-1'),
              ),
            ),
          ),
        );
        await waitForFinder(tester, find.text('TKT-102'));

        final cancelBtn = find.ancestor(
          of: find.text('Cancel Ticket'),
          matching: find.byType(TextButton),
        );
        expect(tester.getSize(cancelBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(cancelBtn).height, greaterThanOrEqualTo(48));

        await tester.ensureVisible(find.text('Cancel Ticket'));
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pumpAndSettle();

        // Confirmation dialog appears; tapping Keep Ticket cancels nothing.
        expect(find.text('Cancel Ticket?'), findsOneWidget);
        await tester.tap(find.text('Keep Ticket'));
        await tester.pumpAndSettle();
        expect(patchCalls, 0);

        // Confirming Yes, Cancel sends the single PATCH.
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await tester.pumpAndSettle();
        expect(patchCalls, 1);

        // Non-Open ticket hides Cancel Ticket completely.
        ticketStatus = 'In Progress';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: const StudentTicketDetailScreen(ticketId: 'ticket-2'),
          ),
        );
        await waitForFinder(tester, find.text('In Progress'));
        expect(find.text('Cancel Ticket'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'supports RefreshIndicator, empty-string fallbacks, created_at display, liveRegion semantics, and narrow 2.0x layout',
    (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var title = '';
      final transport = await initializeSupabase(tester, (request) async {
        if (request.method == 'PATCH') {
          throw TimeoutException('network timeout');
        }
        if (request.url.path.endsWith('/ticket_activity') ||
            request.url.path.endsWith('/ticket_comments')) {
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, {
          'id': 'ticket-3',
          'display_id': '   ',
          'title': title,
          'status': 'Open',
          'priority': 'Urgent',
          'location': '',
          'description': '   ',
          'created_at': '2026-10-15T10:00:00Z',
          'categories': {'name': ''},
        });
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(bottom: 24),
                textScaler: const TextScaler.linear(2.0),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const StudentTicketDetailScreen(ticketId: 'ticket-3'),
          ),
        );
        await waitForFinder(tester, find.text('TKT-TICKET'));

        // Empty strings fall back cleanly.
        expect(find.text('Maintenance Request'), findsOneWidget);
        expect(find.text('Other'), findsOneWidget);
        expect(find.text('Hostel'), findsOneWidget);
        expect(
          find.text('No additional description provided.'),
          findsOneWidget,
        );
        // 2026-10-15T10:00:00Z -> 15:30 IST -> 15 Oct 2026, 3:30 PM.
        expect(find.textContaining('15 Oct 2026'), findsOneWidget);
        expect(find.byType(RefreshIndicator), findsOneWidget);

        // RefreshIndicator pulls new title.
        title = 'Updated Fan Issue';
        final scrollable = find.descendant(
          of: find.byType(RefreshIndicator),
          matching: find.byType(SingleChildScrollView),
        );
        await tester.fling(scrollable.first, const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await waitForFinder(tester, find.text('Updated Fan Issue'));
        await tester.pumpAndSettle();
        expect(find.text('Updated Fan Issue'), findsOneWidget);

        // Trigger uncertain cancellation and verify liveRegion semantics.
        await tester.ensureVisible(find.text('Cancel Ticket'));
        await tester.tap(find.text('Cancel Ticket'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Yes, Cancel'));
        await waitForFinder(tester, find.text('Refresh ticket'));

        final uncertainNode = tester.getSemantics(
          find.textContaining('Could not confirm cancellation.'),
        );
        expect(uncertainNode.flagsCollection.isLiveRegion, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await closeSupabase(tester, transport);
      }
    },
  );
}
