import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_tickets_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('a late next page cannot overwrite a new search', (tester) async {
    final pageGate = Completer<void>();
    var nextPageStarted = false;
    var searchStarted = false;
    Map<String, dynamic> ticket(int id, {String? title}) => {
      'id': '00000000-0000-4000-8000-${id.toString().padLeft(12, '0')}',
      'title': title ?? 'Original ticket $id',
      'status': 'Open',
      'priority': 'Medium',
      'created_at': '2026-10-27T12:00:00Z',
    };
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient((request) async {
      if (request.method == 'HEAD') {
        return http.Response(
          '',
          200,
          headers: {'content-range': '0-0/200'},
          request: request,
        );
      }
      final logic = request.url.queryParameters['or'] ?? '';
      List<Map<String, dynamic>> data;
      if (logic.contains('created_at.eq.')) {
        nextPageStarted = true;
        await pageGate.future;
        data = [ticket(50, title: 'Obsolete next page')];
      } else if (logic.contains('new search')) {
        searchStarted = true;
        data = [ticket(500, title: 'New search result')];
      } else {
        data = List.generate(41, (i) => ticket(100 - i));
      }
      return http.Response(
        jsonEncode(data),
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
    });
    Future<void> waitFor(bool Function() predicate) async {
      final stopwatch = Stopwatch()..start();
      while (!predicate()) {
        if (stopwatch.elapsed > const Duration(seconds: 6)) break;
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      expect(predicate(), isTrue);
    }

    try {
      await tester.pumpWidget(const MaterialApp(home: AdminTicketsScreen()));
      await waitFor(
        () => find.text('Original ticket 100').evaluate().isNotEmpty,
      );
      // The global counts remain 200 even though only 40 rows are loaded.
      expect(find.text('200'), findsNWidgets(3));
      final scroll = find.byType(CustomScrollView);
      await tester.scrollUntilVisible(
        find.text('Load more tickets'),
        1600,
        scrollable: find
            .descendant(of: scroll, matching: find.byType(Scrollable))
            .first,
      );
      await tester.tap(find.text('Load more tickets'));
      await waitFor(() => nextPageStarted);
      // Search stays pinned and can be changed during an in-flight page read.
      await tester.enterText(find.byType(TextField), 'new search');
      await tester.pump(const Duration(milliseconds: 350));
      await waitFor(() => searchStarted);
      pageGate.complete();
      await waitFor(() => find.text('1 ticket loaded').evaluate().isNotEmpty);
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('New search result'), findsOneWidget);
      expect(find.text('Obsolete next page'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      if (!pageGate.isCompleted) pageGate.complete();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Supabase.instance.dispose();
        transport.close();
      });
    }
  });
}
