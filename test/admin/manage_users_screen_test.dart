import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/manage_users_screen.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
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
    'manage users orders deterministically, disables null-id delete, reconciles deletes, and guards ambiguous failures',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final requests = <Uri>[];
      var deleted = false;
      var failDelete = true;
      final transport = MockClient((request) async {
        requests.add(request.url);
        if (request.url.path.endsWith('/rpc/delete_user_by_id')) {
          if (failDelete) {
            throw http.ClientException('network drop');
          }
          deleted = true;
          return http.Response(
            'null',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        final rows = [
          if (!deleted)
            {
              'id': 'res-1',
              'name': 'Asha',
              'phone': '9876543210',
              'guardian_phone': '9123456789',
              'role': 'student',
            },
          {
            'id': '',
            'name': 'Legacy Row',
            'phone': '9000000000',
            'guardian_phone': '9111111111',
            'role': 'student',
          },
          {
            'id': null,
            'name': 'Null Id Row',
            'phone': '9000000001',
            'guardian_phone': '9111111112',
            'role': 'student',
          },
        ];
        return http.Response(
          jsonEncode(rows),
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
      });

      final bus = AdminActionsBus.forTesting(
        subscribeTimeout: const Duration(milliseconds: 50),
      );
      try {
        await tester.pumpWidget(
          MaterialApp(home: ManageUsersScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        // Verify deterministic ordering and limit.
        final profileRead = requests.firstWhere(
          (u) => u.path.endsWith('/profiles'),
        );
        expect(
          profileRead.queryParameters['order'],
          'name.asc.nullslast,id.asc.nullslast',
        );
        expect(profileRead.queryParameters['limit'], '500');

        // Empty-id and null-id row delete buttons are disabled cleanly.
        final buttons = tester
            .widgetList<IconButton>(find.byType(IconButton))
            .toList();
        expect(buttons[0].onPressed, isNotNull);
        expect(buttons[1].onPressed, isNull);
        expect(buttons[2].onPressed, isNull);

        // Trigger ambiguous delete failure on Asha.
        await tester.tap(find.byTooltip('Delete Asha'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await waitForText(
          tester,
          'Could not confirm the result. Check your connection and refresh before trying again.',
        );
        await tester.pumpAndSettle();
        expect(find.text('Refresh residents'), findsOneWidget);

        // Delete button stays disabled while uncertain.
        final ashaDeleteButton = find.ancestor(
          of: find.byTooltip('Delete Asha'),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(ashaDeleteButton).onPressed, isNull);

        // Refresh clears uncertain guard and allows real delete + reconciliation.
        failDelete = false;
        await tester.tap(find.text('Refresh residents'));
        await tester.pumpAndSettle();
        final readsBeforeDelete = requests
            .where((u) => u.path.endsWith('/profiles'))
            .length;
        await tester.tap(find.byTooltip('Delete Asha'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await waitForText(tester, 'Asha deleted successfully.');
        await tester.pump(const Duration(milliseconds: 100));

        // Post-delete _fetchUsers() reconciliation executed.
        final readsAfterDelete = requests
            .where((u) => u.path.endsWith('/profiles'))
            .length;
        expect(readsAfterDelete, greaterThan(readsBeforeDelete));
        expect(find.text('Asha'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await bus.dispose();
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );
}
