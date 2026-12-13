import 'package:flutter/foundation.dart';

/// Reports only the source and error type; exception text may contain user data.
void reportAppError(Object error, {required String source}) {
  if (kDebugMode) debugPrint('$source: ${error.runtimeType}');
}

/// Installs handlers in the binding's zone before asynchronous startup work.
void installAppErrorHandlers() {
  FlutterError.onError = (details) {
    reportAppError(details.exception, source: 'Flutter framework');
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    reportAppError(error, source: 'Unhandled asynchronous operation');
    return true;
  };
}
