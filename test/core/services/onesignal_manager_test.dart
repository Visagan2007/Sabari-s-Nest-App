import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/onesignal_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<(String, MethodCall)> calls;
  Completer<void>? initGate;
  Completer<void>? permissionGate;
  bool initialPermission = false;
  bool throwOnPermissionCheck = false;
  bool nextPermissionResult = false;
  final permissionArgs = <bool>[];

  void installChannel(
    String name,
    Future<Object?> Function(MethodCall call) handler,
  ) {
    final channel = MethodChannel(name);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
  }

  setUp(() {
    calls = [];
    initGate = null;
    permissionGate = null;
    initialPermission = false;
    throwOnPermissionCheck = false;
    nextPermissionResult = false;
    permissionArgs.clear();

    installChannel('OneSignal', (call) async {
      calls.add(('OneSignal', call));
      if (call.method == 'OneSignal#initialize' && initGate != null) {
        await initGate!.future;
      }
      return null;
    });
    installChannel('OneSignal#debug', (call) async {
      calls.add(('OneSignal#debug', call));
      return null;
    });
    installChannel('OneSignal#inappmessages', (call) async => null);
    installChannel('OneSignal#user', (call) async => null);
    installChannel('OneSignal#pushsubscription', (call) async {
      switch (call.method) {
        case 'OneSignal#pushSubscriptionToken':
          return 'token';
        case 'OneSignal#pushSubscriptionId':
          return 'sub-id';
        case 'OneSignal#pushSubscriptionOptedIn':
          return true;
        default:
          return null;
      }
    });
    installChannel('OneSignal#notifications', (call) async {
      calls.add(('OneSignal#notifications', call));
      switch (call.method) {
        case 'OneSignal#permission':
          if (throwOnPermissionCheck) {
            throw PlatformException(code: 'unavailable');
          }
          return initialPermission;
        case 'OneSignal#requestPermission':
          final args = Map<Object?, Object?>.from(call.arguments as Map);
          permissionArgs.add(args['fallbackToSettings'] as bool);
          if (permissionGate != null) {
            await permissionGate!.future;
          }
          return nextPermissionResult;
        default:
          return null;
      }
    });
  });

  test(
    'cold launch requests permission with fallbackToSettings false',
    () async {
      final manager = OneSignalManager.forTesting(
        supported: true,
        currentUserId: () => null,
      );

      await manager.initialize('app-id');
      await manager.waitForPendingIdentity();
      await Future<void>.delayed(Duration.zero);

      expect(manager.isInitialized, isTrue);
      expect(permissionArgs, [false]);
      expect(
        calls.where((e) => e.$2.method == 'OneSignal#logout'),
        hasLength(1),
      );
    },
  );

  test(
    'early logout before init completes overrides stale currentUser',
    () async {
      initGate = Completer<void>();
      var staleUser = 'stale-user-1';
      final manager = OneSignalManager.forTesting(
        supported: true,
        currentUserId: () => staleUser,
      );

      final initFuture = manager.initialize('app-id');
      // AuthGate signs out before OneSignal.initialize() finishes.
      manager.logout();
      initGate!.complete();
      await initFuture;
      await manager.waitForPendingIdentity();

      expect(calls.where((e) => e.$2.method == 'OneSignal#login'), isEmpty);
      expect(
        calls.where((e) => e.$2.method == 'OneSignal#logout'),
        hasLength(1),
      );
    },
  );

  test(
    'early login before init completes applies desired external id',
    () async {
      initGate = Completer<void>();
      final manager = OneSignalManager.forTesting(
        supported: true,
        currentUserId: () => null,
      );

      final initFuture = manager.initialize('app-id');
      manager.login('user-42');
      initGate!.complete();
      await initFuture;
      await manager.waitForPendingIdentity();

      final logins = calls.where((e) => e.$2.method == 'OneSignal#login');
      expect(logins, hasLength(1));
      expect((logins.single.$2.arguments as Map)['externalId'], 'user-42');
      expect(calls.where((e) => e.$2.method == 'OneSignal#logout'), isEmpty);
    },
  );

  test('early requestPermission awaits pending initialization and supports explicit fallbackToSettings', () async {
    initGate = Completer<void>();
    nextPermissionResult = false;
    final manager = OneSignalManager.forTesting(
      supported: true,
      currentUserId: () => null,
    );

    final initFuture = manager.initialize('app-id');
    final manualRequest = manager.requestPermission(fallbackToSettings: true);
    expect(permissionArgs, isEmpty);

    initGate!.complete();
    await initFuture;
    final granted = await manualRequest;

    expect(granted, isFalse);
    expect(permissionArgs, [false, true]);
  });

  test('init failure in notification setup keeps isInitialized false and allows retry', () async {
    throwOnPermissionCheck = true;
    final manager = OneSignalManager.forTesting(
      supported: true,
      currentUserId: () => null,
    );

    await manager.initialize('app-id');
    expect(manager.isInitialized, isFalse);

    throwOnPermissionCheck = false;
    initialPermission = true;
    await manager.initialize('app-id');
    expect(manager.isInitialized, isTrue);
    expect(manager.permissionGranted.value, isTrue);
  });

  test('concurrent fallbackToSettings requests coalesce after initial denial and stop on persistent denial', () async {
    permissionGate = Completer<void>();
    nextPermissionResult = false;
    final manager = OneSignalManager.forTesting(
      supported: true,
      currentUserId: () => null,
    );

    final initFuture = manager.initialize('app-id');
    await Future<void>.delayed(Duration.zero);
    expect(permissionArgs, [false]);

    // Two fallbackToSettings: true callers queue behind the active non-settings request.
    final firstFallback = manager.requestPermission(fallbackToSettings: true);
    final secondFallback = manager.requestPermission(fallbackToSettings: true);
    await Future<void>.delayed(Duration.zero);
    expect(permissionArgs, [false]);

    final initialGate = permissionGate!;
    permissionGate = Completer<void>();
    initialGate.complete();
    await initFuture;
    await Future<void>.delayed(Duration.zero);

    // Both callers share a single fallbackToSettings: true prompt.
    expect(permissionArgs, [false, true]);
    permissionGate!.complete();

    expect(await firstFallback, isFalse);
    expect(await secondFallback, isFalse);
    expect(permissionArgs, [false, true]);
  });

  test('fallbackToSettings caller skips escalation when in-flight request grants permission', () async {
    permissionGate = Completer<void>();
    nextPermissionResult = true;
    final manager = OneSignalManager.forTesting(
      supported: true,
      currentUserId: () => null,
    );

    final initFuture = manager.initialize('app-id');
    await Future<void>.delayed(Duration.zero);

    final fallback = manager.requestPermission(fallbackToSettings: true);
    permissionGate!.complete();
    await initFuture;

    expect(await fallback, isTrue);
    expect(permissionArgs, [false]);
  });
}
