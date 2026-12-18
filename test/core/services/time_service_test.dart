import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_connectivity.dart';
import 'package:hostel_admin/core/services/time_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TimeService.resetForTesting();
  });

  tearDown(TimeService.resetForTesting);

  group('IST dates and instants', () {
    test(
      'selected evening converts to actual UTC rather than UTC wall time',
      () {
        final departure = TimeService.utcFromIst(2026, 10, 7, 18, 30);
        expect(departure.toIso8601String(), '2026-10-07T13:00:00.000Z');
        expect(
          TimeService.toIstWallClock(departure),
          DateTime.utc(2026, 10, 7, 18, 30),
        );
      },
    );
    test('IST midnight rolls over the UTC date', () {
      expect(
        TimeService.utcFromIst(2026, 10, 8, 0, 15),
        DateTime.utc(2026, 10, 7, 18, 45),
      );
      expect(
        TimeService.parseIst('2026-10-07T23:30:00Z'),
        DateTime.utc(2026, 10, 8, 5),
      );
    });
    test('offset timestamps identify the same instant', () {
      expect(
        TimeService.parseIst('2026-10-07T18:30:00+05:30'),
        TimeService.parseIst('2026-10-07T13:00:00Z'),
      );
      expect(TimeService.parseIst('bad date'), isNull);
    });
    test(
      'timezone-less timestamps default to UTC rather than device local',
      () {
        expect(
          TimeService.parseIst('2026-10-07T13:00:00'),
          DateTime.utc(2026, 10, 7, 18, 30),
        );
        expect(
          TimeService.parseIst('2026-10-07'),
          DateTime.utc(2026, 10, 7, 5, 30),
        );
      },
    );
  });

  group('Sync, fallback, and clock-jump resilience', () {
    test(
      'failed init clears pending future so a later init retries and succeeds',
      () async {
        var fail = true;
        var calls = 0;
        final deviceNow = DateTime.utc(2026, 12, 14, 10, 0, 0);
        TimeService.configureForTesting(
          clock: () => deviceNow,
          clientFactory: () => MockClient((request) async {
            calls++;
            if (fail) return http.Response('error', 503, request: request);
            return http.Response(
              jsonEncode({'datetime': '2026-12-14T15:30:10+05:30'}),
              200,
              request: request,
            );
          }),
        );

        await TimeService.init();
        expect(TimeService.hasSynced, isFalse);
        expect(calls, 2);

        fail = false;
        await TimeService.init();
        expect(TimeService.hasSynced, isTrue);
        expect(calls, 3);
        expect(
          TimeService.nowUtc()
              .difference(DateTime.utc(2026, 12, 14, 10, 0, 10))
              .abs(),
          lessThan(const Duration(seconds: 2)),
        );
      },
    );

    test('falls back to HTTP Date header when worldtimeapi fails', () async {
      final deviceNow = DateTime.utc(2026, 12, 14, 10, 0, 0);
      TimeService.configureForTesting(
        clock: () => deviceNow,
        clientFactory: () => MockClient((request) async {
          if (request.url.host == 'worldtimeapi.org') {
            return http.Response('down', 502, request: request);
          }
          return http.Response(
            '',
            200,
            headers: {'date': 'Mon, 14 Dec 2026 10:05:00 GMT'},
            request: request,
          );
        }),
      );

      await TimeService.init();
      expect(TimeService.hasSynced, isTrue);
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 5, 0))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );
    });

    test('resync updates anchor even after init already succeeded', () async {
      var deviceNow = DateTime.utc(2026, 12, 14, 10, 0, 0);
      var serverUtc = DateTime.utc(2026, 12, 14, 10, 0, 30);
      TimeService.configureForTesting(
        clock: () => deviceNow,
        clientFactory: () => MockClient((request) async {
          return http.Response(
            jsonEncode({'datetime': serverUtc.toIso8601String()}),
            200,
            request: request,
          );
        }),
      );

      await TimeService.init();
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 0, 30))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );

      serverUtc = DateTime.utc(2026, 12, 14, 10, 2, 0);
      // Calling init() again is a no-op once synced.
      await TimeService.init();
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 0, 30))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );

      // resync() refreshes from server.
      await TimeService.resync();
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 2, 0))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );
    });

    test('nowUtc recovers sleep drift from wall clock while resisting backward jumps', () async {
      var deviceNow = DateTime.utc(2026, 12, 14, 10, 0, 0);
      TimeService.configureForTesting(
        clock: () => deviceNow,
        clientFactory: () => MockClient(
          (request) async => http.Response(
            jsonEncode({'datetime': '2026-12-14T10:00:05Z'}),
            200,
            request: request,
          ),
        ),
      );

      await TimeService.init();

      // Simulate 2 hours of OS sleep where Stopwatch stayed near 0ms.
      deviceNow = DateTime.utc(2026, 12, 14, 12, 0, 0);
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 12, 0, 5))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );

      // Simulate backward device clock manipulation -> stay monotonic at anchor.
      deviceNow = DateTime.utc(2026, 12, 14, 8, 0, 0);
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 0, 5))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );

      // Simulate > 30d forward jump -> exceeds _maxWallJump so stay monotonic.
      deviceNow = DateTime.utc(2027, 2, 1, 10, 0, 0);
      expect(
        TimeService.nowUtc()
            .difference(DateTime.utc(2026, 12, 14, 10, 0, 5))
            .abs(),
        lessThan(const Duration(seconds: 2)),
      );
    });

    test(
      'discards stale or backward cached offsets stored in single JSON pref',
      () async {
        final now = DateTime.utc(2026, 12, 14, 10, 0, 0);
        // Valid recent cached offset (+60s) is used while network fails.
        SharedPreferences.setMockInitialValues({
          'time_service_cache_v1': jsonEncode({
            'offset_ms': 60000,
            'saved_at_ms': now
                .subtract(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          }),
        });
        TimeService.configureForTesting(
          clock: () => now,
          clientFactory: () => MockClient(
            (request) async => http.Response('err', 500, request: request),
          ),
        );
        await TimeService.init();
        expect(
          TimeService.nowUtc()
              .difference(now.add(const Duration(minutes: 1)))
              .abs(),
          lessThan(const Duration(seconds: 2)),
        );

        // Backward wall-clock jump (saved_at_ms in future) is discarded.
        TimeService.resetForTesting();
        SharedPreferences.setMockInitialValues({
          'time_service_cache_v1': jsonEncode({
            'offset_ms': 600000,
            'saved_at_ms': now
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          }),
        });
        TimeService.configureForTesting(
          clock: () => now,
          clientFactory: () => MockClient(
            (request) async => http.Response('err', 500, request: request),
          ),
        );
        await TimeService.init();
        expect(
          TimeService.nowUtc().difference(now).abs(),
          lessThan(const Duration(seconds: 2)),
        );

        // Cache age >= 24h is discarded and cleared.
        TimeService.resetForTesting();
        SharedPreferences.setMockInitialValues({
          'time_service_cache_v1': jsonEncode({
            'offset_ms': 600000,
            'saved_at_ms': now
                .subtract(const Duration(hours: 24))
                .millisecondsSinceEpoch,
          }),
        });
        TimeService.configureForTesting(
          clock: () => now,
          clientFactory: () => MockClient(
            (request) async => http.Response('err', 500, request: request),
          ),
        );
        await TimeService.init();
        expect(
          TimeService.nowUtc().difference(now).abs(),
          lessThan(const Duration(seconds: 2)),
        );
        expect(
          (await SharedPreferences.getInstance()).getString(
            'time_service_cache_v1',
          ),
          isNull,
        );

        // Cached offset > 30d (positive or negative) is discarded and cleared.
        for (final badOffsetMs in [
          const Duration(days: 30, milliseconds: 1).inMilliseconds,
          -const Duration(days: 30, milliseconds: 1).inMilliseconds,
        ]) {
          TimeService.resetForTesting();
          SharedPreferences.setMockInitialValues({
            'time_service_cache_v1': jsonEncode({
              'offset_ms': badOffsetMs,
              'saved_at_ms': now
                  .subtract(const Duration(minutes: 5))
                  .millisecondsSinceEpoch,
            }),
          });
          TimeService.configureForTesting(
            clock: () => now,
            clientFactory: () => MockClient(
              (request) async => http.Response('err', 500, request: request),
            ),
          );
          await TimeService.init();
          expect(
            TimeService.nowUtc().difference(now).abs(),
            lessThan(const Duration(seconds: 2)),
          );
          expect(
            (await SharedPreferences.getInstance()).getString(
              'time_service_cache_v1',
            ),
            isNull,
          );
        }

        // Corrupt JSON / non-Map / non-int cache entries fail safely to device time.
        for (final corrupt in <String>[
          '{not-json',
          '[1, 2, 3]',
          jsonEncode({'offset_ms': '60000', 'saved_at_ms': 12345}),
        ]) {
          TimeService.resetForTesting();
          SharedPreferences.setMockInitialValues({
            'time_service_cache_v1': corrupt,
          });
          TimeService.configureForTesting(
            clock: () => now,
            clientFactory: () => MockClient(
              (request) async => http.Response('err', 500, request: request),
            ),
          );
          await TimeService.init();
          expect(
            TimeService.nowUtc().difference(now).abs(),
            lessThan(const Duration(seconds: 2)),
          );
        }
      },
    );

    testWidgets(
      'ConnectivityStatusHost triggers TimeService.resync on resume and reconnect',
      (tester) async {
        addTearDown(
          () => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
        var syncCalls = 0;
        Completer<void>? nextSyncGate;
        TimeService.configureForTesting(
          clientFactory: () => MockClient((request) async {
            syncCalls++;
            if (nextSyncGate case final gate? when !gate.isCompleted) {
              gate.complete();
            }
            return http.Response(
              jsonEncode({'datetime': '2026-12-14T10:00:00Z'}),
              200,
              request: request,
            );
          }),
        );
        await TimeService.init();
        expect(syncCalls, 1);

        var offline = true;
        final connection = AppConnectivity(
          check: () async => [
            offline ? ConnectivityResult.none : ConnectivityResult.wifi,
          ],
          changes: const Stream.empty(),
        );
        addTearDown(connection.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: ConnectivityStatusHost(
              connectivity: connection,
              child: const SizedBox.shrink(),
            ),
          ),
        );
        await connection.recheck();
        await tester.pump();
        expect(connection.isOffline, isTrue);

        // Resuming app triggers resync.
        final resumeSync = Completer<void>();
        nextSyncGate = resumeSync;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await resumeSync.future.timeout(const Duration(seconds: 5));
        await tester.pump();
        await tester.pump();
        expect(syncCalls, greaterThanOrEqualTo(2));

        final beforeReconnect = syncCalls;
        final reconnectSync = Completer<void>();
        nextSyncGate = reconnectSync;
        offline = false;
        await connection.recheck();
        await reconnectSync.future.timeout(const Duration(seconds: 5));
        await tester.pump();
        expect(syncCalls, greaterThan(beforeReconnect));

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
