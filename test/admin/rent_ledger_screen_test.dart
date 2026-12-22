import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/rent/rent_ledger_models.dart';
import 'package:hostel_admin/admin/rent_ledger_screen.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/core/theme/motion.dart';
import 'package:hostel_admin/shared/widgets/bouncing_button.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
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

  http.Response jsonResponse(
    http.Request request,
    Object body, {
    int status = 200,
  }) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );

  group('RentLedger models & RentInvoice parity', () {
    test(
      'RentInvoiceMetrics matches RentInvoice integer-paise isPaid rules',
      () {
        final zeroInvoice = RentInvoiceMetrics.fromRow({
          'amount_due': 0,
          'amount_paid': 0,
          'status': 'pending',
        });
        expect(zeroInvoice.isPaid, isTrue);
        expect(zeroInvoice.outstandingPaise, 0);

        final stringPaid = RentInvoiceMetrics.fromRow({
          'amount_due': '8500.50',
          'amount_paid': '8500.50',
          'status': 'pending',
        });
        expect(stringPaid.isPaid, isTrue);
        expect(stringPaid.settledPaise, 850050);

        final shortByOnePaise = RentInvoiceMetrics.fromRow({
          'amount_due': 8500.50,
          'amount_paid': 8500.49,
          'status': 'pending',
        });
        expect(shortByOnePaise.isPaid, isFalse);
        expect(shortByOnePaise.outstandingPaise, 1);

        final forcedPaid = RentInvoiceMetrics.fromRow({
          'amount_due': 8500,
          'amount_paid': 0,
          'status': ' Paid ',
        });
        expect(forcedPaid.isPaid, isTrue);
        expect(forcedPaid.settledPaise, 850000);
        expect(forcedPaid.outstandingPaise, 0);
      },
    );

    test('RentMoney formats Indian currency grouping and compact values', () {
      expect(RentMoney.format(8500), '₹8,500');
      expect(RentMoney.format(8500.5), '₹8,500.50');
      expect(RentMoney.format(123456), '₹1,23,456');
      expect(RentMoney.format(double.nan), '₹0');
      expect(RentMoney.formatCompact(0.0), '₹0');
      expect(RentMoney.formatCompact(8500), '₹8.5k');
      expect(RentMoney.formatCompact(100000), '₹1L');
    });

    test('RentLedgerSummary scopes totals strictly to _residents', () {
      final summary = RentLedgerSummary.compute(
        residents: [
          {'id': 'r1'},
          {'id': 2},
          {'id': 'r3'},
        ],
        invoicesByResidentId: {
          'r1': {'amount_due': 8500, 'amount_paid': 8500, 'status': 'paid'},
          '2': {'amount_due': 9000, 'amount_paid': 2000, 'status': 'pending'},
          // Orphan invoice belonging to an unassigned or non-resident user:
          'orphan': {
            'amount_due': 50000,
            'amount_paid': 0,
            'status': 'pending',
          },
        },
      );

      expect(summary.paidResidentsCount, 1);
      expect(summary.pendingResidentsCount, 1);
      expect(summary.missingInvoicesCount, 1);
      expect(summary.totalCollected, 10500);
      expect(summary.totalPending, 7000);
      expect(summary.totalExpected, 17500);
    });

    test('rentBedLabel and rentDueDateForMonth handle edge inputs', () {
      expect(rentBedLabel(null), '-');
      expect(rentBedLabel('   '), '-');
      expect(rentBedLabel(1), '1');
      expect(rentBedLabel('01'), '1');
      expect(rentBedLabel('A'), '1');
      expect(
        DateFormat('yyyy-MM-dd').format(rentDueDateForMonth(DateTime(2027, 2))),
        '2027-02-08',
      );
      expect(
        DateFormat('yyyy-MM-dd')
            .format(rentDueDateForMonth(DateTime(2026, 12, 28))),
        '2026-12-08',
      );
    });
  });

  testWidgets(
    'excludes empty room_no, uses newest duplicate via putIfAbsent, handles int/null bed_no, and switches months across failure',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semantics = tester.ensureSemantics();
      Uri? lastProfilesUri;
      final now = TimeService.now();
      final nextMonthStr = DateFormat('MMMM yyyy')
          .format(DateTime(now.year, now.month + 1, 1));

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          lastProfilesUri = request.url;
          return jsonResponse(request, [
            {
              'id': 'r1',
              'name': 'Asha',
              'room_no': 'F1',
              'bed_no': 1,
              'security_deposit': 10000,
              'deposit_paid': true,
            },
            {
              'id': 'r2',
              'name': 'Bala',
              'room_no': 'F1',
              'bed_no': null,
              'security_deposit': 8000,
              'deposit_paid': false,
            },
            {
              'id': 'r-empty',
              'name': 'BlankRoomUser',
              'room_no': '   ',
              'bed_no': '1',
            },
          ]);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          final monthParam = request.url.queryParameters['month_year'];
          if (monthParam == 'eq.$nextMonthStr') {
            return jsonResponse(request, {
              'code': 'PGRST002',
              'message': 'temporary server failure',
            }, status: 503);
          }
          return jsonResponse(request, [
            // Newest row for r1 (paid):
            {
              'id': 'inv-new',
              'resident_id': 'r1',
              'amount_due': 9500,
              'amount_paid': 9500,
              'status': 'paid',
              'created_at': '2026-10-10T00:00:00Z',
            },
            // Older duplicate for r1 that putIfAbsent must ignore:
            {
              'id': 'inv-old',
              'resident_id': 'r1',
              'amount_due': 8500,
              'amount_paid': 0,
              'status': 'pending',
              'created_at': '2026-10-01T00:00:00Z',
            },
            // Orphan invoice not belonging to _residents:
            {
              'id': 'inv-orphan',
              'resident_id': 'unknown-user',
              'amount_due': 99000,
              'amount_paid': 0,
              'status': 'pending',
            },
          ]);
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
          MaterialApp(home: RentLedgerScreen(adminActionsBus: bus)),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        expect(lastProfilesUri, isNotNull);
        expect(lastProfilesUri!.queryParameters['room_no'], 'neq.');

        // Blank-room resident excluded; int bed_no=1 & null bed_no rendered safely.
        expect(find.text('BlankRoomUser'), findsNothing);
        expect(find.text('-'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);

        // Newest row (9500 paid) kept, orphan excluded -> Paid (1), No Invoice (1), Due (0).
        expect(find.text('₹9,500'), findsOneWidget);
        expect(find.text('Paid (1)'), findsOneWidget);
        expect(find.text('Due (0)'), findsOneWidget);
        expect(find.text('No Invoice (1)'), findsOneWidget);

        // Whitespace-only input still shows Clear search button via ValueListenableBuilder.
        expect(find.byTooltip('Clear search'), findsNothing);
        await tester.enterText(find.byType(TextField), '   ');
        await tester.pump();
        expect(find.byTooltip('Clear search'), findsOneWidget);
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump();
        expect(find.byTooltip('Clear search'), findsNothing);

        // 48x48 hit targets & Semantics verification.
        final prevBtn = find.bySemanticsLabel('Previous month');
        final nextBtn = find.bySemanticsLabel('Next month');
        final liveBtn = find.bySemanticsLabel(
          'Live status, refresh rent ledger',
        );
        final editBtn = find.bySemanticsLabel('Edit finances for Asha');
        expect(tester.getSize(prevBtn).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(nextBtn).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(liveBtn).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(editBtn).height, greaterThanOrEqualTo(48));
        expect(
          find.bySemanticsLabel('Collection recovery rate'),
          findsOneWidget,
        );

        // Switch to next month which fails -> month-switch controls remain accessible.
        await tester.tap(nextBtn);
        await waitForText(tester, 'Service temporarily unavailable');
        expect(find.bySemanticsLabel('Previous month'), findsOneWidget);
        expect(find.bySemanticsLabel('Jump to current month'), findsOneWidget);

        // Switch back to current month via Today button.
        await tester.tap(find.bySemanticsLabel('Jump to current month'));
        await waitForText(tester, 'Asha');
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
    'computes due_date from _selectedDate, inspects upsert select(id), unlocks before broadcast, and handles 2.0x dialogs & theme flip',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final now = TimeService.now();
      final nextMonthDate = DateTime(now.year, now.month + 1, 1);
      final expectedDueDate = DateFormat('yyyy-MM-dd').format(
        DateTime(
          nextMonthDate.year,
          nextMonthDate.month,
          1,
        ).add(const Duration(days: 7)),
      );

      final upsertPayloads = <Map<String, dynamic>>[];
      final ledgerRows = <Map<String, dynamic>>[];
      Uri? lastUpsertUri;
      var returnEmptyOnUpsert = true;
      Completer<void>? pauseSecondUpsert;

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, [
            {
              'id': 'r1',
              'name': 'Asha',
              'room_no': 'F1',
              'bed_no': '01',
              'security_deposit': 10000,
              'deposit_paid': true,
            },
            {
              'id': 'r2',
              'name': 'Bala',
              'room_no': 'F1',
              'bed_no': '02',
              'security_deposit': 10000,
              'deposit_paid': false,
            },
            {
              'id': 'r3',
              'name': 'Charu',
              'room_no': 'F1',
              'bed_no': '03',
              'security_deposit': 10000,
              'deposit_paid': true,
            },
          ]);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          if (request.method == 'POST') {
            lastUpsertUri = request.url;
            final decoded = jsonDecode(request.body);
            if (decoded is Map) {
              upsertPayloads.add(Map<String, dynamic>.from(decoded));
            } else if (decoded is List) {
              for (final item in decoded) {
                upsertPayloads.add(Map<String, dynamic>.from(item as Map));
              }
            }
            final pendingPause = pauseSecondUpsert;
            if (pendingPause != null && !pendingPause.isCompleted) {
              await pendingPause.future;
            }
            if (returnEmptyOnUpsert) {
              return jsonResponse(request, <Object>[]);
            }
            final createdId = 'inv-created-${ledgerRows.length + 1}';
            if (decoded is Map) {
              ledgerRows.add({
                'id': createdId,
                'resident_id': decoded['resident_id'],
                'month_year': decoded['month_year'],
                'amount_due': decoded['amount_due'],
                'amount_paid': decoded['amount_paid'],
                'status': decoded['status'],
              });
            }
            return jsonResponse(request, [
              {'id': createdId},
            ]);
          }
          return jsonResponse(request, ledgerRows);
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

      // Use a long 4s subscribeTimeout to prove _saveFinances unlocks immediately
      // without waiting for AdminActionsBus.broadcast!
      final bus = AdminActionsBus.forTesting(
        subscribeTimeout: const Duration(seconds: 4),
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
                  textScaler: TextScaler.linear(2.0),
                ),
                child: IndexedStack(
                  children: [RentLedgerScreen(adminActionsBus: bus)],
                ),
              ),
            ),
          ),
        );
        await waitForText(tester, 'Collection Recovery Rate');
        await tester.pumpAndSettle();

        // Switch to next month and verify generated invoice due_date uses _selectedDate.
        await tester.tap(find.byIcon(Icons.chevron_right_rounded));
        await waitForText(tester, 'Collection Recovery Rate');
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Add rent invoice for Asha'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Add rent invoice for Asha'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('Generate'));
        await waitForText(
          tester,
          'Invoice for Asha already exists for ${DateFormat('MMMM yyyy').format(nextMonthDate)}.',
        );
        expect(lastUpsertUri?.queryParameters['select'], 'id');
        expect(upsertPayloads.single['due_date'], expectedDueDate);

        // Unlock check: Add Rent is re-enabled immediately without waiting 4s!
        // Also verify saving banner uses MotionProgress around CircularProgressIndicator.
        returnEmptyOnUpsert = false;
        final activePause = Completer<void>();
        pauseSecondUpsert = activePause;
        await tester.tap(find.bySemanticsLabel('Add rent invoice for Asha'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Generate'));
        await waitForText(tester, 'Saving rent changes\u2026');
        expect(find.text('Saving rent changes\u2026'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(CircularProgressIndicator),
            matching: find.byType(MotionProgress),
          ),
          findsOneWidget,
        );
        activePause.complete();
        await waitForText(tester, 'Generated invoice for Asha!');
        await tester.pumpAndSettle();

        // Check Edit Finances dialog SwitchListTile active contrast in light mode.
        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Edit finances for Asha'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Edit finances for Asha'));
        await tester.pumpAndSettle();
        final lightSwitch = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile),
        );
        expect(
          lightSwitch.activeThumbColor,
          isNot(equals(lightSwitch.activeTrackColor)),
        );
        expect(lightSwitch.activeThumbColor, AppPalette.light.onBrand);
        expect(lightSwitch.activeTrackColor, AppPalette.light.brand700);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Scroll back to Hero Card and verify Generate All partial-skip & 2.0x dialog scrollability.
        await tester.scrollUntilVisible(
          find.text('Generate All'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Generate All'));
        await tester.pumpAndSettle();
        expect(find.text('Generate Missing Invoices'), findsOneWidget);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Generate All'));
        await waitForText(
          tester,
          'Generated 1 new invoice (1 already existed).',
        );
        expect(upsertPayloads.last['due_date'], expectedDueDate);
        await tester.pumpAndSettle();

        // Theme flip without visitChildren rebuilds const-wrapped screen via AppPalette.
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

        // Verify Edit Finances dialog SwitchListTile contrast in dark mode too.
        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Edit finances for Asha'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Edit finances for Asha'));
        await tester.pumpAndSettle();
        final darkSwitch = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile),
        );
        expect(
          darkSwitch.activeThumbColor,
          isNot(equals(darkSwitch.activeTrackColor)),
        );
        expect(darkSwitch.activeThumbColor, AppPalette.dark.onBrand);
        expect(darkSwitch.activeTrackColor, AppPalette.dark.brand700);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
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
    'persists snapshot + FTS5 rows online, disables finance actions on offline restore, and scopes FTS5 search',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String jwtFor(String userId, String sessionId) {
        String encode(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value)));
        return '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 2000000000})}.AA';
      }

      SharedPreferences.setMockInitialValues({});
      var failNetwork = false;
      final api = _RentFakeRustApi();
      final storage = _RentMemoryStorage();
      final offlineService = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/rent_widget.db',
      );
      final bus = AdminActionsBus.forTesting(
        subscribeTimeout: const Duration(milliseconds: 50),
      );
      final currentMonth = DateFormat('MMMM yyyy').format(TimeService.now());

      final transport = MockClient((request) async {
        if (failNetwork) {
          throw http.ClientException('Offline', request.url);
        }
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, [
            {
              'id': 'r1',
              'name': 'Kavya Nair',
              'room_no': '204',
              'bed_no': 'A',
              'security_deposit': 5000,
              'deposit_paid': true,
            },
            {
              'id': 'r2',
              'name': 'Arjun Das',
              'room_no': '101',
              'bed_no': 'B',
              'security_deposit': 5000,
              'deposit_paid': false,
            },
          ]);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          return jsonResponse(request, [
            {
              'id': 'inv-1',
              'resident_id': 'r1',
              'month_year': currentMonth,
              'amount_due': 8500,
              'amount_paid': 0,
              'status': 'pending',
              'created_at': '2026-12-01T00:00:00Z',
            },
          ]);
        }
        return jsonResponse(request, []);
      });

      await tester.runAsync(
        () => Supabase.initialize(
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
        ),
      );
      await tester.runAsync(
        () => Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token': jwtFor('admin-1', 'sess-admin-1'),
            'token_type': 'bearer',
            'user': {'id': 'admin-1'},
          }),
        ),
      );
      final searchGate = Completer<void>();

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(
              adminActionsBus: bus,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await waitForText(tester, 'Kavya Nair');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        final scope1 = StudentReadCache.scopeFor(
          Supabase.instance.client.auth.currentSession,
        )!;
        expect(api.records[scope1]?['rent_ledger_snapshot'], hasLength(1));
        expect(api.records[scope1]?['rent_ledger_residents'], hasLength(2));

        // Search via FTS5-only status token ("pending") filters down to Kavya Nair.
        await tester.enterText(find.byType(TextField).first, 'pending');
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(find.text('Kavya Nair'), findsOneWidget);
        expect(find.text('Arjun Das'), findsNothing);

        // Cold-start offline restores cached snapshot with banner and disabled finance actions.
        failNetwork = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(
              adminActionsBus: bus,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await waitForText(
          tester,
          'Showing saved offline snapshot. Refresh when online before making changes.',
        );
        expect(find.text('Kavya Nair'), findsOneWidget);
        final generateButton = tester.widget<BouncingButton>(
          find.ancestor(
            of: find.text('Generate All'),
            matching: find.byType(BouncingButton),
          ),
        );
        expect(generateButton.onTap, isNull);

        // Verify cross-scope session switch mid-FTS search ignores mismatched scope hits.
        final searchStarted = Completer<void>();
        final slowApi = _RentFakeRustApi(
          seededRecords: api.records,
          onSearch: () async {
            if (!searchStarted.isCompleted) searchStarted.complete();
            await searchGate.future;
          },
        );
        final slowService = OfflineSyncService(
          bridge: slowApi,
          storage: storage,
          dbPathResolver: () async => '/tmp/rent_widget.db',
        );
        await tester.runAsync(
          () => slowService.ensureInitializedForScope(scope1),
        );
        failNetwork = false;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(
              adminActionsBus: bus,
              offlineSyncService: slowService,
            ),
          ),
        );
        await waitForText(tester, 'Kavya Nair');
        await tester.enterText(find.byType(TextField).first, 'pending');
        await tester.pump();
        await tester.runAsync(() => searchStarted.future);
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': jwtFor('admin-2', 'sess-admin-2'),
              'token_type': 'bearer',
              'user': {'id': 'admin-2'},
            }),
          ),
        );
        searchGate.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        // Because the FTS5 response for scope1 was discarded, substring-only matching yields no 'pending' hit.
        expect(find.text('Kavya Nair'), findsNothing);
      } finally {
        if (!searchGate.isCompleted) searchGate.complete();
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
    'Export monthly ledger CSV button has >= 48x48 target, sends sorted rows to Rust bridge, copies to clipboard, and shows SnackBar',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fakeRust = _RentFakeRustApi(
        csvResponse: 'room_no,resident_name\r\n101,Asha\r\n',
      );
      HostelRustBridge.overrideForTesting(fakeRust);
      addTearDown(() => HostelRustBridge.overrideForTesting(null));

      String? copiedClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>?;
              copiedClipboard = args?['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': copiedClipboard};
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, [
            {
              'id': 'r2',
              'name': '=IMPORTXML()',
              'room_no': '202',
              'bed_no': 'B',
            },
            {'id': 'r1', 'name': 'Asha', 'room_no': '101', 'bed_no': '1'},
          ]);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          return jsonResponse(request, [
            {
              'id': 'inv-1',
              'resident_id': 'r1',
              'amount_due': 8500,
              'amount_paid': 8500,
              'due_date': '2026-12-08',
              'status': 'paid',
              'payment_method': 'UPI',
              'upi_reference': 'UTR999',
            },
          ]);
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
      String? savedFilename;
      String? savedContent;
      final semantics = tester.ensureSemantics();

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(
              adminActionsBus: bus,
              csvFileSaver: ({required filename, required csvContent}) async {
                savedFilename = filename;
                savedContent = csvContent;
                return '/docs/$filename';
              },
            ),
          ),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        final csvBtn = find.byTooltip('Export monthly ledger CSV');
        expect(csvBtn, findsOneWidget);
        final semanticsNode = tester.getSemantics(csvBtn);
        expect(semanticsNode.tooltip, 'Export monthly ledger CSV');
        expect(semanticsNode.label, isEmpty);
        final btnSize = tester.getSize(csvBtn);
        expect(btnSize.width, greaterThanOrEqualTo(48));
        expect(btnSize.height, greaterThanOrEqualTo(48));

        await tester.tap(csvBtn);
        await tester.pumpAndSettle();

        expect(fakeRust.exportedCsvBatches, hasLength(1));
        final exportedRows = fakeRust.exportedCsvBatches.single;
        expect(exportedRows.map((r) => r.residentId).toList(), ['r1', 'r2']);
        expect(exportedRows[0].status, 'paid');
        expect(exportedRows[0].amountDue, '8500.00');
        expect(exportedRows[0].dueDate, '2026-12-08');
        expect(exportedRows[0].upiReference, 'UTR999');
        expect(exportedRows[1].residentName, '=IMPORTXML()');
        expect(exportedRows[1].bedNo, '2');
        expect(exportedRows[1].status, 'unbilled');

        expect(copiedClipboard, fakeRust.csvResponse);
        expect(savedFilename, startsWith('sabaris_nest_rent_ledger_'));
        expect(savedFilename, endsWith('.csv'));
        expect(savedContent, fakeRust.csvResponse);
        expect(find.textContaining('Exported 2 residents CSV'), findsOneWidget);
        expect(find.textContaining('/docs/'), findsOneWidget);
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
    'CSV export serializes double-taps, guards post-dispose clipboard writes, and handles partial/total failures',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, [
            {'id': 'r1', 'name': 'Asha', 'room_no': '101', 'bed_no': '1'},
            {'id': 'r2', 'name': 'Bala', 'room_no': '102', 'bed_no': '1'},
          ]);
        }
        return jsonResponse(request, <Object>[]);
      });

      final copiedTexts = <String?>[];
      var throwOnClipboard = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              if (throwOnClipboard) {
                throw PlatformException(code: 'clipboard_error');
              }
              final args = call.arguments as Map<dynamic, dynamic>?;
              copiedTexts.add(args?['text'] as String?);
              return null;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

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
        // 1. Double-tap serialization + partial failure: disk throws, clipboard still receives CSV.
        Completer<String>? csvGate = Completer<String>();
        final fakeRust = _RentFakeRustApi(onExportCsv: (_) => csvGate!.future);
        HostelRustBridge.overrideForTesting(fakeRust);
        addTearDown(() => HostelRustBridge.overrideForTesting(null));

        var throwOnDisk = true;
        var throwOnFailureTest = false;
        Future<String?> saver({
          required String filename,
          required String csvContent,
        }) async {
          if (throwOnDisk || throwOnFailureTest) {
            throw const FileSystemException('Disk full');
          }
          return '/docs/$filename';
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(adminActionsBus: bus, csvFileSaver: saver),
          ),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        final csvBtn = find.byTooltip('Export monthly ledger CSV');
        final csvIconBtn = find.ancestor(
          of: csvBtn,
          matching: find.byType(IconButton),
        );
        await tester.tap(csvBtn);
        await tester.pump();
        // Button remains in tree while disabled during export, ignoring second tap.
        expect(tester.widget<IconButton>(csvIconBtn).onPressed, isNull);
        await tester.tap(csvBtn, warnIfMissed: false);
        await tester.pump();
        expect(fakeRust.exportedCsvBatches, hasLength(1));

        csvGate.complete('csv-partial\r\n');
        await tester.pumpAndSettle();

        expect(tester.widget<IconButton>(csvIconBtn).onPressed, isNotNull);
        expect(copiedTexts, ['csv-partial\r\n']);
        expect(
          find.textContaining('Copied 2 residents CSV to clipboard'),
          findsOneWidget,
        );

        // 2. Partial failure: disk succeeds while clipboard throws -> reports saved file path.
        throwOnDisk = false;
        throwOnClipboard = true;
        csvGate = Completer<String>()..complete('csv-disk-only\r\n');
        await tester.tap(csvBtn);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Saved 2 residents CSV to /docs/'),
          findsOneWidget,
        );

        // 3. Total failure: both disk and clipboard throw -> shows action failure SnackBar.
        throwOnFailureTest = true;
        throwOnClipboard = true;
        csvGate = Completer<String>()..complete('csv-none\r\n');
        await tester.tap(csvBtn);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Could not export monthly CSV ledger.'),
          findsOneWidget,
        );
        expect(find.textContaining('Saved 2 residents CSV to'), findsNothing);
        expect(
          find.textContaining('Copied 2 residents CSV to clipboard'),
          findsNothing,
        );

        // 4. Screen disposed while save is in flight -> Clipboard.setData is never called.
        copiedTexts.clear();
        throwOnClipboard = false;
        throwOnFailureTest = false;
        final saveGate = Completer<String?>();
        final slowSaveRust = _RentFakeRustApi(csvResponse: 'csv-disposed\r\n');
        HostelRustBridge.overrideForTesting(slowSaveRust);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(
              adminActionsBus: bus,
              csvFileSaver: ({required filename, required csvContent}) =>
                  saveGate.future,
            ),
          ),
        );
        await waitForText(tester, 'Asha');
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Export monthly ledger CSV'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        saveGate.complete('/docs/ignored.csv');
        await tester.pump();

        expect(copiedTexts, isEmpty);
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
    'flattens multi-floor room cards into virtualized SliverList.builder with O(1) key lookup and memoized filters',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final residents = <Map<String, dynamic>>[
        for (var i = 1; i <= 12; i++)
          {
            'id': 'f$i',
            'name': 'FirstFloor Resident $i',
            'room_no': 'F$i',
            'bed_no': '1',
          },
        for (var i = 1; i <= 12; i++)
          {
            'id': 's$i',
            'name': 'SecondFloor Resident $i',
            'room_no': 'S$i',
            'bed_no': '1',
          },
      ];
      final invoices = <Map<String, dynamic>>[
        {
          'id': 'inv-f1',
          'resident_id': 'f1',
          'amount_due': 8500,
          'amount_paid': 8500,
          'status': 'paid',
        },
        {
          'id': 'inv-s12',
          'resident_id': 's12',
          'amount_due': 9000,
          'amount_paid': 0,
          'status': 'pending',
        },
      ];

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, residents);
        }
        if (request.url.path.endsWith('/rent_ledger')) {
          return jsonResponse(request, invoices);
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
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: RentLedgerScreen(adminActionsBus: bus),
          ),
        );
        await waitForText(tester, 'FirstFloor Resident 1');
        await tester.pumpAndSettle();

        // Offscreen 2nd-floor bottom room card should NOT be built at scroll offset 0.
        expect(find.text('SecondFloor Resident 12'), findsNothing);
        expect(find.text('1ST FLOOR'), findsOneWidget);

        // Flattened SliverList uses ValueKeys + O(1) findChildIndexCallback.
        final list = tester
            .widgetList<SliverList>(find.byType(SliverList))
            .last;
        final delegate = list.delegate as SliverChildBuilderDelegate;
        expect(
          delegate.findChildIndexCallback!(const ValueKey('floor-1st Floor')),
          0,
        );
        expect(
          delegate.findChildIndexCallback!(const ValueKey('room-1st Floor-F1')),
          1,
        );
        expect(
          delegate.findChildIndexCallback!(
            const ValueKey('room-2nd Floor-S12'),
          ),
          greaterThan(10),
        );
        expect(
          delegate.findChildIndexCallback!(const ValueKey('non-existent')),
          isNull,
        );

        // Filter to Due (pending) reveals S12 while summary counts stay intact.
        await tester.tap(find.text('Due (1)'));
        await tester.pumpAndSettle();
        expect(find.text('SecondFloor Resident 12'), findsOneWidget);
        expect(find.text('FirstFloor Resident 1'), findsNothing);
        expect(find.text('Paid (1)'), findsOneWidget);
        expect(find.text('No Invoice (22)'), findsOneWidget);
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

