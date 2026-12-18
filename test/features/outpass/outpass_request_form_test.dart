import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/outpass_form_sections.dart';
import 'package:hostel_admin/features/outpass/outpass_request_form.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = 'resident-form-1';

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

  Future<MockClient> initSupabase(
    WidgetTester tester,
    Future<http.Response> Function(http.Request) respond,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final transport = MockClient(respond);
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

  Future<void> disposeSupabase(
    WidgetTester tester,
    MockClient transport,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      transport.close();
    });
  }

  tearDown(TimeService.resetForTesting);

  testWidgets(
    'Emergency default departure uses now + 1 min so :40s delay still submits',
    (tester) async {
      // 14:05:45 IST -> 08:35:45 UTC
      var fakeUtc = DateTime.utc(2026, 10, 12, 8, 35, 45);
      TimeService.configureForTesting(clock: () => fakeUtc);

      Map<String, dynamic>? insertedBody;
      var submitted = false;
      final transport = await initSupabase(tester, (request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/outpasses')) {
          insertedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return jsonResponse(request, <Object>[]);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () => submitted = true,
                ),
              ),
            ),
          ),
        );

        await tester.ensureVisible(find.text('Emergency'));
        await tester.tap(find.text('Emergency'));
        await tester.pumpAndSettle();

        // Simulate 45 seconds spent filling destination after selecting Emergency.
        fakeUtc = fakeUtc.add(const Duration(seconds: 45));
        await tester.enterText(find.byType(TextField).first, 'Apollo Hospital');
        await tester.pump();

        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.tap(find.text('Submit Outpass Request'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(submitted, isTrue);
        expect(insertedBody, isNotNull);
        expect(insertedBody!['departure_time'], '2026-10-12T08:36:00.000Z');
        expect(insertedBody!['return_time'], '2026-10-12T12:36:00.000Z');
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'Today 9 PM preset handles post-9 PM cutoff and evening date picker avoids jump-back',
    (tester) async {
      // 21:45 IST -> 16:15 UTC
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 16, 15),
      );
      final transport = await initSupabase(
        tester,
        (request) async => jsonResponse(request, <Object>[]),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );

        final presetFinder = find.textContaining('9 PM');
        await tester.ensureVisible(presetFinder);
        await tester.tap(presetFinder);
        await tester.pumpAndSettle();

        expect(find.text('Return must be after departure'), findsNothing);
        expect(find.text('12h'), findsOneWidget);

        // Evening date picker must open cleanly on Oct 13 without jumping back.
        await tester.ensureVisible(find.text('Tue, 13 Oct').first);
        await tester.tap(find.text('Tue, 13 Oct').first);
        await tester.pumpAndSettle();
        expect(find.text('Tue, Oct 13'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('Tue, 13 Oct'), findsWidgets);

        // At 20:44 IST (15:14 UTC), Today 9 PM remains available (20:45 -> 21:00 = 15m).
        TimeService.configureForTesting(
          clock: () => DateTime.utc(2026, 10, 12, 15, 14),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  key: const ValueKey('pre-cutoff-form'),
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        final todayPreset = find.text('⚡ Today 9 PM');
        expect(todayPreset, findsOneWidget);
        await tester.ensureVisible(todayPreset);
        await tester.tap(todayPreset);
        await tester.pumpAndSettle();
        expect(find.text('15m'), findsOneWidget);

        // At 20:50 IST (15:20 UTC), rounded departure hits 21:00 so it avoids 0m and advances to Tomorrow 9 PM.
        TimeService.configureForTesting(
          clock: () => DateTime.utc(2026, 10, 12, 15, 20),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  key: const ValueKey('cutoff-form'),
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        final tomorrowPreset = find.text('⚡ Tomorrow 9 PM');
        expect(tomorrowPreset, findsOneWidget);
        await tester.ensureVisible(tomorrowPreset);
        await tester.tap(tomorrowPreset);
        await tester.pumpAndSettle();
        expect(find.text('12h'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'didUpdateWidget refreshes smart defaults when activePass clears',
    (tester) async {
      // 10:00 IST -> 04:30 UTC (Day Out default departure = 10:30 AM)
      var fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
      TimeService.configureForTesting(clock: () => fakeUtc);
      final transport = await initSupabase(
        tester,
        (request) async => jsonResponse(request, <Object>[]),
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  activePass: const {
                    'id': 'pass-1',
                    'status': 'pending',
                    'destination': 'Home',
                  },
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );

        // Time advances to 15:00 IST -> 09:30 UTC (Day Out default departure = 3:30 PM)
        fakeUtc = DateTime.utc(2026, 10, 12, 9, 30);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  activePass: null,
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('3:30 PM'), findsWidgets);
        expect(find.text('10:30 AM'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'blocked state disables null-id withdraw and re-checks enabled after dialog',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      var patchCalls = 0;
      final transport = await initSupabase(tester, (request) async {
        if (request.method == 'PATCH') patchCalls++;
        return jsonResponse(request, {'id': 'pass-1'});
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: NewOutpassRequestForm(
                profile: const {'name': 'Resident', 'room_no': '101'},
                activePass: const {
                  'id': null,
                  'status': 'pending',
                  'destination': 'Home',
                },
                onSubmitted: () {},
              ),
            ),
          ),
        );
        final withdrawBtn = find.widgetWithText(
          TextButton,
          'Cancel & Withdraw Request',
        );
        expect(tester.widget<TextButton>(withdrawBtn).onPressed, isNull);

        // Now provide a real ID, open confirm dialog, disable widget before confirming.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: NewOutpassRequestForm(
                profile: const {'name': 'Resident', 'room_no': '101'},
                enabled: true,
                activePass: const {
                  'id': 'pass-1',
                  'status': 'pending',
                  'destination': 'Home',
                },
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.tap(find.text('Cancel & Withdraw Request'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: NewOutpassRequestForm(
                profile: const {'name': 'Resident', 'room_no': '101'},
                enabled: false,
                activePass: const {
                  'id': 'pass-1',
                  'status': 'pending',
                  'destination': 'Home',
                },
                onSubmitted: () {},
              ),
            ),
          ),
        );
        await tester.tap(find.text('Withdraw'));
        await tester.pumpAndSettle();

        expect(patchCalls, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'exposes leave-type/date semantics and renders without overflow at 320px 2.0x in dark mode',
    (tester) async {
      TimeService.configureForTesting(
        clock: () => DateTime.utc(2026, 10, 12, 4, 30),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final previousDark = isBlackAndWhiteTheme.value;
      isBlackAndWhiteTheme.value = false;
      addTearDown(() => isBlackAndWhiteTheme.value = previousDark);

      final transport = await initSupabase(
        tester,
        (request) async => jsonResponse(request, <Object>[]),
      );
      final semantics = tester.ensureSemantics();
      final errors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
        previousOnError?.call(details);
      };

      try {
        final dayOutFinder = find.descendant(
          of: find.byType(OutpassLeaveTypeSelector),
          matching: find.text('Day Out'),
        );
        final nightOutFinder = find.descendant(
          of: find.byType(OutpassLeaveTypeSelector),
          matching: find.text('Night Out'),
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
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scoped AppPalette dark colors resolve even when static ThemeColors.isDark is false.
        final sectionTitle = tester.widget<Text>(
          find.text('Select Leave Type'),
        );
        expect(sectionTitle.style?.color, AppPalette.dark.ink900);

        final dayOutSemantics = tester
            .getSemantics(dayOutFinder)
            .getSemanticsData();
        final nightOutSemantics = tester
            .getSemantics(nightOutFinder)
            .getSemanticsData();
        expect(dayOutSemantics.flagsCollection.isButton, isTrue);
        expect(dayOutSemantics.flagsCollection.isSelected, Tristate.isTrue);
        expect(
          dayOutSemantics.flagsCollection.isInMutuallyExclusiveGroup,
          isTrue,
        );
        expect(nightOutSemantics.flagsCollection.isSelected, Tristate.isFalse);

        expect(
          find.bySemanticsLabel(RegExp(r'^Departure date,')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(RegExp(r'^Departure time,')),
          findsOneWidget,
        );

        // Also check blocked card at 320px / 2.0x text scale.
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
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  activePass: const {
                    'id': 'blocked-1',
                    'status': 'pending',
                    'leave_type': 'Late Curfew',
                    'destination': 'Central Library Building',
                    'departure_time': '2026-10-12T10:00:00Z',
                    'return_time': '2026-10-12T16:30:00Z',
                  },
                  onSubmitted: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(errors, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        FlutterError.onError = previousOnError;
        semantics.dispose();
        await disposeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'validates blank destination, stale departure cutoff, and server-side active pass block without POSTing',
    (tester) async {
      // 10:00 IST -> 04:30 UTC (Day Out default departure = 10:30 IST / 05:00 UTC)
      var fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
      TimeService.configureForTesting(clock: () => fakeUtc);

      var postCalls = 0;
      var activeCheckRows = <Map<String, dynamic>>[];
      var onSubmittedCalled = 0;
      final transport = await initSupabase(tester, (request) async {
        if (request.method == 'POST') {
          postCalls++;
          return jsonResponse(request, <Object>[]);
        }
        if (request.url.path.endsWith('/outpasses')) {
          return jsonResponse(request, activeCheckRows);
        }
        return jsonResponse(request, <Object>[]);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: NewOutpassRequestForm(
                  profile: const {'name': 'Resident', 'room_no': '101'},
                  onSubmitted: () => onSubmittedCalled++,
                ),
              ),
            ),
          ),
        );

        // 1) Whitespace-only destination shows SnackBar and skips network.
        await tester.enterText(find.byType(TextField).first, '   ');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.pump();
        await tester.tap(find.text('Submit Outpass Request'));
        await tester.pump();
        expect(find.text('Please specify your destination'), findsOneWidget);
        expect(postCalls, 0);

        ScaffoldMessenger.of(tester.element(find.byType(NewOutpassRequestForm)))
            .clearSnackBars();
        await tester.pump();

        // 2) Valid destination but clock advances past departure - 1m -> past cutoff error.
        await tester.ensureVisible(find.byType(TextField).first);
        await tester.pump();
        await tester.enterText(find.byType(TextField).first, 'Library');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        fakeUtc = DateTime.utc(2026, 10, 12, 5, 2); // 10:32 IST > 10:30 + 1m
        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.pump();
        await tester.tap(find.text('Submit Outpass Request'));
        await tester.pump();
        expect(
          find.text('Choose a future departure and a later return time'),
          findsOneWidget,
        );
        expect(postCalls, 0);

        ScaffoldMessenger.of(tester.element(find.byType(NewOutpassRequestForm)))
            .clearSnackBars();
        await tester.pump();

        // 3) Future departure, but server active pass check returns a row -> blocks POST & calls onSubmitted.
        fakeUtc = DateTime.utc(2026, 10, 12, 4, 30);
        activeCheckRows = [
          {'id': 'existing-pass', 'status': 'pending'},
        ];
        await tester.ensureVisible(find.text('Submit Outpass Request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Submit Outpass Request'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'You already have an active outpass. Only one pass is allowed at a time.',
          ),
          findsOneWidget,
        );
        expect(postCalls, 0);
        expect(onSubmittedCalled, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeSupabase(tester, transport);
      }
    },
  );
}
