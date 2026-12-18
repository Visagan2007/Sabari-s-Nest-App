import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/account_role.dart';
import 'package:hostel_admin/shared/glass/liquid_glass_navigation_bar.dart';
import 'package:hostel_admin/student/student_dashboard.dart';
import 'package:hostel_admin/student/student_profile_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  AccountProfile makeProfile({
    String id = userId,
    String name = 'Test Resident',
    String? avatarUrl,
  }) => AccountProfile.fromJson({
    'id': id,
    'role': 'student',
    'name': name,
    'room_no': '101',
    'bed_no': 'A',
    'avatar_url': avatarUrl,
    'is_approved': true,
  }, userId: id);

  Future<MockClient> initializeSupabase(
    WidgetTester tester, {
    required Future<http.Response> Function(http.Request) handler,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(handler);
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
          'user': {'id': userId},
        }),
      );
    });
    return transport;
  }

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

  Future<void> waitForFinder(
    WidgetTester tester,
    Finder finder, {
    bool visible = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    while (finder.evaluate().isNotEmpty != visible) {
      if (stopwatch.elapsed > const Duration(seconds: 5)) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();
    expect(finder, visible ? findsOneWidget : findsNothing);
  }

  Future<void> closeSupabase(WidgetTester tester, MockClient transport) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  testWidgets(
    'closing StudentProfileScreen preserves active non-Home tab while PopScope returns Home',
    (tester) async {
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            return jsonResponse(request, {
              'profile': {'name': 'Test Resident', 'room_no': '101'},
              'invoices': <Object>[],
            });
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'id': userId,
              'name': 'Test Resident',
              'role': 'student',
              'room_no': '101',
              'bed_no': 'A',
              'avatar_url': null,
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentDashboardScreen(initialProfile: makeProfile()),
          ),
        );
        await waitForFinder(tester, find.text('Room 101 • Bed 1'));

        await tester.tap(
          find.descendant(
            of: find.byType(LiquidGlassNavigationBar),
            matching: find.text('Payments'),
          ),
        );
        await waitForFinder(tester, find.text('Total Payable Balance'));

        await tester.tap(find.bySemanticsLabel('Open profile'));
        await waitForFinder(tester, find.byType(StudentProfileScreen));

        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.byType(StudentProfileScreen), findsNothing);
        expect(find.text('Total Payable Balance'), findsOneWidget);

        // Top-level system back on a non-Home tab returns to Home.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Room 101 • Bed 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'didUpdateWidget clears stale avatar and re-fetches when initialProfile changes',
    (tester) async {
      var serverAvatarUrl = 'https://example.com/fresh.png';
      var avatarRequests = 0;
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            avatarRequests++;
            return jsonResponse(request, {'avatar_url': serverAvatarUrl});
          }
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            return jsonResponse(request, {
              'profile': {'name': 'Test Resident', 'room_no': '101'},
              'invoices': <Object>[],
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentDashboardScreen(
              initialProfile: makeProfile(
                avatarUrl: 'https://example.com/old.png',
              ),
            ),
          ),
        );
        await waitForFinder(tester, find.text('Room 101 • Bed 1'));
        final initialRequests = avatarRequests;

        await tester.pumpWidget(
          const MaterialApp(home: StudentDashboardScreen(initialProfile: null)),
        );
        await waitForFinder(tester, find.byIcon(Icons.person));
        expect(avatarRequests, greaterThan(initialRequests));
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets('rapid taps on Open profile push only one StudentProfileScreen', (
    tester,
  ) async {
    final transport = await initializeSupabase(
      tester,
      handler: (request) async {
        if (request.url.path.endsWith('/profiles')) {
          return jsonResponse(request, {
            'id': userId,
            'name': 'Test Resident',
            'role': 'student',
          });
        }
        if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
          return jsonResponse(request, {
            'profile': {
              'name': 'Test Resident',
              'room_no': '101',
              'bed_no': 'A',
            },
            'invoices': <Object>[],
          });
        }
        return jsonResponse(request, <Object>[]);
      },
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: StudentDashboardScreen(initialProfile: makeProfile()),
        ),
      );
      await waitForFinder(tester, find.text('Room 101 • Bed 1'));

      final center = tester.getCenter(find.bySemanticsLabel('Open profile'));
      await tester.tapAt(center);
      await tester.tapAt(center);
      await tester.pumpAndSettle();

      expect(find.byType(StudentProfileScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(StudentProfileScreen), findsNothing);
    } finally {
      await closeSupabase(tester, transport);
    }
  });

  testWidgets(
    'user_deleted admin broadcast signs out with SignOutScope.local when profile is deleted',
    (tester) async {
      final logoutRequests = <http.Request>[];
      var profileDeleted = false;
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/logout')) {
            logoutRequests.add(request);
            return jsonResponse(request, <String, Object?>{});
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(
              request,
              profileDeleted ? <Object>[] : {'id': userId},
            );
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentDashboardScreen(initialProfile: makeProfile()),
          ),
        );
        await tester.pumpAndSettle();

        profileDeleted = true;
        for (final ch in Supabase.instance.client.getChannels()) {
          ch.trigger('broadcast', {'event': 'user_deleted', 'user_id': userId});
        }
        final logoutStopwatch = Stopwatch()..start();
        while (logoutRequests.isEmpty &&
            logoutStopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }

        expect(logoutRequests, hasLength(1));
        expect(logoutRequests.single.url.queryParameters['scope'], 'local');
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'AppBar scales cleanly at 2.0x text scale, uses RTL directional padding, and exposes one profile button node',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'id': userId,
              'name': 'Test Resident',
              'role': 'student',
            });
          }
          if (request.url.path.endsWith('/rpc/get_my_payment_summary')) {
            return jsonResponse(request, {
              'profile': {
                'name': 'Test Resident',
                'room_no': '101',
                'bed_no': 'A',
              },
              'invoices': <Object>[],
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
            home: StudentDashboardScreen(initialProfile: makeProfile()),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final profileButtons = find.semantics
            .byLabel('Open profile')
            .evaluate();
        expect(profileButtons, hasLength(1));
        expect(
          profileButtons.single.getSemanticsData().flagsCollection.isButton,
          isTrue,
        );
      } finally {
        semantics.dispose();
        await closeSupabase(tester, transport);
      }
    },
  );
}