class _RentMemoryStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

class _RentFakeRustApi implements HostelRustApi {
  _RentFakeRustApi({
    Map<String, Map<String, List<Map<String, dynamic>>>>? seededRecords,
    this.onSearch,
    this.csvResponse = '',
    this.onExportCsv,
  }) : records = seededRecords ?? {};

  final Map<String, Map<String, List<Map<String, dynamic>>>> records;
  final Future<void> Function()? onSearch;
  final String csvResponse;
  final Future<String> Function(List<LedgerCsvRowInput> rows)? onExportCsv;
  final List<List<LedgerCsvRowInput>> exportedCsvBatches = [];

  @override
  bool get isOfflineStoreAvailable => true;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: rgbaBytes, thumbPng: rgbaBytes);

  @override
  Future<AvatarAssetPair> optimizeAvatarPngPair(
    Uint8List bytes, {
    int maxDimension = 512,
    int thumbDimension = 128,
  }) async => AvatarAssetPair(fullPng: bytes, thumbPng: bytes);

  @override
  Future<QrVerificationOutcome> verifySignedQr({
    required String token,
    required List<QrPublicKeyEntry> keys,
    List<String> revokedIds = const [],
    required int nowUnixS,
    int maxSkewS = 60,
  }) async =>
      const QrVerificationOutcome(valid: false, reason: 'native_unavailable');

  @override
  Future<DecodedBarcodeFrame?> decodeLumaFrame(
    Uint8List lumaBytes, {
    required int width,
    required int height,
    required int rowStride,
  }) async => null;

  @override
  Future<DecodedBarcodeFrame?> decodeBgraFrame(
    Uint8List bgraBytes, {
    required int width,
    required int height,
    required int rowStride,
    int? cropLeft,
    int? cropTop,
    int? cropWidth,
    int? cropHeight,
  }) async => null;

  @override
  Future<void> initOfflineStore({
    required String dbPath,
    required String hexKey,
    required String accountScope,
  }) async {}

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async {
    final list = records
        .putIfAbsent(scope, () => {})
        .putIfAbsent(collection, () => []);
    for (final row in rows) {
      list.removeWhere((item) => item['id'] == row.id);
      list.add({
        'id': row.id,
        'search_text': row.searchText,
        'payload_json': row.payloadJson,
        'updated_at_ms': row.updatedAtMs,
      });
    }
    return rows.length;
  }

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async {
    final handler = onSearch;
    if (handler != null) await handler();
    final list = records[scope]?[collection] ?? const [];
    final tokens = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    return list
        .where((item) {
          final text = (item['search_text'] ?? '').toString().toLowerCase();
          return tokens.every(text.contains);
        })
        .take(limit)
        .map(
          (item) => OfflineRecordHit(
            id: item['id'] as String,
            payloadJson: item['payload_json'] as String,
            updatedAtMs: item['updated_at_ms'] as int,
          ),
        )
        .toList();
  }

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    for (final item in records[scope]?[collection] ?? const []) {
      if (item['id'] == recordId) {
        return OfflineRecordHit(
          id: item['id'] as String,
          payloadJson: item['payload_json'] as String,
          updatedAtMs: item['updated_at_ms'] as int,
        );
      }
    }
    return null;
  }

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {
    records[scope]?[collection]?.removeWhere((item) => item['id'] == recordId);
  }

  @override
  Future<void> enqueueOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<void> replaceOfflineMutation({
    required String scope,
    required String opId,
    required String opType,
    required String payloadJson,
    required int createdAtMs,
  }) async {}

  @override
  Future<String> peekOfflineMutations({
    required String scope,
    int limit = 50,
  }) async => '[]';

  @override
  Future<void> ackOfflineMutation({
    required String scope,
    required String opId,
  }) async {}

  @override
  Future<void> wipeOfflineScope({required String scope}) async {
    records.remove(scope);
  }

  @override
  Future<Uint8List> buildBulkRentLedgerPdf({
    required String reportJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<Uint8List> buildReceiptPdf({
    required String receiptJson,
    required Uint8List fontRegularBytes,
    required Uint8List fontBoldBytes,
  }) async => Uint8List(0);

  @override
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async {
    exportedCsvBatches.add(rows);
    final handler = onExportCsv;
    if (handler != null) {
      return handler(rows);
    }
    return csvResponse;
  }
}
