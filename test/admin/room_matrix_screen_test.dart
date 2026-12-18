import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/room_matrix_screen.dart';
import 'package:hostel_admin/admin/rooms/room_matrix_models.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  Future<void> waitFor(
    WidgetTester tester,
    bool Function() predicate, {
    String? reason,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (!predicate()) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(predicate(), isTrue, reason: reason);
  }

  Future<void> waitForText(WidgetTester tester, String text) =>
      waitFor(tester, () => find.text(text).evaluate().isNotEmpty);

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

  group('RoomMatrix models', () {
    test('normalizes integer bed numbers, treats trimmed-empty room/bed as unassigned, and builds DB floors/beds', () {
      final snapshot = buildRoomMatrixSnapshot(
        residents: [
          {'id': 'u1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '01'},
          {'id': 'u2', 'name': 'Bala', 'room_no': '   ', 'bed_no': '1'},
          {'id': 'u3', 'name': 'Charu', 'room_no': 'F1', 'bed_no': ''},
        ],
        dbRooms: [
          {'id': 'rm-1', 'floor_number': 1, 'room_number': 'F1'},
          {'id': 'rm-2', 'floor_number': 2, 'room_number': 'S1'},
        ],
        dbBeds: [
          {'id': 'b1', 'room_id': 'rm-1', 'bed_identifier': '01'},
          {'id': 'b2', 'room_id': 'rm-1', 'bed_identifier': '02'},
          {'id': 'b3', 'room_id': 'rm-2', 'bed_identifier': '1'},
        ],
      );

      expect(snapshot.totalRooms, 2);
      expect(snapshot.totalCapacity, 3);
      expect(snapshot.occupiedBeds, 1);
      expect(snapshot.vacantBeds, 2);
      expect(snapshot.unassignedResidents.map((r) => r['id']), ['u2', 'u3']);
      expect(snapshot.occupantFor('F1', '1')?['name'], 'Asha');
      expect(snapshot.occupantFor('F1', '01')?['name'], 'Asha');
    });

    test('extractPhoneDigits and formatDialPhone guard empty digits', () {
      expect(extractPhoneDigits('---'), '');
      expect(formatDialPhone('N/A'), '');
      expect(formatDialPhone(' +91 98765-43210 '), '+919876543210');
      expect(extractPhoneDigits('98765 43210'), '9876543210');
    });
  });

  testWidgets(
    'loads rooms/beds dynamically, invokes atomic assign_bed/transfer_bed/vacate_bed RPCs, and binds Assign Room to tapped resident',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semantics = tester.ensureSemantics();
      final rpcCalls = <({String rpc, Map<String, dynamic> params})>[];
      var residentsState = <Map<String, dynamic>>[
        {
          'id': 'u-asha',
          'name': 'Asha',
          'phone': '9876543210',
          'role': 'student',
          'room_no': 'F1',
          'bed_no': '01',
          'deposit_paid': true,
        },
        {
          'id': 'u-bala',
          'name': 'Bala',
          'phone': '9876500001',
          'role': 'student',
          'room_no': '   ',
          'bed_no': null,
          'deposit_paid': false,
        },
        {
          'id': 'u-charu',
          'name': 'Charu',
          'phone': '---',
          'role': 'professional',
          'room_no': null,
          'bed_no': '',
          'deposit_paid': false,
        },
      ];

      final transport = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, residentsState);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, [
            {'id': 'rm-1', 'floor_number': 1, 'room_number': 'F1'},
            {'id': 'rm-2', 'floor_number': 2, 'room_number': 'S1'},
            {'id': 'rm-3', 'floor_number': 2, 'room_number': 'S2'},
          ]);
        }
        if (path.endsWith('/beds')) {
          return jsonResponse(request, [
            {'id': 'b1', 'room_id': 'rm-1', 'bed_identifier': '01'},
            {'id': 'b2', 'room_id': 'rm-1', 'bed_identifier': '02'},
            {'id': 'b3', 'room_id': 'rm-2', 'bed_identifier': '1'},
            {'id': 'b4', 'room_id': 'rm-3', 'bed_identifier': '1'},
          ]);
        }
        if (path.contains('/rpc/')) {
          final rpcName = request.url.pathSegments.last;
          final params = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          rpcCalls.add((rpc: rpcName, params: params));

          if (rpcName == 'assign_bed') {
            residentsState = residentsState
                .map(
                  (r) => r['id'] == params['p_resident_id']
                      ? {
                          ...r,
                          'room_no': params['p_room_number'],
                          'bed_no': params['p_bed_identifier'],
                        }
                      : r,
                )
                .toList();
          } else if (rpcName == 'transfer_bed') {
            residentsState = residentsState
                .map(
                  (r) => r['id'] == params['p_resident_id']
                      ? {
                          ...r,
                          'room_no': params['p_to_room'],
                          'bed_no': params['p_to_bed'],
                        }
                      : r,
                )
                .toList();
          } else if (rpcName == 'vacate_bed') {
            residentsState = residentsState
                .map(
                  (r) => r['id'] == params['p_resident_id']
                      ? {...r, 'room_no': null, 'bed_no': null}
                      : r,
                )
                .toList();
          }
          return jsonResponse(request, null);
        }
        return jsonResponse(request, <Object>[]);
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
          MaterialApp(home: RoomMatrixScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'Room Matrix');
        await tester.pumpAndSettle();

        // Dynamic room count from public.rooms (3 Rooms, not hardcoded 8 Rooms).
        expect(find.text('3 Rooms'), findsOneWidget);
        expect(
          find.text('1 of 4 total beds currently occupied'),
          findsOneWidget,
        );

        // Both whitespace-room Bala and empty-bed Charu appear as unassigned.
        expect(
          find.text('2 Registered Residents Awaiting Room'),
          findsOneWidget,
        );

        // Lazy SliverList & non-degenerate Tween check.
        expect(find.byType(SliverList), findsWidgets);
        final progressTweens = tester.widgetList<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        );
        expect(progressTweens.any((w) => w.tween.begin != w.tween.end), isTrue);

        // Sync & Room Details button semantics & >=48dp size.
        final syncBtn = find.bySemanticsLabel('Sync rooms');
        expect(syncBtn, findsOneWidget);
        expect(tester.getSize(syncBtn).height, greaterThanOrEqualTo(48));

        final detailsBtn = find.byTooltip('Room F1 details');
        expect(detailsBtn, findsOneWidget);
        expect(tester.getSize(detailsBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(detailsBtn);
        await tester.pumpAndSettle();
        expect(find.text('Room F1 Overview'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Open Unassigned Residents sheet and tap Assign Room for Charu (index 1).
        await tester.tap(find.text('2 Registered Residents Awaiting Room'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Assign Room').at(1));
        await tester.pumpAndSettle();

        // Sheet must be pre-bound to Charu and show vacant beds!
        expect(find.text('Resident: Charu'), findsOneWidget);
        await tester.tap(find.text('Assign').at(1)); // S1 Bed 1
        await waitForText(
          tester,
          'Charu successfully assigned to Room S1 \u2022 Bed 1',
        );
        await tester.pumpAndSettle();

        expect(rpcCalls.last.rpc, 'assign_bed');
        expect(rpcCalls.last.params, {
          'p_resident_id': 'u-charu',
          'p_room_number': 'S1',
          'p_bed_identifier': '1',
        });

        // Open Charu's management sheet; phone '---' hides Call/WhatsApp safely.
        await tester.scrollUntilVisible(
          find.text('Charu'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Charu'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.call), findsNothing);
        expect(find.byIcon(Icons.chat), findsNothing);

        // Transfer Charu to S2 Bed 1 via transfer_bed RPC.
        await tester.tap(find.text('Transfer Bed'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select').last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(ElevatedButton, 'Confirm Transfer'),
        );
        await waitForText(tester, 'Charu transferred to Room S2 \u2022 Bed 1');
        await tester.pumpAndSettle();

        expect(rpcCalls.last.rpc, 'transfer_bed');
        expect(rpcCalls.last.params, {
          'p_resident_id': 'u-charu',
          'p_from_room': 'S1',
          'p_from_bed': '1',
          'p_to_room': 'S2',
          'p_to_bed': '1',
        });

        // Vacate Asha from F1 Bed 01 via vacate_bed RPC.
        await tester.scrollUntilVisible(
          find.text('Asha'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Asha'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Vacate Bed'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Vacate Bed'));
        await waitForText(tester, 'Asha removed from Room F1 \u2022 Bed 1');
        await tester.pumpAndSettle();

        expect(rpcCalls.last.rpc, 'vacate_bed');
        expect(rpcCalls.last.params, {
          'p_resident_id': 'u-asha',
          'p_expected_room': 'F1',
          'p_expected_bed': '01',
        });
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
    'surfaces RPC errors, keeps sheets live across refresh with viewInsets, and updates on theme flip without visitChildren',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var residentsState = <Map<String, dynamic>>[
        {
          'id': 'u-asha',
          'name': 'Asha',
          'phone': '9876543210',
          'role': 'student',
          'room_no': 'F1',
          'bed_no': '1',
          'deposit_paid': true,
        },
        {
          'id': 'u-bala',
          'name': 'Bala',
          'phone': '9876500001',
          'role': 'student',
          'room_no': null,
          'bed_no': null,
          'deposit_paid': false,
        },
      ];

      final transport = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          return jsonResponse(request, residentsState);
        }
        if (path.endsWith('/rooms')) {
          return jsonResponse(request, [
            {'id': 'rm-1', 'floor_number': 1, 'room_number': 'F1'},
          ]);
        }
        if (path.endsWith('/beds')) {
          return jsonResponse(request, [
            {'id': 'b1', 'room_id': 'rm-1', 'bed_identifier': '1'},
            {'id': 'b2', 'room_id': 'rm-1', 'bed_identifier': '2'},
          ]);
        }
        if (path.endsWith('/rpc/assign_bed')) {
          return jsonResponse(request, {
            'code': '23505',
            'message': 'Bed already occupied',
          }, status: 409);
        }
        return jsonResponse(request, <Object>[]);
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
      final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
      addTearDown(themeMode.dispose);

      try {
        await tester.pumpWidget(
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (context, mode, _) => MaterialApp(
              themeMode: mode,
              theme: buildAppTheme(Brightness.light),
              darkTheme: buildAppTheme(Brightness.dark),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 720),
                  viewInsets: EdgeInsets.only(bottom: 240),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: IndexedStack(
                  children: [RoomMatrixScreen(adminActionsBus: bus)],
                ),
              ),
            ),
          ),
        );
        await waitForText(tester, 'Room Matrix');
        await tester.pumpAndSettle();

        // Scroll to vacant bed 2 with viewInsets + 2.0x text scale and trigger RPC failure.
        await tester.scrollUntilVisible(
          find.text('Vacant'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Vacant'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Assign'));
        await waitFor(
          tester,
          () =>
              find.textContaining('Information changed').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        ScaffoldMessenger.of(tester.element(find.byType(RoomMatrixScreen)))
            .hideCurrentSnackBar();
        await tester.pumpAndSettle();

        // Open Asha's sheet, then simulate concurrent removal via RefreshIndicator.
        await tester.scrollUntilVisible(
          find.text('Asha'),
          -100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Asha'));
        await tester.pumpAndSettle();
        residentsState = [
          {...residentsState[0], 'room_no': null, 'bed_no': null},
          residentsState[1],
        ];
        addTearDown(() {
          final current = WidgetsBinding.instance.lifecycleState;
          if (current == AppLifecycleState.paused) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
          }
          if (WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.hidden) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
          }
          if (WidgetsBinding.instance.lifecycleState !=
              AppLifecycleState.resumed) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
        });
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(milliseconds: 350));
        await waitFor(
          tester,
          () => find.textContaining('assignment changed').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('assignment changed'), findsOneWidget);
        expect(
          tester
              .widget<ElevatedButton>(
                find.widgetWithText(ElevatedButton, 'Vacate Bed'),
              )
              .onPressed,
          isNull,
        );
        // Close bottom sheet.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Theme flip updates const-wrapped screen via AppPalette without visitChildren.
        final scaffoldFinder = find.byType(Scaffold).last;
        expect(
          tester.widget<Scaffold>(scaffoldFinder).backgroundColor,
          AppPalette.light.surface,
        );
        themeMode.value = ThemeMode.dark;
        await tester.pumpAndSettle();
        expect(
          tester.widget<Scaffold>(scaffoldFinder).backgroundColor,
          AppPalette.dark.surface,
        );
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
