import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'admin dashboard shares one stale notice and refreshes every read',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final reads = <String, int>{};
      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        final read = '$table:${request.method}';
        reads.update(read, (count) => count + 1, ifAbsent: () => 1);
        Object body;
        if (request.method == 'HEAD') {
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/${table == 'outpasses' ? 2 : 7}',
            },
            request: request,
          );
        }
        switch (table) {
          case 'profiles':
            body = {'name': 'Admin'};
          case 'occupancy_summary':
            body = {'occupied_beds': 7};
          case 'current_month_rent_summary':
            body = {'collected_amount': 750, 'pending_amount': 250};
          case 'today_diner_summary':
            body = {'total_residents': 7, 'opted_out': 5};
          case 'notifications':
            body = <Object>[];
          default:
            throw StateError('Unexpected dashboard read: ${request.url}');
        }
        return http.Response(
          jsonEncode(body),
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

      Future<void> waitForRefresh() async {
        final stopwatch = Stopwatch()..start();
        while (stopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 100));
          final group = tester.widget<GroupedLoadStateBanner>(
            find.byType(GroupedLoadStateBanner),
          );
          if (group.states.every(
            (state) => state.hasLoaded && !state.isLoading && !state.isStale,
          )) {
            await tester.pump();
            return;
          }
        }
        fail('The dashboard did not finish its successful refresh.');
      }

      try {
        await tester.pumpWidget(
          const MaterialApp(home: AdminDashboardScreen()),
        );
        await waitForRefresh();
        await tester.pump(const Duration(seconds: 1));
        for (final title in ['Occupancy', 'Collected', 'Outpasses', 'Diners']) {
          expect(find.text(title), findsOneWidget);
        }
        expect(find.textContaining('Last updated'), findsNothing);

        await tester.pump(const Duration(minutes: 5, seconds: 1));
        expect(find.textContaining('Last updated'), findsOneWidget);
        expect(find.text('Refresh'), findsOneWidget);
        for (final title in ['Occupancy', 'Collected', 'Outpasses', 'Diners']) {
          expect(find.text(title), findsOneWidget);
        }

        final readsBeforeRefresh = Map<String, int>.from(reads);
        await tester.tap(find.text('Refresh'));
        await waitForRefresh();
        expect(find.textContaining('Last updated'), findsNothing);
        expect(readsBeforeRefresh.keys, unorderedEquals(reads.keys));
        for (final entry in readsBeforeRefresh.entries) {
          expect(reads[entry.key], greaterThan(entry.value));
        }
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
