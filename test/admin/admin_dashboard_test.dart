import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/admin/admin_dashboard.dart';
import 'package:hostel_admin/admin/dashboard/admin_dashboard_repository.dart';
import 'package:hostel_admin/admin/dashboard/admin_dashboard_widgets.dart';
import 'package:hostel_admin/admin/dashboard/admin_profile_screen.dart';
import 'package:hostel_admin/shared/widgets/app_state_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('formatCompactRupees handles zero, rounding, k, and L boundaries', () {
    expect(formatCompactRupees(0), '₹0');
    expect(formatCompactRupees(0.0), '₹0');
    expect(formatCompactRupees(-50), '₹0');
    expect(formatCompactRupees(double.nan), '₹0');
    expect(formatCompactRupees(850), '₹850');
    expect(formatCompactRupees(999.6), '₹1k');
    expect(formatCompactRupees(1500), '₹1.5k');
    expect(formatCompactRupees(2000), '₹2k');
    expect(formatCompactRupees(99950), '₹1L');
    expect(formatCompactRupees(125000), '₹1.25L');
  });

  test(
    'AdminDashboardRepository uses views, ilike pending, and 42703 fallback',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        httpClient: MockClient((request) async {
          requests.add(request);
          final table = request.url.pathSegments.last;
          if (request.method == 'HEAD') {
            if (table == 'profiles' &&
                (request.url.queryParameters['is_approved'] != null)) {
              return http.Response(
                '',
                400,
                headers: {'content-type': 'application/json'},
                request: request,
              );
            }
            final count = table == 'beds' ? 52 : 3;
            return http.Response(
              '',
              200,
              headers: {
                'content-type': 'application/json',
                'content-range': '0-0/$count',
              },
              request: request,
            );
          }
          if (table == 'profiles' &&
              request.url.queryParameters['is_approved'] != null) {
            return http.Response(
              jsonEncode({'code': '42703', 'message': 'no is_approved'}),
              400,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          final Object body = switch (table) {
            'occupancy_summary' => {'occupied_beds': 38},
            'today_diner_summary' => {'total_residents': 38, 'opted_out': 10},
            'current_month_rent_summary' => {
              'collected_amount': 125000,
              'pending_amount': 15000,
            },
            _ => <Object>[],
          };
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final repo = AdminDashboardRepository(client);
      final occ = await repo.fetchOccupancy();
      expect(occ.occupiedBeds, 38);
      expect(occ.totalBeds, 52);

      final diners = await repo.fetchDiners();
      expect(diners.diners, 28);
      expect(diners.optedOut, 10);

      final rent = await repo.fetchCollections();
      expect(rent.collected, 125000);
      expect(rent.pending, 15000);

      final outpasses = await repo.fetchPendingOutpasses();
      expect(outpasses, 3);
      final outpassReq = requests.firstWhere(
        (r) => r.url.pathSegments.last == 'outpasses',
      );
      expect(outpassReq.url.queryParameters['status'], 'ilike.pending');

      expect(await repo.fetchPendingApprovals(), 0);
    },
  );

  testWidgets(
    'AdminDashboard hides Broadcast tile, shows dynamic beds, exposes Profile semantics, and keeps non-home tab on profile pop',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(430, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semantics = tester.ensureSemantics();

      final transport = MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method == 'HEAD') {
          final count = switch (table) {
            'beds' => 60,
            'outpasses' => 4,
            'profiles' => 2,
            _ => 0,
          };
          return http.Response(
            '',
            200,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/$count',
            },
            request: request,
          );
        }
        final Object body = switch (table) {
          'profiles' =>
            request.url.queryParameters['select'] == 'name'
                ? {'name': 'Visagan Admin'}
                : [
                    {
                      'id': 'admin-1',
                      'name': 'Visagan Admin',
                      'phone': '9876543210',
                      'role': 'admin',
                    },
                  ],
          'occupancy_summary' => {'occupied_beds': 42},
          'today_diner_summary' => {'total_residents': 42, 'opted_out': 8},
          'current_month_rent_summary' => {
            'collected_amount': 150000,
            'pending_amount': 12000,
          },
          _ => <Object>[],
        };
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
            'user': {'id': 'admin-1', 'email': 'admin@example.com'},
          }),
        );
      });

      try {
        await tester.pumpWidget(
          const MaterialApp(home: AdminDashboardScreen()),
        );
        final loadStopwatch = Stopwatch()..start();
        while (loadStopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 100));
          final group = tester.widget<GroupedLoadStateBanner>(
            find.byType(GroupedLoadStateBanner),
          );
          if (group.states.every((s) => s.hasLoaded && !s.isLoading)) break;
        }
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('Broadcast'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == '42/60',
          ),
          findsOneWidget,
        );
        expect(find.text('18 beds available'), findsOneWidget);
        expect(find.text('2 pending verification'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Open profile and settings'),
          findsOneWidget,
        );

        // Switch to Rooms tab, open Profile, pop Profile -> stays on Rooms tab.
        await tester.tap(find.text('Rooms'));
        await tester.pumpAndSettle();
        expect(find.text('Room Matrix'), findsWidgets);

        await tester.tap(find.bySemanticsLabel('Open profile and settings'));
        await tester.pumpAndSettle();
        expect(find.byType(AdminProfileScreen), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Room Matrix'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Supabase.instance.dispose();
          transport.close();
        });
      }
    },
  );

  testWidgets(
    'AdminProfileScreen updates only name and phone via edit dialog',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final patches = <Map<String, dynamic>>[];
      var profile = <String, dynamic>{
        'id': 'admin-1',
        'name': 'Warden One',
        'phone': '9876543210',
        'role': 'admin',
      };

      final transport = MockClient((request) async {
        if (request.url.pathSegments.last == 'profiles' &&
            request.method == 'PATCH') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          patches.add(payload);
          profile = {...profile, ...payload};
          return http.Response(
            jsonEncode({'id': 'admin-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.pathSegments.last == 'profiles') {
          return http.Response(
            jsonEncode(profile),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          jsonEncode(<Object>[]),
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
            'user': {'id': 'admin-1', 'email': 'admin@example.com'},
          }),
        );
      });

      try {
        await tester.pumpWidget(const MaterialApp(home: AdminProfileScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Warden One'), findsOneWidget);

        final editBtn = find.byKey(const ValueKey('edit-profile-button'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        expect(find.text('Guardian Name'), findsNothing);
        await tester.enterText(
          find.byType(TextFormField).at(0),
          'Warden Kumar',
        );
        await tester.enterText(find.byType(TextFormField).at(1), '9000012345');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(patches, hasLength(1));
        expect(patches.single.keys.toSet(), {'name', 'phone'});
        expect(patches.single['name'], 'Warden Kumar');
        expect(find.text('Warden Kumar'), findsOneWidget);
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

  testWidgets(
    'AdminProfileScreen updates only name and phone via edit dialog',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final patches = <Map<String, dynamic>>[];
      var profile = <String, dynamic>{
        'id': 'admin-1',
        'name': 'Warden One',
        'phone': '9876543210',
        'role': 'admin',
      };

      final transport = MockClient((request) async {
        if (request.url.pathSegments.last == 'profiles' &&
            request.method == 'PATCH') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          patches.add(payload);
          profile = {...profile, ...payload};
          return http.Response(
            jsonEncode({'id': 'admin-1'}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.pathSegments.last == 'profiles') {
          return http.Response(
            jsonEncode(profile),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          jsonEncode(<Object>[]),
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
            'user': {'id': 'admin-1', 'email': 'admin@example.com'},
          }),
        );
      });

      try {
        await tester.pumpWidget(const MaterialApp(home: AdminProfileScreen()));
        await tester.pumpAndSettle();
        expect(find.text('Warden One'), findsOneWidget);

        final editBtn = find.byKey(const ValueKey('edit-profile-button'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        expect(find.text('Guardian Name'), findsNothing);
        await tester.enterText(
          find.byType(TextFormField).at(0),
          'Warden Kumar',
        );
        await tester.enterText(find.byType(TextFormField).at(1), '9000012345');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(patches, hasLength(1));
        expect(patches.single.keys.toSet(), {'name', 'phone'});
        expect(patches.single['name'], 'Warden Kumar');
        expect(find.text('Warden Kumar'), findsOneWidget);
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
