import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/manage_users_screen.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/services/offline_sync_service.dart';
import 'package:hostel_admin/core/services/student_read_cache.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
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

  testWidgets(
    'persists snapshot on online fetch, supports FTS5 search, and restores read-only offline snapshot with disabled deletes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String jwtFor(String userId, String sessionId) {
        String encode(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value)));
        return '${encode({'alg': 'HS256'})}.'
            '${encode({'iss': 'https://example.supabase.co/auth/v1', 'sub': userId, 'session_id': sessionId, 'exp': 2000000000})}.AA';
      }

      var failNetwork = false;
      final api = _UsersOfflineRustApi();
      final storage = _UsersMemoryStorage();
      final offlineService = OfflineSyncService(
        bridge: api,
        storage: storage,
        dbPathResolver: () async => '/tmp/manage_users_offline.db',
      );
      addTearDown(offlineService.resetForTesting);

      final transport = MockClient((request) async {
        if (failNetwork) {
          throw http.ClientException('Offline', request.url);
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'res-1',
              'name': 'Asha Devi',
              'phone': '9876543210',
              'guardian_phone': '9123456789',
              'role': 'student',
            },
            {
              'id': 'res-2',
              'name': 'Vikram Seth',
              'phone': '9876500002',
              'guardian_phone': '9111122222',
              'role': 'professional',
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
        await Supabase.instance.client.auth.setInitialSession(
          jsonEncode({
            'access_token': jwtFor('admin-1', 'sess-admin-1'),
            'token_type': 'bearer',
            'user': {'id': 'admin-1'},
          }),
        );
      });

      final bus = AdminActionsBus.forTesting(
        subscribeTimeout: const Duration(milliseconds: 50),
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: ManageUsersScreen(
              adminActionsBus: bus,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await waitForText(tester, 'Asha Devi');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );

        final scope = StudentReadCache.scopeFor(
          Supabase.instance.client.auth.currentSession,
        )!;
        expect(api.records[scope]?['manage_users_snapshot'], hasLength(1));
        expect(api.records[scope]?['manage_users_residents'], hasLength(2));

        // Search via multi-token FTS5 query ('vikram professional').
        await tester.enterText(
          find.byType(TextField).first,
          'vikram professional',
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Vikram Seth'), findsOneWidget);
        expect(find.text('Asha Devi'), findsNothing);

        // Cold-start offline restores cached snapshot with banner and disabled deletes.
        failNetwork = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: ManageUsersScreen(
              adminActionsBus: bus,
              offlineSyncService: offlineService,
            ),
          ),
        );
        await waitForText(
          tester,
          'Showing saved offline snapshot. Refresh when online before making changes.',
        );
        expect(find.text('Asha Devi'), findsOneWidget);
        expect(find.text('Vikram Seth'), findsOneWidget);
        final ashaDelete = tester.widget<IconButton>(
          find.ancestor(
            of: find.byTooltip('Delete Asha Devi'),
            matching: find.byType(IconButton),
          ),
        );
        expect(ashaDelete.onPressed, isNull);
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
    'cached visibleUsers updates on search, clear, and unrelated theme rebuilds',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 950));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final transport = MockClient((request) async {
        if (request.url.path.endsWith('/profiles')) {
          return http.Response(
            jsonEncode([
              {
                'id': 'u-1',
                'name': 'Asha Devi',
                'phone': '9876543210',
                'guardian_phone': '9123456789',
                'role': 'student',
              },
              {
                'id': 'u-2',
                'name': 'Vikram Seth',
                'phone': '9000011111',
                'guardian_phone': '9000022222',
                'role': 'professional',
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(jsonEncode(<Object>[]), 200);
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
              home: ManageUsersScreen(adminActionsBus: bus),
            ),
          ),
        );
        await waitForText(tester, 'Asha Devi');
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<CustomScrollView>(find.byType(CustomScrollView))
              .semanticChildCount,
          2,
        );

        await tester.enterText(find.byType(TextField).first, 'Vikram');
        await tester.pumpAndSettle();
        expect(find.text('Vikram Seth'), findsOneWidget);
        expect(find.text('Asha Devi'), findsNothing);
        expect(
          tester
              .widget<CustomScrollView>(find.byType(CustomScrollView))
              .semanticChildCount,
          1,
        );

        // Unrelated rebuild keeps filtered view intact.
        themeMode.value = ThemeMode.dark;
        await tester.pumpAndSettle();
        expect(find.text('Vikram Seth'), findsOneWidget);
        expect(find.text('Asha Devi'), findsNothing);

        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        expect(find.text('Asha Devi'), findsOneWidget);
        expect(
          tester
              .widget<CustomScrollView>(find.byType(CustomScrollView))
              .semanticChildCount,
          2,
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

class _UsersMemoryStorage extends FlutterSecureStorage {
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

class _UsersOfflineRustApi implements HostelRustApi {
  final Map<String, Map<String, List<OfflineRecordInput>>> records = {};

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
      list.removeWhere((item) => item.id == row.id);
      list.add(row);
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
    final list = records[scope]?[collection] ?? const [];
    final tokens = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    return list
        .where((item) {
          final text = item.searchText.toLowerCase();
          return tokens.every(text.contains);
        })
        .take(limit)
        .map(
          (item) => OfflineRecordHit(
            id: item.id,
            payloadJson: item.payloadJson,
            updatedAtMs: item.updatedAtMs,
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
    for (final item
        in records[scope]?[collection] ?? const <OfflineRecordInput>[]) {
      if (item.id == recordId) {
        return OfflineRecordHit(
          id: item.id,
          payloadJson: item.payloadJson,
          updatedAtMs: item.updatedAtMs,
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
    records[scope]?[collection]?.removeWhere((item) => item.id == recordId);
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
  Future<String> exportRentLedgerCsv(List<LedgerCsvRowInput> rows) async => '';
}
