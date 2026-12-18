import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

@immutable
class AppErrorDiagnostic {
  const AppErrorDiagnostic({
    required this.source,
    required this.errorType,
    this.code,
    this.stackTrace,
  });

  final String source;
  final Type errorType;
  final String? code;
  final StackTrace? stackTrace;
}

typedef AppErrorTelemetry = void Function(AppErrorDiagnostic diagnostic);

AppErrorTelemetry? appErrorTelemetry;
FlutterExceptionHandler? _installedFlutterHandler;
bool Function(Object, StackTrace)? _installedPlatformHandler;

final _safeCodePattern = RegExp(r'^[A-Za-z0-9_.-]{1,40}$');

String? _safeDiagnosticCode(Object error) {
  final String? raw = switch (error) {
    PostgrestException() => error.code,
    AuthException() => error.code ?? error.statusCode,
    StorageException() => error.statusCode,
    PlatformException() => error.code,
    _ => null,
  };
  if (raw == null || !_safeCodePattern.hasMatch(raw)) return null;
  return raw;
}

/// Reports only the source, error type, and sanitized error code; exception
/// messages may contain user data.
void reportAppError(
  Object error, {
  required String source,
  StackTrace? stackTrace,
}) {
  final code = _safeDiagnosticCode(error);
  final summary = code == null
      ? '$source: ${error.runtimeType}'
      : '$source: ${error.runtimeType} ($code)';
  if (kDebugMode) {
    debugPrint(summary);
    if (stackTrace != null) {
      debugPrintStack(stackTrace: stackTrace, label: summary, maxFrames: 10);
    }
  }
  appErrorTelemetry?.call(
    AppErrorDiagnostic(
      source: source,
      errorType: error.runtimeType,
      code: code,
      stackTrace: stackTrace,
    ),
  );
}

/// Installs handlers in the binding's zone before asynchronous startup work.
void installAppErrorHandlers({AppErrorTelemetry? telemetry}) {
  if (telemetry != null) appErrorTelemetry = telemetry;

  final currentFlutter = FlutterError.onError;
  if (!identical(currentFlutter, _installedFlutterHandler)) {
    final previousFlutter = currentFlutter;
    _installedFlutterHandler = (details) {
      reportAppError(
        details.exception,
        source: 'Flutter framework',
        stackTrace: details.stack,
      );
      if (kDebugMode) {
        previousFlutter?.call(details);
      } else if (previousFlutter != null &&
          previousFlutter != FlutterError.presentError) {
        previousFlutter(details);
      }
    };
    FlutterError.onError = _installedFlutterHandler;
  }

  final currentPlatform = PlatformDispatcher.instance.onError;
  if (!identical(currentPlatform, _installedPlatformHandler)) {
    final previousPlatform = currentPlatform;
    _installedPlatformHandler = (error, stack) {
      reportAppError(
        error,
        source: 'Unhandled asynchronous operation',
        stackTrace: stack,
      );
      if (previousPlatform != null) {
        return previousPlatform(error, stack);
      }
      return true;
    };
    PlatformDispatcher.instance.onError = _installedPlatformHandler;
  }
}
