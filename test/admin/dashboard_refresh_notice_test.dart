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
          case 'rent_ledger':
            body = [
              {'amount_due': 1000, 'amount_paid': 750, 'status': 'partial'},
            ];
          case 'mess_opt_ins':
            body = [
              {'resident_id': 'resident-1'},
              {'resident_id': 'resident-2'},
            ];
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
        for (var attempt = 0; attempt < 50; attempt++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          final group = tester.widget<GroupedLoadStateBanner>(
            find.byType(GroupedLoadStateBanner),
          );
          if (group.states.every(
            (state) => state.hasLoaded && !state.isLoading && !state.isStale,
          )) {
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
