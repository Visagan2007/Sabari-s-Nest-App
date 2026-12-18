import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_error_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('reportAppError redacts exception messages and includes safe codes', () {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    final previousTelemetry = appErrorTelemetry;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    addTearDown(() {
      debugPrint = previousDebugPrint;
      appErrorTelemetry = previousTelemetry;
    });

    final stack = StackTrace.current;
    reportAppError(
      const PostgrestException(
        message: 'sensitive-user-email@example.com',
        code: '42501',
        details: 'secret-row-id',
      ),
      source: 'Profile read',
      stackTrace: stack,
    );

    expect(logs, isNotEmpty);
    final output = logs.join('\n');
    expect(output, contains('Profile read'));
    expect(output, contains('PostgrestException'));
    expect(output, contains('42501'));
    expect(output, isNot(contains('sensitive-user-email')));
    expect(output, isNot(contains('secret-row-id')));

    expect(diagnostics, hasLength(1));
    expect(diagnostics.single.source, 'Profile read');
    expect(diagnostics.single.errorType, PostgrestException);
    expect(diagnostics.single.code, '42501');
    expect(diagnostics.single.stackTrace, same(stack));
  });

  test(
    'installAppErrorHandlers chains prior handlers and preserves debug stacks',
    () {
      final previousFlutter = FlutterError.onError;
      final previousPlatform = PlatformDispatcher.instance.onError;
      final previousTelemetry = appErrorTelemetry;
      addTearDown(() {
        FlutterError.onError = previousFlutter;
        PlatformDispatcher.instance.onError = previousPlatform;
        appErrorTelemetry = previousTelemetry;
      });

      final priorFlutterCalls = <FlutterErrorDetails>[];
      final priorPlatformCalls = <(Object, StackTrace)>[];
      FlutterError.onError = priorFlutterCalls.add;
      PlatformDispatcher.instance.onError = (error, stack) {
        priorPlatformCalls.add((error, stack));
        return false;
      };

      final diagnostics = <AppErrorDiagnostic>[];
      installAppErrorHandlers(telemetry: diagnostics.add);
      // Repeated calls must not double-wrap already installed handlers.
      installAppErrorHandlers();

      final details = FlutterErrorDetails(
        exception: StateError('secret-flutter-message'),
        stack: StackTrace.current,
      );
      FlutterError.onError!(details);
      expect(priorFlutterCalls, [details]);

      final asyncError = StateError('secret-async-message');
      final asyncStack = StackTrace.current;
      final handled = PlatformDispatcher.instance.onError!(
        asyncError,
        asyncStack,
      );
      expect(priorPlatformCalls, [(asyncError, asyncStack)]);
      expect(handled, isFalse);
      expect(diagnostics, hasLength(2));
    },
  );

  test('sanitizes diagnostic codes across SDK exceptions and rejects > 40 chars or unsafe chars', () {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    final previousTelemetry = appErrorTelemetry;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    final diagnostics = <AppErrorDiagnostic>[];
    appErrorTelemetry = diagnostics.add;
    addTearDown(() {
      debugPrint = previousDebugPrint;
      appErrorTelemetry = previousTelemetry;
    });

    final exactMax = 'A' * 40;
    final tooLong = 'B' * 41;

    reportAppError(
      PostgrestException(message: 'secret', code: exactMax),
      source: 'MaxCode',
    );
    reportAppError(
      PostgrestException(message: 'secret', code: tooLong),
      source: 'TooLongCode',
    );
    reportAppError(
      const AuthException(
        'secret',
        code: 'invalid_credentials',
        statusCode: '400',
      ),
      source: 'AuthCode',
    );
    reportAppError(
      const AuthException('secret', statusCode: '429'),
      source: 'AuthStatusFallback',
    );
    reportAppError(
      const AuthException('secret', code: 'bad code with spaces'),
      source: 'AuthUnsafeCode',
    );
    reportAppError(
      const StorageException('secret', statusCode: '403'),
      source: 'StorageStatus',
    );
    reportAppError(
      PlatformException(code: 'photo_access_denied', message: 'secret'),
      source: 'PlatformCode',
    );
    reportAppError(
      PlatformException(code: 'bad/code;inject', message: 'secret'),
      source: 'PlatformUnsafeCode',
    );

    expect(diagnostics.map((d) => d.code).toList(), [
      exactMax,
      null,
      'invalid_credentials',
      '429',
      null,
      '403',
      'photo_access_denied',
      null,
    ]);
    expect(logs.join('\n'), isNot(contains(tooLong)));
    expect(logs.join('\n'), isNot(contains('bad code with spaces')));
    expect(logs.join('\n'), isNot(contains('bad/code;inject')));
  });
}
