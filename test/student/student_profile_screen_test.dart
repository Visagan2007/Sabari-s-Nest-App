import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crop_image/crop_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/native/hostel_rust_bridge.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:hostel_admin/core/theme/app_theme.dart';
import 'package:hostel_admin/features/outpass/digital_id_token_service.dart';
import 'package:hostel_admin/shared/widgets/barcode_painter.dart';
import 'package:hostel_admin/student/profile/profile_digital_id_card.dart';
import 'package:hostel_admin/student/student_profile_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const userId = 'resident-1';

  tearDown(() => HostelRustBridge.overrideForTesting(null));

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
          'user': {'id': userId, 'email': 'ananya@example.com'},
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

  Future<Uint8List> createTestPngBytes(WidgetTester tester) async {
    late Uint8List bytes;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 16, 16),
        Paint()..color = const Color(0xFF3A655B),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      bytes = data!.buffer.asUint8List();
    });
    return bytes;
  }

  testWidgets(
    'didChangeDependencies binds RefreshCoordinator so connectivity recovery refreshes profile',
    (tester) async {
      final changes = StreamController<List<ConnectivityResult>>.broadcast(
        sync: true,
      );
      final connectivity = AppConnectivity(
        check: () async => [ConnectivityResult.wifi],
        changes: changes.stream,
      );
      var profileFetches = 0;
      var currentName = 'Initial Resident';

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            profileFetches++;
            return jsonResponse(request, {
              'name': currentName,
              'role': 'student',
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: connectivity,
              child: const StudentProfileScreen(),
            ),
          ),
        );
        await waitForFinder(tester, find.text('Initial Resident'));
        final initialFetches = profileFetches;

        changes.add([ConnectivityResult.none]);
        await tester.pump();
        currentName = 'Recovered Resident';
        changes.add([ConnectivityResult.wifi]);
        await tester.pump();
        // RefreshCoordinator debounces for 300ms.
        await tester.pump(const Duration(milliseconds: 350));
        await waitForFinder(tester, find.text('Recovered Resident'));

        expect(profileFetches, greaterThan(initialFetches));
      } finally {
        await closeSupabase(tester, transport);
        connectivity.dispose();
        await changes.close();
      }
    },
  );

  testWidgets(
    'removeAvatar clears DB avatar_url and removes file from Storage',
    (tester) async {
      final storageDeletes = <http.Request>[];
      var avatarUrl = 'https://example.com/resident-1_avatar.png';
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            avatarUrl = '';
            return jsonResponse(request, {'id': userId});
          }
          if (request.url.path.endsWith('/storage/v1/object/avatars') &&
              request.method == 'DELETE') {
            storageDeletes.add(request);
            return jsonResponse(request, [
              {'name': '${userId}_avatar.png'},
              {'name': '${userId}_avatar_thumb.png'},
            ]);
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'avatar_url': avatarUrl.isEmpty ? null : avatarUrl,
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Ananya'));

        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove Photo'));
        await tester.pumpAndSettle();

        expect(storageDeletes, hasLength(1));
        final body =
            jsonDecode(storageDeletes.single.body) as Map<String, dynamic>;
        expect(body['prefixes'], [
          '${userId}_avatar.png',
          '${userId}_avatar_thumb.png',
        ]);
        expect(find.text('Profile photo removed.'), findsOneWidget);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'handles malformed rent amount, empty room/bed, lowercase floor, invalid phone WhatsApp, Wi-Fi copy, and unified curfew',
    (tester) async {
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'room_no': '   ',
              'bed_no': '   ',
              'phone': '123',
              'institution': 'Anna University',
            });
          }
          if (request.url.path.endsWith('/rent_ledger')) {
            return jsonResponse(request, {'amount_due': 'bad-amount'});
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: const StudentProfileScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));

        // Malformed rent amount safely falls back to 'Not recorded' instead of crashing.
        expect(find.text('Not recorded'), findsWidgets);
        // Empty room_no / bed_no does not show Floor badge or blank room text.
        expect(find.text('Room not assigned'), findsOneWidget);
        expect(find.text('1st Floor'), findsNothing);
        // Invalid phone hides WhatsApp badge.
        expect(find.text('WhatsApp'), findsNothing);
        // Unconfigured Wi-Fi hides Copy button and explains desk lookup.
        expect(find.text('Copy'), findsNothing);
        expect(find.textContaining('warden'), findsWidgets);

        // Digital ID button is an enabled ElevatedButton (not onPressed: null).
        final digitalIdButton = tester.widget<ElevatedButton>(
          find.ancestor(
            of: find.text('View Resident Digital ID Pass'),
            matching: find.byType(ElevatedButton),
          ),
        );
        expect(digitalIdButton.onPressed, isNotNull);

        await tester.ensureVisible(find.text('View Resident Digital ID Pass'));
        await tester.tap(find.text('View Resident Digital ID Pass'));
        await tester.pumpAndSettle();
        expect(find.text('Curfew Window: 9:30 PM'), findsOneWidget);
        expect(find.textContaining('09:30 PM'), findsNothing);

        // Footer uses palette.ink500 for readable contrast.
        final footer = tester.widget<Text>(
          find.textContaining('Resident Companion'),
        );
        expect(footer.style?.color, AppPalette.dark.ink500);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'lowercase room s201 displays 2nd Floor and scales AppBar cleanly at 2.0x text scale',
    (tester) async {
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'room_no': 's201',
              'bed_no': '02',
              'phone': '9876543210',
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const StudentProfileScreen(),
          ),
        );
        await waitForFinder(tester, find.text('Room s201 • Bed 2'));
        expect(find.text('2nd Floor'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'isSigningOut stays false while confirmation dialog is open and uses SignOutScope.local',
    (tester) async {
      final logoutRequests = <http.Request>[];
      final logoutGate = Completer<void>();
      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/logout')) {
            logoutRequests.add(request);
            await logoutGate.future;
            return jsonResponse(request, <String, Object?>{});
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {'name': 'Ananya', 'role': 'student'});
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Ananya'));

        final logoutBtnFinder = find.ancestor(
          of: find.text('Log Out from Device'),
          matching: find.byType(ElevatedButton),
        );
        expect(
          tester.widget<ElevatedButton>(logoutBtnFinder).onPressed,
          isNotNull,
        );

        await tester.ensureVisible(find.text('Log Out from Device'));
        await tester.tap(find.text('Log Out from Device'));
        await tester.pumpAndSettle();

        // While confirmation dialog is open, button must NOT say 'Logging out…'.
        expect(find.text('Confirm Logout'), findsOneWidget);
        expect(find.text('Logging out…'), findsNothing);
        expect(find.text('Log Out from Device'), findsOneWidget);

        await tester.tap(find.text('Log Out'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Logging out…'), findsOneWidget);

        logoutGate.complete();
        await waitForFinder(tester, find.text('Log Out from Device'));
        expect(logoutRequests, hasLength(1));
        expect(logoutRequests.single.url.queryParameters['scope'], 'local');
      } finally {
        if (!logoutGate.isCompleted) logoutGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'crop dialog disables Crop & Upload until image loads, fits 320px, awaits MotionDialogRoute.completed, guards RefreshIndicator, and preserves uploaded avatar on refresh failure',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pngBytes = await createTestPngBytes(tester);
      final pickGate = Completer<Uint8List?>();
      final uploadGate = Completer<void>();
      var failFollowUpRead = false;
      String? savedAvatarUrl;
      var profileGetCount = 0;

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.contains('/storage/v1/object/avatars/') &&
              request.method == 'POST') {
            await uploadGate.future;
            return jsonResponse(request, {
              'Key': 'avatars/${userId}_avatar.png',
            });
          }
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            savedAvatarUrl = body['avatar_url'] as String?;
            return jsonResponse(request, {'id': userId});
          }
          if (request.url.path.endsWith('/profiles')) {
            profileGetCount++;
            if (failFollowUpRead) {
              return jsonResponse(request, {
                'code': '503',
                'message': 'unavailable',
              }, status: 503);
            }
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'avatar_url': savedAvatarUrl,
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentProfileScreen(pickAvatarBytes: () => pickGate.future),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));

        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change Photo'));
        await tester.pump();

        // While avatar workflow is active, RefreshIndicator must be disabled.
        final getsDuringPick = profileGetCount;
        await tester.fling(
          find.byType(SingleChildScrollView),
          const Offset(0, 400),
          1000,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(profileGetCount, getsDuringPick);

        // Deliver image bytes to open the crop dialog.
        pickGate.complete(pngBytes);
        await tester.pump();
        await tester.pump();

        // Before CropImage decodes the bitmap, Crop & Upload is disabled.
        expect(find.byType(CropImage), findsOneWidget);
        final cropWidget = tester.widget<CropImage>(find.byType(CropImage));
        final cropBtnFinder = find.ancestor(
          of: find.text('Crop & Upload'),
          matching: find.byType(ElevatedButton),
        );
        if (cropWidget.controller?.getImage() == null) {
          expect(
            tester.widget<ElevatedButton>(cropBtnFinder).onPressed,
            isNull,
          );
        }

        // Let Image.memory decode and enable Crop & Upload.
        final decodeStopwatch = Stopwatch()..start();
        while (tester.widget<ElevatedButton>(cropBtnFinder).onPressed == null &&
            decodeStopwatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(
          tester.widget<ElevatedButton>(cropBtnFinder).onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);

        failFollowUpRead = true;
        await tester.tap(cropBtnFinder);
        // Pump through cropping + route exit animation without premature CropController disposal.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        uploadGate.complete();
        await waitForFinder(tester, find.text('Profile photo saved.'));
        expect(
          find.textContaining('Service temporarily unavailable'),
          findsOneWidget,
        );

        // Cache-busting uses Uri.replace cleanly (`?t=...`).
        expect(savedAvatarUrl, isNotNull);
        final uri = Uri.parse(savedAvatarUrl!);
        expect(uri.queryParameters['t'], isNotEmpty);

        // Even though the follow-up GET /profiles returned 503, View Photo
        // remains available because _profile was updated safely in-place.
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        expect(find.text('View Photo'), findsOneWidget);
        await tester.tap(find.text('View Photo'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Close photo'), findsOneWidget);
        await tester.tap(find.byTooltip('Close photo'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        if (!pickGate.isCompleted) pickGate.complete(null);
        if (!uploadGate.isCompleted) uploadGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'removeAvatar aborts before Storage remove and post-remove refresh on sign-out, and loadProfile reports errors via reportAppError',
    (tester) async {
      final previousTelemetry = appErrorTelemetry;
      final diagnostics = <AppErrorDiagnostic>[];
      appErrorTelemetry = diagnostics.add;
      addTearDown(() => appErrorTelemetry = previousTelemetry);

      final patchGate = Completer<void>();
      final storageStarted = Completer<void>();
      final storageGate = Completer<void>();
      var failProfileLoad = false;
      var storageDeleteCount = 0;
      var profileFetchCount = 0;

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            if (!patchGate.isCompleted) {
              await patchGate.future;
            }
            return jsonResponse(request, {'id': userId});
          }
          if (request.url.path.endsWith('/storage/v1/object/avatars') &&
              request.method == 'DELETE') {
            storageDeleteCount++;
            if (!storageStarted.isCompleted) {
              storageStarted.complete();
            }
            await storageGate.future;
            return jsonResponse(request, [
              {'name': '${userId}_avatar.png'},
              {'name': '${userId}_avatar_thumb.png'},
            ]);
          }
          if (request.url.path.endsWith('/profiles')) {
            profileFetchCount++;
            if (failProfileLoad) {
              return jsonResponse(request, {
                'code': '503',
                'message': 'unavailable',
              }, status: 503);
            }
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'avatar_url': 'https://example.com/resident-1_avatar.png',
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );
      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Ananya'));

        // 1) Sign out while DB PATCH is in flight -> storage.remove must NOT execute.
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove Photo'));
        await tester.pump();
        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        final fetchesBeforePatchDone = profileFetchCount;
        patchGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(storageDeleteCount, 0);
        expect(profileFetchCount, fetchesBeforePatchDone);
        expect(find.text('Profile photo removed.'), findsNothing);

        // 2) Re-authenticate and verify sign-out during storage.remove aborts post-remove _fetchProfile.
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token-2',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': 'ananya@example.com'},
            }),
          ),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Ananya'));

        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove Photo'));
        await tester.runAsync(
          () => storageStarted.future.timeout(const Duration(seconds: 2)),
        );
        final fetchesBeforeStorageDone = profileFetchCount;
        await tester.runAsync(
          () =>
              Supabase.instance.client.auth.signOut(scope: SignOutScope.local),
        );
        storageGate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(storageDeleteCount, 1);
        expect(profileFetchCount, fetchesBeforeStorageDone);
        expect(find.text('Profile photo removed.'), findsNothing);

        // 3) Re-authenticate and trigger profile load failure to verify reportAppError telemetry.
        await tester.runAsync(
          () => Supabase.instance.client.auth.setInitialSession(
            jsonEncode({
              'access_token': 'test-session-token-3',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': 'ananya@example.com'},
            }),
          ),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Ananya'));

        failProfileLoad = true;
        final scrollable = find.byType(SingleChildScrollView).first;
        await tester.fling(scrollable, const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(
          diagnostics.any((d) => d.source == 'student.profile_load'),
          isTrue,
        );
      } finally {
        if (!patchGate.isCompleted) patchGate.complete();
        if (!storageGate.isCompleted) storageGate.complete();
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'StudentProfileScreen displays guardian contact and saves self-edited contact fields safely',
    (tester) async {
      final patches = <Map<String, dynamic>>[];
      var profile = <String, dynamic>{
        'name': 'Kavya Nair',
        'phone': '9876543210',
        'institution': 'PSG Tech',
        'guardian_name': 'Rajan Nair',
        'guardian_phone': '9123456780',
        'role': 'student',
      };

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            patches.add(payload);
            profile = {...profile, ...payload};
            return jsonResponse(request, {'id': userId});
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, profile);
          }
          return jsonResponse(request, <Object>[]);
        },
      );

      try {
        await tester.pumpWidget(
          const MaterialApp(home: StudentProfileScreen()),
        );
        await waitForFinder(tester, find.text('Kavya Nair'));
        expect(find.text('Rajan Nair'), findsOneWidget);

        final editBtn = find.byKey(const ValueKey('edit-profile-button'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).at(0), 'Kavya N');
        await tester.enterText(find.byType(TextFormField).at(1), '9876501234');
        await tester.enterText(find.byType(TextFormField).at(2), 'NIT Trichy');
        await tester.enterText(find.byType(TextFormField).at(3), 'Meera Nair');
        await tester.enterText(find.byType(TextFormField).at(4), '9123450001');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(patches, hasLength(1));
        expect(patches.single.keys.toSet(), {
          'name',
          'phone',
          'institution',
          'guardian_name',
          'guardian_phone',
        });
        expect(patches.single['name'], 'Kavya N');
        expect(find.text('Kavya N'), findsOneWidget);
        expect(find.text('Meera Nair'), findsOneWidget);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'StudentProfileScreen optimizes raw RGBA avatar via Rust bridge, uploads thumb in parallel, and handles fallbacks',
    (tester) async {
      final pngBytes = await createTestPngBytes(tester);
      final optimizedFullMarker = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        1,
        2,
        3,
        4,
      ]);
      final optimizedThumbMarker = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        5,
        6,
      ]);
      final uploads = <String, Uint8List>{};
      final uploadedHeaders = <String, String>{};
      final patchedAvatarUrls = <String>[];
      var bridgeCalls = 0;
      var shouldThrow = false;
      var failThumbUpload = false;
      int? lastWidth;
      int? lastHeight;
      int? lastRgbaLen;

      HostelRustBridge.overrideForTesting(
        _FakeAvatarBridge(
          onOptimizeRgba: (rgbaBytes, width, height, maxDim, thumbDim) async {
            bridgeCalls++;
            lastWidth = width;
            lastHeight = height;
            lastRgbaLen = rgbaBytes.length;
            expect(maxDim, 512);
            expect(thumbDim, 128);
            expect(rgbaBytes.length, width * height * 4);
            if (shouldThrow) throw StateError('corrupt image');
            return AvatarAssetPair(
              fullPng: optimizedFullMarker,
              thumbPng: optimizedThumbMarker,
            );
          },
        ),
      );

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.contains('/storage/v1/object/avatars/') &&
              request.method == 'POST') {
            final name = request.url.pathSegments.last;
            if (failThumbUpload && name.endsWith('_avatar_thumb.png')) {
              return jsonResponse(request, {'error': 'Forbidden'}, status: 403);
            }
            final part = _extractMultipartFile(request);
            uploadedHeaders[name] = part.header;
            uploads[name] = part.bytes;
            return jsonResponse(request, {'Key': 'avatars/$name'});
          }
          if (request.url.path.endsWith('/profiles') &&
              request.method == 'PATCH') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchedAvatarUrls.add(body['avatar_url'] as String);
            return jsonResponse(request, {'id': userId});
          }
          if (request.url.path.endsWith('/profiles')) {
            return jsonResponse(request, {'name': 'Ananya', 'role': 'student'});
          }
          return jsonResponse(request, <Object>[]);
        },
      );

      Future<void> uploadOnce(int expectedPatches) async {
        await tester.tap(find.byType(CircleAvatar).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change Photo'));
        await tester.pump();
        await tester.pump();
        final cropBtn = find.ancestor(
          of: find.text('Crop & Upload'),
          matching: find.byType(ElevatedButton),
        );
        final watch = Stopwatch()..start();
        while (tester.widget<ElevatedButton>(cropBtn).onPressed == null &&
            watch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.tap(cropBtn);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 300));
        final patchWatch = Stopwatch()..start();
        while (patchedAvatarUrls.length < expectedPatches &&
            patchWatch.elapsed < const Duration(seconds: 5)) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await waitForFinder(tester, find.text('Profile photo saved.'));
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentProfileScreen(pickAvatarBytes: () async => pngBytes),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));

        // 1) Bridge succeeds -> uploads full & thumb in parallel and sets has_thumb=1.
        await uploadOnce(1);
        expect(bridgeCalls, 1);
        expect(lastWidth, greaterThan(0));
        expect(lastHeight, greaterThan(0));
        expect(lastRgbaLen, lastWidth! * lastHeight! * 4);
        expect(uploads.keys, {
          '${userId}_avatar.png',
          '${userId}_avatar_thumb.png',
        });
        expect(uploads['${userId}_avatar.png'], optimizedFullMarker);
        expect(uploads['${userId}_avatar_thumb.png'], optimizedThumbMarker);
        expect(
          uploadedHeaders['${userId}_avatar.png']!.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(
          uploadedHeaders['${userId}_avatar_thumb.png']!.toLowerCase(),
          contains('content-type: image/png'),
        );
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters['has_thumb'],
          '1',
        );

        uploads.clear();
        ScaffoldMessenger.of(tester.element(find.byType(StudentProfileScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // 2) Bridge succeeds, thumb upload fails (older backend RLS) -> saves URL without has_thumb.
        failThumbUpload = true;
        await uploadOnce(2);
        expect(bridgeCalls, 2);
        expect(uploads.keys, {'${userId}_avatar.png'});
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters,
          isNot(contains('has_thumb')),
        );

        uploads.clear();
        failThumbUpload = false;
        ScaffoldMessenger.of(tester.element(find.byType(StudentProfileScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // 3) Bridge throws -> falls back to Dart PNG encode, uploads full only without has_thumb.
        shouldThrow = true;
        await uploadOnce(3);
        expect(bridgeCalls, 3);
        expect(uploads.keys, {'${userId}_avatar.png'});
        expect(uploads['${userId}_avatar.png']!.sublist(0, 8), [
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
        ]);
        expect(
          Uri.parse(patchedAvatarUrls.last).queryParameters,
          isNot(contains('has_thumb')),
        );
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );

  testWidgets(
    'StudentProfileScreen passes signedToken to ProfileDigitalIdCard for approved resident and falls back when unapproved or null',
    (tester) async {
      final nowUnix = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final signedToken =
          'SN2.${base64UrlEncode(utf8.encode(jsonEncode({'v': 2, 'kind': 'id', 'sub': userId, 'kid': 'k-1', 'nbf': nowUnix - 10, 'exp': nowUnix + 86400}))).replaceAll('=', '')}.mocksig';
      var isApproved = true;
      String? profileSelect;
      final tokenHttp = MockClient(
        (req) async => http.Response(
          jsonEncode({'token': signedToken, 'kid': 'k-1'}),
          200,
        ),
      );
      addTearDown(tokenHttp.close);

      final transport = await initializeSupabase(
        tester,
        handler: (request) async {
          if (request.url.path.endsWith('/profiles')) {
            profileSelect = request.url.queryParameters['select'];
            return jsonResponse(request, {
              'name': 'Ananya',
              'role': 'student',
              'room_no': '204',
              'bed_no': '1',
              'is_approved': isApproved,
            });
          }
          return jsonResponse(request, <Object>[]);
        },
      );

      final tokenService = DigitalIdTokenService(
        httpClient: tokenHttp,
        workerBaseUrl: 'https://worker.example.com',
      );

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: StudentProfileScreen(digitalIdTokenService: tokenService),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));
        expect(profileSelect, contains('is_approved'));

        await tester.ensureVisible(find.text('View Resident Digital ID Pass'));
        await tester.tap(find.text('View Resident Digital ID Pass'));
        await tester.pumpAndSettle();

        final card = tester.widget<ProfileDigitalIdCard>(
          find.byType(ProfileDigitalIdCard),
        );
        expect(card.signedToken, signedToken);
        final qrPaint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('digital-id-qr-code')),
        );
        expect((qrPaint.painter as EncodedBarcodePainter).data, signedToken);
        expect(find.text('Tap to enlarge'), findsOneWidget);

        // Unapproved resident clears signedToken and falls back to SN-RES:<uid>.
        isApproved = false;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          MaterialApp(
            home: StudentProfileScreen(digitalIdTokenService: tokenService),
          ),
        );
        await waitForFinder(tester, find.text('Ananya'));
        await tester.ensureVisible(find.text('View Resident Digital ID Pass'));
        await tester.tap(find.text('View Resident Digital ID Pass'));
        await tester.pumpAndSettle();

        final unapprovedCard = tester.widget<ProfileDigitalIdCard>(
          find.byType(ProfileDigitalIdCard),
        );
        expect(unapprovedCard.signedToken, isNull);
        final fallbackQr = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('digital-id-qr-code')),
        );
        expect(
          (fallbackQr.painter as EncodedBarcodePainter).data,
          'SN-RES:$userId',
        );
        expect(find.text('Tap to enlarge'), findsNothing);
      } finally {
        await closeSupabase(tester, transport);
      }
    },
  );
}

