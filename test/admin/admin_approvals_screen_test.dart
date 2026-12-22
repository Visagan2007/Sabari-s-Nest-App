import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_approvals_screen.dart';
import 'package:hostel_admin/admin/approvals/applicant_card.dart';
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
    'approvals screen filters both tab counts, tracks uncertain failure, and reconciles on refresh',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semantics = tester.ensureSemantics();

      var failApprove = true;
      var approveCalls = 0;
      var profileGetCount = 0;
      var residentApproved = false;
      final transport = MockClient((request) async {
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/profiles')) {
          approveCalls++;
          if (failApprove) {
            throw http.ClientException('network drop');
          }
          residentApproved = true;
          return http.Response(
            jsonEncode({'id': 'u-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.path.endsWith('/profiles')) {
          profileGetCount++;
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'u-1',
              'name': 'Asha',
              'phone': '9876543210',
              'role': 'student',
              'institution': 'Engineering College',
              'guardian_name': 'Meera',
              'guardian_phone': '9123456789',
              'is_approved': residentApproved,
              'created_at': '2026-10-20T05:00:00Z',
            },
            {
              'id': 'u-2',
              'name': 'Bala',
              'phone': '9876500000',
              'role': 'professional',
              'institution': 'Tech Corp',
              'is_approved': false,
              'created_at': '2026-10-19T05:00:00Z',
            },
            {
              'id': 'u-3',
              'name': 'Charu',
              'phone': '9999988888',
              'role': 'student',
              'is_approved': true,
              'created_at': '2026-10-18T05:00:00Z',
            },
          ]),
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
          MaterialApp(home: AdminApprovalsScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        // Distinct semantic labels & >=48dp Call buttons.
        final applicantCall = find.bySemanticsLabel(
          'Call applicant Asha at 9876543210',
        );
        final guardianCall = find.bySemanticsLabel(
          'Call guardian Meera at 9123456789',
        );
        expect(applicantCall, findsOneWidget);
        expect(guardianCall, findsOneWidget);
        expect(tester.getSize(applicantCall).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(guardianCall).height, greaterThanOrEqualTo(48));

        // Initial tab counts: 2 pending, 1 verified.
        expect(find.text('2'), findsOneWidget);
        expect(find.text('(1)'), findsOneWidget);

        // Search filters BOTH pending & verified counts cleanly.
        await tester.enterText(find.byType(TextField), 'Asha');
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);
        expect(find.text('(0)'), findsOneWidget);

        // Ambiguous connection failure blocks duplicate writes until refresh.
        await tester.tap(find.text('Approve Resident'));
        await waitForText(
          tester,
          'Could not confirm the result. Check your connection and refresh before trying again.',
        );
        expect(approveCalls, 1);

        // Retry tap while uncertain should not fire a second write.
        await tester.tap(find.text('Approve Resident'));
        await tester.pump();
        expect(approveCalls, 1);

        // Refresh clears uncertain state and allows approval to succeed.
        failApprove = false;
        await tester.tap(find.text('Refresh'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Approve Resident'));
        await waitForText(tester, 'Asha approved! They can now log in.');
        expect(approveCalls, 2);
        expect(profileGetCount, 2);
        expect(find.text('All Caught Up!'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await bus.dispose();
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'approvals screen assigns unique keys and disables actions when resident id is null or empty',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transport = MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'id': '',
              'name': 'BlankPending',
              'phone': '9000000001',
              'role': 'student',
              'is_approved': false,
              'created_at': '2026-10-20T05:00:00Z',
            },
            {
              'id': '   ',
              'name': 'WhitespacePending',
              'phone': '9000000002',
              'role': 'student',
              'is_approved': false,
              'created_at': '2026-10-19T05:00:00Z',
            },
            {
              'id': null,
              'name': 'NullApproved',
              'phone': '9000000003',
              'role': 'student',
              'is_approved': true,
              'created_at': '2026-10-18T05:00:00Z',
            },
            {
              'id': '',
              'name': 'EmptyApproved',
              'phone': '9000000004',
              'role': 'student',
              'is_approved': true,
              'created_at': '2026-10-17T05:00:00Z',
            },
          ]),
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
          MaterialApp(home: AdminApprovalsScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'BlankPending');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('pending-row-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('pending-row-1')), findsOneWidget);

        for (final btn in tester.widgetList<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Approve Resident'),
        )) {
          expect(btn.onPressed, isNull);
        }
        for (final btn in tester.widgetList<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Decline'),
        )) {
          expect(btn.onPressed, isNull);
        }

        await tester.tap(find.text('Verified Residents'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('approved-row-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('approved-row-1')), findsOneWidget);
        for (final btn in tester.widgetList<TextButton>(
          find.widgetWithText(TextButton, 'Remove'),
        )) {
          expect(btn.onPressed, isNull);
        }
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

  testWidgets(
    'cached pending/approved lists invalidate on approve and search clearing and survive unrelated rebuilds',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final approveGate = Completer<void>();
      var residentApproved = false;
      var fetchCount = 0;

      final transport = MockClient((request) async {
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/profiles')) {
          residentApproved = true;
          return http.Response(
            jsonEncode({'id': 'u-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        fetchCount++;
        if (fetchCount > 1 && !approveGate.isCompleted) {
          await approveGate.future;
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'u-1',
              'name': 'Asha',
              'phone': '9876543210',
              'role': 'student',
              'institution': 'Engineering College',
              'is_approved': residentApproved,
              'created_at': '2026-10-20T05:00:00Z',
            },
            {
              'id': 'u-2',
              'name': 'Bala',
              'phone': '9876500000',
              'role': 'professional',
              'institution': 'Tech Corp',
              'is_approved': false,
              'created_at': '2026-10-19T05:00:00Z',
            },
          ]),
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
          MaterialApp(home: AdminApprovalsScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        expect(find.text('2'), findsOneWidget);
        expect(find.text('(0)'), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'Asha');
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);

        // Approve while refetch is held: in-place mutation must invalidate cached lists immediately.
        await tester.tap(find.text('Approve Resident'));
        await waitForText(tester, 'Asha approved! They can now log in.');

        expect(find.text('All Caught Up!'), findsOneWidget);
        expect(find.text('(1)'), findsOneWidget);

        await tester.tap(find.text('Verified Residents'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(ApplicantCard),
            matching: find.text('Asha'),
          ),
          findsOneWidget,
        );

        // Clearing search brings Bala back in Pending tab.
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);

        approveGate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        if (!approveGate.isCompleted) approveGate.complete();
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
