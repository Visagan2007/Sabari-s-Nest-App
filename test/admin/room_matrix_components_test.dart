import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rooms/room_matrix_cards.dart';
import 'package:hostel_admin/admin/rooms/room_matrix_models.dart';
import 'package:hostel_admin/admin/rooms/room_matrix_repository.dart';
import 'package:hostel_admin/admin/rooms/room_matrix_sheets.dart';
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
  group('RoomMatrixRepository', () {
    test('falls back on 42703 is_approved column, PGRST205/42P01 missing rooms/beds to defaultHostelFloors, and rethrows other errors', () async {
      final profileSelects = <String>[];
      var roomErrorCode = 'PGRST205';
      var bedErrorCode = '42P01';

      final transport = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/profiles')) {
          final select = request.url.queryParameters['select'] ?? '';
          profileSelects.add(select);
          if (select.contains('is_approved')) {
            return _jsonResponse(request, {
              'code': '42703',
              'message': 'column profiles.is_approved does not exist',
            }, status: 400);
          }
          return _jsonResponse(request, [
            {'id': 'u1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '1'},
          ]);
        }
        if (path.endsWith('/rooms')) {
          return _jsonResponse(request, {
            'code': roomErrorCode,
            'message': 'missing rooms table',
          }, status: 404);
        }
        if (path.endsWith('/beds')) {
          return _jsonResponse(request, {
            'code': bedErrorCode,
            'message': 'missing beds table',
          }, status: 400);
        }
        return _jsonResponse(request, <Object>[]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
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

      final repo = RoomMatrixRepository(client, adminActionsBus: bus);
      final snapshot = await repo.fetchMatrix();
      expect(profileSelects, hasLength(2));
      expect(profileSelects[1], isNot(contains('is_approved')));
      expect(snapshot.totalRooms, 8);
      expect(snapshot.occupantFor('F1', '1')?['name'], 'Asha');

      // Non-schema PostgrestException must propagate rather than falling back.
      roomErrorCode = '42501';
      await expectLater(
        repo.fetchMatrix(),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
        ),
      );
    });

    test('assignBed, vacateBed, and transferBed invoke exact RPC names and payloads', () async {
      final rpcCalls = <({String name, Map<String, dynamic> params})>[];
      final transport = MockClient((request) async {
        if (request.url.path.contains('/rpc/')) {
          rpcCalls.add((
            name: request.url.pathSegments.last,
            params: Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          ));
          return _jsonResponse(request, null);
        }
        return _jsonResponse(request, <Object>[]);
      });
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: transport,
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

      final repo = RoomMatrixRepository(client, adminActionsBus: bus);
      await repo.assignBed(
        residentId: 'u1',
        roomNumber: 'F1',
        bedIdentifier: '01',
      );
      await repo.vacateBed(
        residentId: 'u1',
        expectedRoom: 'F1',
        expectedBed: '01',
      );
      await repo.transferBed(
        residentId: 'u1',
        fromRoom: 'F1',
        fromBed: '01',
        toRoom: 'S1',
        toBed: '2',
      );

      expect(rpcCalls.length, 3);
      expect(rpcCalls[0].name, 'assign_bed');
      expect(rpcCalls[0].params, {
        'p_resident_id': 'u1',
        'p_room_number': 'F1',
        'p_bed_identifier': '01',
      });
      expect(rpcCalls[1].name, 'vacate_bed');
      expect(rpcCalls[1].params, {
        'p_resident_id': 'u1',
        'p_expected_room': 'F1',
        'p_expected_bed': '01',
      });
      expect(rpcCalls[2].name, 'transfer_bed');
      expect(rpcCalls[2].params, {
        'p_resident_id': 'u1',
        'p_from_room': 'F1',
        'p_from_bed': '01',
        'p_to_room': 'S1',
        'p_to_bed': '2',
      });
    });
  });

  group('RoomMatrixCards & RoomMatrixSheets', () {
    testWidgets(
      'RoomMatrixHeader, OccupancyOverviewCard (0 capacity), UnassignedResidentsBanner, RoomFilterBar, FloorHeaderTile, and RoomMatrixCard render cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(320, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final searchController = TextEditingController(text: 'F1');
        addTearDown(searchController.dispose);

        var synced = 0;
        var bannerTaps = 0;
        var cleared = 0;
        var bedTaps = 0;

        final snapshot = buildRoomMatrixSnapshot(
          residents: const [
            {'id': 'u1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '1'},
          ],
          dbRooms: const [
            {'id': 'r1', 'floor_number': 1, 'room_number': 'F1'},
          ],
          dbBeds: const [
            {'id': 'b1', 'room_id': 'r1', 'bed_identifier': '1'},
            {'id': 'b2', 'room_id': 'r1', 'bed_identifier': '2'},
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    RoomMatrixHeader(onSync: () => synced++),
                    RoomOccupancyOverviewCard(
                      snapshot: RoomMatrixSnapshot.empty(),
                    ),
                    UnassignedResidentsBanner(
                      count: 1,
                      onTap: () => bannerTaps++,
                    ),
                    RoomFilterBar(
                      searchController: searchController,
                      searchQuery: 'F1',
                      floors: snapshot.floors,
                      selectedFloorFilter: 99,
                      occupancyFilter: 'all',
                      onClearSearch: () => cleared++,
                      onFloorChanged: (_) {},
                      onOccupancyChanged: (_) {},
                    ),
                    FloorHeaderTile(
                      floor: snapshot.floors.first,
                      snapshot: snapshot,
                    ),
                    RoomMatrixCard(
                      room: snapshot.floors.first.rooms.first,
                      snapshot: snapshot,
                      actionsDisabled: true,
                      onRoomDetailsTap: () {},
                      onVacantBedTap: (_) => bedTaps++,
                      onOccupiedBedTap: (_, _) => bedTaps++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0%'), findsOneWidget);
        expect(
          find.text('1 Registered Resident Awaiting Room'),
          findsOneWidget,
        );
        expect(find.text('1 / 2 Beds (50%)'), findsOneWidget);

        await tester.ensureVisible(find.bySemanticsLabel('Sync rooms'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('Sync rooms'));
        await tester.ensureVisible(
          find.text('1 Registered Resident Awaiting Room'),
        );
        await tester.pump();
        await tester.tap(find.text('1 Registered Resident Awaiting Room'));
        await tester.ensureVisible(find.byTooltip('Clear search'));
        await tester.pump();
        await tester.tap(find.byTooltip('Clear search'));
        expect(synced, 1);
        expect(bannerTaps, 1);
        expect(cleared, 1);

        // actionsDisabled disables bed tile callbacks.
        await tester.ensureVisible(find.text('Vacant'));
        await tester.tap(find.text('Vacant'));
        expect(bedTaps, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RoomMatrixSheets react live to snapshot changes and confirm dialogs return bools',
      (tester) async {
        final snapshotListenable = ValueNotifier(
          buildRoomMatrixSnapshot(
            residents: const [
              {
                'id': 'u1',
                'name': 'Asha',
                'phone': '9876543210',
                'guardian_name': 'Meera',
                'guardian_phone': '9123456789',
                'room_no': 'F1',
                'bed_no': '1',
                'deposit_paid': true,
              },
              {
                'id': 'u2',
                'name': 'Bala',
                'phone': '9999988888',
                'room_no': null,
                'bed_no': null,
              },
            ],
            dbRooms: const [
              {'id': 'r1', 'floor_number': 1, 'room_number': 'F1'},
            ],
            dbBeds: const [
              {'id': 'b1', 'room_id': 'r1', 'bed_identifier': '1'},
              {'id': 'b2', 'room_id': 'r1', 'bed_identifier': '2'},
            ],
          ),
        );
        final disabledListenable = ValueNotifier(false);
        addTearDown(snapshotListenable.dispose);
        addTearDown(disabledListenable.dispose);

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        // 1) showAssignResidentForBedSheet: search + live occupancy conflict banner.
        final assignBedSheet = showAssignResidentForBedSheet(
          rootContext,
          roomNumber: 'F1',
          bedNumber: '2',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Bala');
        await tester.pump();
        expect(
          find.byWidgetPredicate((w) => w is Text && w.data == 'Bala'),
          findsOneWidget,
        );

        // Another admin occupies F1 Bed 2 while sheet is open.
        snapshotListenable.value = buildRoomMatrixSnapshot(
          residents: const [
            {'id': 'u1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '1'},
            {'id': 'u2', 'name': 'Bala', 'room_no': 'F1', 'bed_no': '2'},
          ],
          dbRooms: const [
            {'id': 'r1', 'floor_number': 1, 'room_number': 'F1'},
          ],
          dbBeds: const [
            {'id': 'b1', 'room_id': 'r1', 'bed_identifier': '1'},
            {'id': 'b2', 'room_id': 'r1', 'bed_identifier': '2'},
          ],
        );
        await tester.pump();
        expect(
          find.textContaining('Bed already occupied by Bala'),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await assignBedSheet, isNull);

        // 2) showRoomDetailsSheet handles removed room safely.
        final missingRoomSheet = showRoomDetailsSheet(
          rootContext,
          roomNumber: 'Z9',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Room Z9 is no longer available.'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await missingRoomSheet, isNull);

        // 3) showResidentManagementSheet detects stale assignment & confirm dialogs return bools.
        final mgmtSheet = showResidentManagementSheet(
          rootContext,
          occupant: const {'id': 'u1', 'name': 'Asha', 'phone': '9876543210'},
          roomNumber: 'F1',
          bedNumber: '2', // mismatched live bed 1 -> stale warning
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
          onCall: (_) {},
          onWhatsApp: (_, _) {},
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('assignment changed. Reopen'),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await mgmtSheet, isNull);

        final vacateConfirm = showConfirmVacateDialog(
          rootContext,
          residentName: 'Asha',
          roomNumber: 'F1',
          bedNumber: '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Vacate Bed'));
        await tester.pumpAndSettle();
        expect(await vacateConfirm, isTrue);

        final transferConfirm = showConfirmTransferDialog(
          rootContext,
          residentName: 'Asha',
          fromRoom: 'F1',
          fromBed: '1',
          toRoom: 'S1',
          toBed: '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(await transferConfirm, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RoomMatrixSheets virtualize long lists without shrinkWrap and fit compact keyboard viewports',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 560);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final manyResidents = <Map<String, dynamic>>[
          for (var i = 1; i <= 30; i++)
            {
              'id': 'u-$i',
              'name': 'Unassigned Resident $i',
              'phone': '90000000${i.toString().padLeft(2, '0')}',
              'room_no': null,
              'bed_no': null,
            },
        ];
        final manyDbRooms = <Map<String, dynamic>>[
          {'id': 'r1', 'floor_number': 1, 'room_number': 'F1'},
          {'id': 'r2', 'floor_number': 2, 'room_number': 'S1'},
        ];
        final manyDbBeds = <Map<String, dynamic>>[
          for (var i = 1; i <= 25; i++)
            {'id': 'b-$i', 'room_id': 'r1', 'bed_identifier': '$i'},
          {'id': 'b-s1', 'room_id': 'r2', 'bed_identifier': '1'},
        ];
        final snapshotListenable = ValueNotifier(
          buildRoomMatrixSnapshot(
            residents: [
              ...manyResidents,
              {
                'id': 'occ-1',
                'name': 'Occupied User',
                'room_no': 'S1',
                'bed_no': '1',
              },
            ],
            dbRooms: manyDbRooms,
            dbBeds: manyDbBeds,
          ),
        );
        final disabledListenable = ValueNotifier(false);
        addTearDown(snapshotListenable.dispose);
        addTearDown(disabledListenable.dispose);

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
                viewInsets: const EdgeInsets.only(bottom: 160),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  rootContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        // 1) showAssignResidentForBedSheet
        final assignResidentFuture = showAssignResidentForBedSheet(
          rootContext,
          roomNumber: 'F1',
          bedNumber: '1',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).shrinkWrap,
          isFalse,
        );
        expect(find.text('Unassigned Resident 1'), findsOneWidget);
        expect(find.text('Unassigned Resident 30'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await assignResidentFuture, isNull);

        // 2) showAssignBedForResidentSheet
        final assignBedFuture = showAssignBedForResidentSheet(
          rootContext,
          resident: const {'id': 'u-1', 'name': 'Unassigned Resident 1'},
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).shrinkWrap,
          isFalse,
        );
        expect(find.text('Room F1 • Bed 1'), findsOneWidget);
        expect(find.text('Room F1 • Bed 25'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await assignBedFuture, isNull);

        // 3) showTransferBedSheet
        final transferFuture = showTransferBedSheet(
          rootContext,
          occupant: const {'id': 'occ-1', 'name': 'Occupied User'},
          currentRoom: 'S1',
          currentBed: '1',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).shrinkWrap,
          isFalse,
        );
        expect(find.text('Room F1 • Bed 1'), findsOneWidget);
        expect(find.text('Room F1 • Bed 25'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await transferFuture, isNull);

        // 4) showRoomDetailsSheet
        final roomDetailsFuture = showRoomDetailsSheet(
          rootContext,
          roomNumber: 'F1',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).shrinkWrap,
          isFalse,
        );
        expect(find.text('Bed 1'), findsOneWidget);
        expect(find.text('Bed 25'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await roomDetailsFuture, isNull);

        // 5) showUnassignedResidentsSheet
        final unassignedFuture = showUnassignedResidentsSheet(
          rootContext,
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<ListView>(find.byType(ListView)).shrinkWrap,
          isFalse,
        );
        expect(find.text('Unassigned Resident 1'), findsOneWidget);
        expect(find.text('Unassigned Resident 30'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(await unassignedFuture, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    test('RoomMatrixSnapshot precomputes occupancy counts across build, JSON round-trip, empty, and const fallback', () {
      final built = buildRoomMatrixSnapshot(
        residents: const [
          {'id': 'r1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '1'},
          {'id': 'r2', 'name': 'Bala', 'room_no': 'F1', 'bed_no': '2'},
        ],
        dbRooms: const [],
        dbBeds: const [],
      );
      expect(built.precomputedTotalRooms, 8);
      expect(built.precomputedTotalCapacity, 44);
      expect(built.precomputedOccupiedBeds, 2);
      expect(built.totalRooms, 8);
      expect(built.totalCapacity, 44);
      expect(built.occupiedBeds, 2);
      expect(built.vacantBeds, 42);

      final decoded = RoomMatrixSnapshot.tryFromJson(built.toJson());
      expect(decoded, isNotNull);
      expect(decoded!.precomputedTotalRooms, 8);
      expect(decoded.precomputedTotalCapacity, 44);
      expect(decoded.precomputedOccupiedBeds, 2);
      expect(decoded.totalRooms, 8);
      expect(decoded.totalCapacity, 44);
      expect(decoded.occupiedBeds, 2);
      expect(decoded.vacantBeds, 42);

      final empty = RoomMatrixSnapshot.empty();
      expect(empty.precomputedTotalRooms, 0);
      expect(empty.totalRooms, 0);
      expect(empty.totalCapacity, 0);
      expect(empty.occupiedBeds, 0);
      expect(empty.vacantBeds, 0);

      const adHoc = RoomMatrixSnapshot(
        floors: [
          FloorDefinition(
            floorNumber: 1,
            floorName: '1st Floor',
            rooms: [
              RoomDefinition(
                floorNumber: 1,
                roomNumber: 'F1',
                roomType: '2-Share',
                beds: [
                  BedDefinition(rawIdentifier: '1', bedNumber: '1'),
                  BedDefinition(rawIdentifier: '2', bedNumber: '2'),
                ],
              ),
            ],
          ),
        ],
        residents: [],
        occupantsByBed: {
          'F1_1': {'id': 'r1', 'name': 'Asha'},
        },
        unassignedResidents: [],
      );
      expect(adHoc.precomputedTotalRooms, isNull);
      expect(adHoc.totalRooms, 1);
      expect(adHoc.totalCapacity, 2);
      expect(adHoc.occupiedBeds, 1);
      expect(adHoc.vacantBeds, 1);
    });

    testWidgets(
      'showRoomDetailsSheet does not overflow in micro-viewports (<96px)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 120));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final snapshotListenable = ValueNotifier<RoomMatrixSnapshot>(
          buildRoomMatrixSnapshot(
            residents: const [
              {'id': 'r1', 'name': 'Asha', 'room_no': 'F1', 'bed_no': '1'},
            ],
            dbRooms: const [],
            dbBeds: const [],
          ),
        );
        final disabledListenable = ValueNotifier<bool>(false);
        addTearDown(() {
          snapshotListenable.dispose();
          disabledListenable.dispose();
        });

        late BuildContext rootContext;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Builder(
              builder: (context) {
                rootContext = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        );

        final future = showRoomDetailsSheet(
          rootContext,
          roomNumber: 'F1',
          snapshotListenable: snapshotListenable,
          actionsDisabledListenable: disabledListenable,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        Navigator.of(rootContext).pop();
        await tester.pumpAndSettle();
        expect(await future, isNull);
      },
    );
  });
}