class _FakeAvatarBridge implements HostelRustApi {
  _FakeAvatarBridge({required this.onOptimizeRgba});

  final Future<AvatarAssetPair> Function(
    Uint8List rgbaBytes,
    int width,
    int height,
    int maxDimension,
    int thumbDimension,
  )
  onOptimizeRgba;

  @override
  bool get isNativeAvailable => false;

  @override
  bool get isComputeAvailable => true;

  @override
  bool get isOfflineStoreAvailable => false;

  @override
  Future<bool> ensureComputeAvailable() async => true;

  @override
  Future<String> ping() async => 'hostel_core:fake:0.1.0';

  @override
  Future<Uint8List> optimizeAvatarPng(
    Uint8List bytes, {
    int maxDimension = 512,
  }) async => bytes;

  @override
  Future<AvatarAssetPair> optimizeAvatarRgba({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
    int maxDimension = 512,
    int thumbDimension = 128,
  }) => onOptimizeRgba(rgbaBytes, width, height, maxDimension, thumbDimension);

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
  Future<int> upsertOfflineRecords({
    required String scope,
    required String collection,
    required String rowsJson,
  }) async => 0;

  @override
  Future<int> upsertOfflineRecordsTyped({
    required String scope,
    required String collection,
    required List<OfflineRecordInput> rows,
  }) async => 0;

