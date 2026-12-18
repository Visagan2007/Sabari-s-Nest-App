import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/approvals/admin_approvals_repository.dart';
import 'package:hostel_admin/admin/approvals/applicant_card.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _jsonResponse(
  http.Request request,
  Object? body, {
  int status = 200,
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
  request: request,
);

void main() {
  group('AdminApprovalsRepository', () {
    test('fetchResidents falls back on 42703 missing is_approved column and rethrows other errors', () async {
      final selects = <String>[];
      var mode = '42703';
      final transport = MockClient((request) async {
        selects.add(request.url.queryParameters['select'] ?? '');
        if (mode == '42703' && selects.length == 1) {
          return _jsonResponse(request, {
            'code': '42703',
            'message': 'column profiles.is_approved does not exist',
          }, status: 400);
        }
        if (mode == '42501') {
          return _jsonResponse(request, {
            'code': '42501',
            'message': 'permission denied',
          }, status: 403);
        }
        return _jsonResponse(request, [
          {'id': 'u-1', 'name': 'Asha', 'role': 'student'},
        ]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
      );
      final bus = AdminActionsBus.forTesting(
        client: client,
        subscribeTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(() async {
        await bus.dispose();
        await client.dispose();
        transport.close();
      });

      final repo = AdminApprovalsRepository(client, adminActionsBus: bus);
      final rows = await repo.fetchResidents();
      expect(rows, hasLength(1));
      expect(selects, hasLength(2));
      expect(selects[0], contains('is_approved'));
      expect(selects[1], isNot(contains('is_approved')));

      mode = '42501';
      await expectLater(
        repo.fetchResidents(),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
    });

    test('approveResident and declineResident send exact mutations and tolerate broadcast failures', () async {
      final requests = <http.Request>[];
      final transport = MockClient((request) async {
        requests.add(request);
        if (request.method == 'PATCH' &&
            request.url.path.endsWith('/profiles')) {
          return _jsonResponse(request, {'id': 'u-42'});
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/rpc/delete_user_by_id')) {
          return _jsonResponse(request, null);
        }
        return _jsonResponse(request, <Object>[]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => throw StateError('Realtime disabled'),
        ),
      );
      final bus = AdminActionsBus.forTesting(
        client: client,
        subscribeTimeout: const Duration(milliseconds: 10),
      );
      addTearDown(() async {
        await bus.dispose();
        await client.dispose();
        transport.close();
      });

      final repo = AdminApprovalsRepository(client, adminActionsBus: bus);
      await repo.approveResident('u-42');
      await repo.declineResident('u-42');

      expect(requests[0].method, 'PATCH');
      expect(requests[0].url.queryParameters['id'], 'eq.u-42');
      expect(requests[0].url.queryParameters['select'], 'id');
      expect(jsonDecode(requests[0].body), {'is_approved': true});

      expect(requests[1].method, 'POST');
      expect(requests[1].url.path, endsWith('/rpc/delete_user_by_id'));
      expect(jsonDecode(requests[1].body), {'target_user_id': 'u-42'});
    });
  });

  group('ApplicantCard', () {
    testWidgets(
      'handles missing optional fields, blank-id disable guard, call actions, and verified state',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final calledNumbers = <String?>[];
        var approves = 0;
        var declines = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    // Pending with empty ID (disabled) & missing guardian phone/institution.
                    ApplicantCard(
                      user: const {
                        'id': '   ',
                        'name': '  ',
                        'role': 'professional',
                        'phone': '9876543210',
                        'guardian_name': 'Ravi',
                        'guardian_phone': '   ',
                      },
                      isPending: true,
                      isProcessing: false,
                      isUncertain: false,
                      onApprove: () => approves++,
                      onDecline: () => declines++,
                      onCallPhone: calledNumbers.add,
                    ),
                    // Pending valid ID with processing spinner.
                    ApplicantCard(
                      user: const {
                        'id': 'u-2',
                        'name': 'Meera',
                        'role': 'student',
                        'guardian_phone': '9123456789',
                      },
                      isPending: true,
                      isProcessing: true,
                      isUncertain: false,
                      onApprove: () => approves++,
                      onDecline: () => declines++,
                      onCallPhone: calledNumbers.add,
                    ),
                    // Verified resident with Remove action.
                    ApplicantCard(
                      user: const {
                        'id': 'u-3',
                        'name': 'Karthik',
                        'role': 'student',
                        'created_at': '2026-10-20T05:00:00Z',
                      },
                      isPending: false,
                      isProcessing: false,
                      isUncertain: false,
                      onApprove: () => approves++,
                      onDecline: () => declines++,
                      onCallPhone: calledNumbers.add,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Unnamed Applicant'), findsOneWidget);
        expect(find.text('PROFESSIONAL'), findsOneWidget);
        expect(find.text('Guardian: Ravi'), findsOneWidget);
        expect(find.text('Verified & Active'), findsOneWidget);
        expect(find.bySemanticsLabel('Approving Meera'), findsOneWidget);

        // Call buttons invoke exact applicant and guardian phones.
        await tester.tap(find.text('Call').first);
        await tester.tap(find.text('Call').last);
        expect(calledNumbers, ['9876543210', '9123456789']);

        // Blank-ID pending buttons are disabled; verified Remove fires onDecline.
        await tester.tap(find.text('Approve Resident'), warnIfMissed: false);
        await tester.tap(find.text('Decline').first, warnIfMissed: false);
        expect(approves, 0);
        expect(declines, 0);

        await tester.ensureVisible(find.text('Remove'));
        await tester.tap(find.text('Remove'));
        expect(declines, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
