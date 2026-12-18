import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/app/theme_preferences.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/shared_preferences');
  late Map<String, Object> store;
  late List<String> writtenModes;
  Completer<bool>? pendingWriteGate;
  bool nextWriteResult = true;
  Object? throwOnGetAll;
  Object? throwOnSetString;

  setUp(() {
    SharedPreferences.resetStatic();
    store = <String, Object>{};
    writtenModes = <String>[];
    pendingWriteGate = null;
    nextWriteResult = true;
    throwOnGetAll = null;
    throwOnSetString = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getAll':
            case 'getAllWithParameters':
              if (throwOnGetAll != null) throw throwOnGetAll!;
              return Map<String, Object>.from(store);
            case 'setString':
              if (throwOnSetString != null) throw throwOnSetString!;
              final args = (call.arguments as Map).cast<String, Object?>();
              final key = args['key'] as String;
              final value = args['value'] as String;
              writtenModes.add(value);
              final gate = pendingWriteGate;
              if (gate != null) {
                pendingWriteGate = null;
                final ok = await gate.future;
                if (ok) store[key] = value;
                return ok;
              }
              if (nextWriteResult) store[key] = value;
              return nextWriteResult;
            default:
              return true;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    SharedPreferences.resetStatic();
    appErrorTelemetry = null;
  });

  test(
    'load reads stored modes and falls back to system on unknown or error',
    () async {
      store['flutter.app_theme_mode'] = 'dark';
      expect(await ThemePreferences().load(), ThemeMode.dark);

      SharedPreferences.resetStatic();
      store['flutter.app_theme_mode'] = 'light';
      expect(await ThemePreferences().load(), ThemeMode.light);

      SharedPreferences.resetStatic();
      store['flutter.app_theme_mode'] = 'invalid';
      expect(await ThemePreferences().load(), ThemeMode.system);

      SharedPreferences.resetStatic();
      throwOnGetAll = PlatformException(code: 'io_error');
      final errors = <AppErrorDiagnostic>[];
      appErrorTelemetry = errors.add;
      expect(await ThemePreferences().load(), ThemeMode.system);
      expect(errors.map((e) => e.source), ['Load theme preference']);
    },
  );

  test(
    'rapid save calls serialize sequentially with latest-wins coalescing',
    () async {
      final prefs = ThemePreferences();
      await prefs.load();

      final gate = Completer<bool>();
      pendingWriteGate = gate;

      final first = prefs.save(ThemeMode.light);
      await Future<void>.delayed(Duration.zero);
      // First write is blocked on gate; second & third arrive while in flight.
      final second = prefs.save(ThemeMode.dark);
      final third = prefs.save(ThemeMode.system);

      await Future<void>.delayed(Duration.zero);
      expect(writtenModes, ['light']);

      gate.complete(true);
      await Future.wait([first, second, third]);

      // Dark was coalesced; system wrote last sequentially after light.
      expect(writtenModes, ['light', 'system']);
      expect(store['flutter.app_theme_mode'], 'system');
    },
  );

  test('failed persistence reports diagnostic telemetry safely', () async {
    final prefs = ThemePreferences();
    await prefs.load();

    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    nextWriteResult = false;

    await prefs.save(ThemeMode.dark);
    expect(diagnostics, hasLength(1));
    expect(diagnostics.single.source, 'Save theme preference');
  });

  test('throwing setString reports telemetry and unblocks _saving lock for subsequent save', () async {
    final prefs = ThemePreferences();
    await prefs.load();

    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    throwOnSetString = PlatformException(code: 'write_error');

    await prefs.save(ThemeMode.dark);
    expect(diagnostics, hasLength(1));
    expect(diagnostics.single.source, 'Save theme preference');
    expect(diagnostics.single.code, 'write_error');
    expect(writtenModes, isEmpty);

    throwOnSetString = null;
    await prefs.save(ThemeMode.light);
    expect(writtenModes, ['light']);
    expect(store['flutter.app_theme_mode'], 'light');
  });
}