  @override
  Future<String> searchOfflineRecords({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => '[]';

  @override
  Future<List<OfflineRecordHit>> searchOfflineRecordsTyped({
    required String scope,
    required String collection,
    required String query,
    int limit = 20,
  }) async => const [];

  @override
  Future<OfflineRecordHit?> getOfflineRecordExact({
    required String scope,
    required String collection,
    required String recordId,
  }) async => null;

  @override
  Future<void> deleteOfflineRecord({
    required String scope,
    required String collection,
    required String recordId,
  }) async {}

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
  Future<void> wipeOfflineScope({required String scope}) async {}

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

({String header, Uint8List bytes}) _extractMultipartFile(http.Request request) {
  final contentType = request.headers['content-type'] ?? '';
  final boundaryMatch = RegExp(r'boundary=([^;\s]+)').firstMatch(contentType);
  expect(boundaryMatch, isNotNull);
  final delimiter = latin1.encode('--${boundaryMatch!.group(1)}');
  final body = request.bodyBytes;
  var cursor = 0;
  while (true) {
    final start = _indexOfBytes(body, delimiter, start: cursor);
    if (start < 0) break;
    final afterDelim = start + delimiter.length;
    if (afterDelim + 1 < body.length &&
        body[afterDelim] == 45 &&
        body[afterDelim + 1] == 45) {
      break;
    }
    final partStart = afterDelim + 2; // skip CRLF
    final nextStart = _indexOfBytes(body, delimiter, start: partStart);
    if (nextStart < 0) break;
    final headerEnd = _indexOfBytes(body, [13, 10, 13, 10], start: partStart);
    if (headerEnd > partStart && headerEnd < nextStart) {
      final header = latin1.decode(body.sublist(partStart, headerEnd));
      if (header.contains('filename=')) {
        return (
          header: header,
          bytes: Uint8List.fromList(body.sublist(headerEnd + 4, nextStart - 2)),
        );
      }
    }
    cursor = nextStart;
  }
  fail('No file part found in multipart upload request');
}

int _indexOfBytes(List<int> haystack, List<int> needle, {int start = 0}) {
  outer:
  for (var i = start; i <= haystack.length - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}
