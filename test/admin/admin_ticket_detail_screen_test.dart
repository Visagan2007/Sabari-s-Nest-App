import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_ticket_detail_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  Future<void> waitForText(WidgetTester tester, String text) async {
    final stopwatch = Stopwatch()..start();
    while (find.text(text).evaluate().isEmpty) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(find.text(text), findsWidgets);
  }

  testWidgets(
    'ticket detail renders location, Call button, Room not assigned, sends optimistic filter, and avoids overlapping offline snack',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final patches = <Uri>[];
      final activities = <Map<String, dynamic>>[];
      var failPatch = true;
      var currentStatus = 'open';

      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'PATCH' && table == 'tickets') {
          patches.add(request.url);
          if (failPatch) throw http.ClientException('offline');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          currentStatus = body['status']?.toString() ?? currentStatus;
          return http.Response(
            jsonEncode({'id': 't-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.method == 'POST' && table == 'ticket_activity') {
          activities.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({'id': 'act-1'}),
            201,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (table == 'ticket_activity' || table == 'ticket_comments') {
          return http.Response(
            jsonEncode(<Object>[]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 't-1',
            'student_id': 'stu-1',
            'display_id': 'TKT-1001',
            'title': 'Broken latch',
            'description': 'Main corridor door latch needs fixing.',
            'location': 'Corridor Wing B',
            'status': currentStatus,
            'priority': 'High',
            'created_at': '2026-10-20T05:00:00Z',
            'categories': {'name': 'Doors & Locks'},
            'profiles': {'name': 'Kavya', 'room_no': '', 'phone': '9876543210'},
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      });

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
            'user': {'id': 'admin-1'},
          }),
        );
      });

      try {
        await tester.pumpWidget(
          const MaterialApp(home: AdminTicketDetailScreen(ticketId: 't-1')),
        );
        await waitForText(tester, 'Broken latch');
        await tester.pumpAndSettle();

        expect(find.text('Corridor Wing B'), findsOneWidget);
        expect(find.text('Room not assigned'), findsOneWidget);
        expect(find.text('Room ?'), findsNothing);
        expect(find.byTooltip('Call Kavya'), findsOneWidget);

        // Selecting canonical equivalent 'Open' when DB has 'open' is a no-op.
        await tester.ensureVisible(find.text('Open'));
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open').last);
        await tester.pumpAndSettle();
        expect(patches, isEmpty);

        // Updating status to 'In Progress' sends optimistic eq filter on raw old value.
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('In Progress').last);
        await waitForText(tester, 'Refresh ticket');
        await tester.pumpAndSettle();
        expect(patches, hasLength(1));
        expect(patches.single.queryParameters['status'], 'eq.open');

        // Persistent banner appears without duplicate overlapping SnackBar.
        expect(find.byType(SnackBar), findsNothing);

        // Refresh clears ambiguity, then updating succeeds cleanly.
        failPatch = false;
        await tester.tap(find.text('Refresh ticket'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Open'));
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('In Progress').last);
        await waitForText(tester, 'Ticket updated successfully.');
        expect(activities, hasLength(1));
        expect(activities.single['new_value'], 'In Progress');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );
}
