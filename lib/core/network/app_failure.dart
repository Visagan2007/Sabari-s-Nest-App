import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'transport_error.dart';

enum FailureKind {
  offline,
  connection,
  timeout,
  server,
  sessionExpired,
  permission,
  devicePermission,
  validation,
  conflict,
  unknown,
}

class AppSessionExpiredException implements Exception {
  const AppSessionExpiredException();
}

class AppPermissionDeniedException implements Exception {
  const AppPermissionDeniedException();
}

class AccountVerificationRequiredException implements Exception {
  const AccountVerificationRequiredException();
}

class AccountRequestTimeoutException implements Exception {
  const AccountRequestTimeoutException();

  static const _message = 'Account request deadline elapsed';

  @override
  String toString() => _message;
}

/// Safe user-facing feedback, independent of backend exception messages.
/// Available Wi-Fi does not prove Internet access; only a transport failure
/// accompanied by a known missing network is described as offline.
class AppFailure {
  const AppFailure(this.kind, this.title, this.message);

  final FailureKind kind;
  final String title;
  final String message;

  bool get requiresSignIn => kind == FailureKind.sessionExpired;
  bool get canRetry =>
      !requiresSignIn &&
      kind != FailureKind.permission &&
      kind != FailureKind.devicePermission;
  bool get isConnectionFailure =>
      kind == FailureKind.offline ||
      kind == FailureKind.connection ||
      kind == FailureKind.timeout;

  static AppFailure from(
    Object error, {
    bool offline = false,
    String fallback = 'We could not load this information. Please try again.',
  }) {
    if (error is AccountVerificationRequiredException) {
      return const AppFailure(
        FailureKind.validation,
        'Account verification needed',
        'Reconnect to verify your account before making changes.',
      );
    }
    if (error is AppSessionExpiredException ||
        error is AuthSessionMissingException ||
        error is AuthInvalidJwtException ||
        (error is AuthException &&
            (error.statusCode == '401' ||
                const {
                  'session_expired',
                  'session_missing',
                  'session_not_found',
                  'refresh_token_not_found',
                  'refresh_token_already_used',
                  'invalid_jwt',
                  'bad_jwt',
                }.contains(error.code))) ||
        (error is PostgrestException &&
            const {
              'PGRST301',
              'PGRST302',
              'PGRST303',
              '401',
            }.contains(error.code))) {
      return const AppFailure(
        FailureKind.sessionExpired,
        'Session expired',
        'Please sign in again to continue.',
      );
    }
    if (error is AppPermissionDeniedException ||
        (error is PostgrestException &&
            const {'42501', '403'}.contains(error.code))) {
      return const AppFailure(
        FailureKind.permission,
        'Access denied',
        'Your account does not have permission for this information or action. Contact the hostel administrator if you need access.',
      );
    }
    if (error is PlatformException &&
        const {
          'photo_access_denied',
          'photo_access_restricted',
          'camera_access_denied',
          'camera_access_restricted',
          'permission_denied',
          'PERMISSION_DENIED',
          'PhotoAccessDenied',
          'CameraAccessDenied',
        }.contains(error.code)) {
      return const AppFailure(
        FailureKind.devicePermission,
        'Permission needed',
        'Allow photo or camera access in your device Settings for Sabari’s Nest, then return and try again. A device restriction may need to be changed by its administrator.',
      );
    }
    if (error is StorageException && error.statusCode == '401') {
      return const AppFailure(
        FailureKind.sessionExpired,
        'Session expired',
        'Please sign in again to continue.',
      );
    }
    if ((error is StorageException && error.statusCode == '403') ||
        (error is AuthException && error.statusCode == '403')) {
      return const AppFailure(
        FailureKind.permission,
        'Access denied',
        'Your account does not have permission for this action. Contact the hostel administrator if you need access.',
      );
    }
    // GoTrue turns transport exceptions into retryable errors with the
    // transport exception's string as the message.
    if (error is TimeoutException ||
        error is AccountRequestTimeoutException ||
        (error is AuthRetryableFetchException &&
            error.message == AccountRequestTimeoutException._message) ||
        (error is AuthException && error.statusCode == '408')) {
      return offline
          ? const AppFailure(
              FailureKind.offline,
              'No internet',
              'Connect to Wi-Fi or mobile data, then try again.',
            )
          : const AppFailure(
              FailureKind.timeout,
              'Request timed out',
              'This is taking longer than expected. Check your connection and try again.',
            );
    }
    if (error is http.ClientException ||
        isSocketFailure(error) ||
        (error is AuthRetryableFetchException && error.statusCode == null)) {
      return offline
          ? const AppFailure(
              FailureKind.offline,
              'No internet',
              'Connect to Wi-Fi or mobile data, then try again.',
            )
          : const AppFailure(
              FailureKind.connection,
              'Could not connect',
              'We could not reach the service. Check your connection and try again.',
            );
    }
    if (error is AuthException) {
      if (error.code == 'invalid_credentials') {
        return const AppFailure(
          FailureKind.validation,
          'Could not sign in',
          'Check your email and password, then try again.',
        );
      }
      if (error.code == 'email_not_confirmed') {
        return const AppFailure(
          FailureKind.validation,
          'Verify your email',
          'Open the verification link in your email before signing in.',
        );
      }
      if (error.code == 'weak_password') {
        return const AppFailure(
          FailureKind.validation,
          'Choose a stronger password',
          'Use a longer password that meets the account requirements.',
        );
      }
      if (error.code == 'user_already_exists' || error.code == 'email_exists') {
        return const AppFailure(
          FailureKind.validation,
          'Account already exists',
          'Sign in with this email, or use a different email to register.',
        );
      }
      if (error.statusCode == '429') {
        return const AppFailure(
          FailureKind.server,
          'Please wait before retrying',
          'Too many attempts were made. Wait a little before trying again.',
        );
      }
      final statusCode = int.tryParse(error.statusCode ?? '');
      if (statusCode != null && statusCode >= 500) {
        return const AppFailure(
          FailureKind.server,
          'Service temporarily unavailable',
          'Please try again in a little while.',
        );
      }
    }
    if (error is PostgrestException) {
      if (error.code == '429') {
        return const AppFailure(
          FailureKind.server,
          'Please wait before retrying',
          'Too many requests were made. Wait a little before trying again.',
        );
      }
      if (error.code == '57014') {
        return const AppFailure(
          FailureKind.timeout,
          'Request timed out',
          'This is taking longer than expected. Check your connection and try again.',
        );
      }
      if (error.code == '23505' || error.code == 'PGRST116') {
        return const AppFailure(
          FailureKind.conflict,
          'Information changed',
          'This item may have changed or is no longer available. Refresh before trying again.',
        );
      }
      final numericCode = int.tryParse(error.code ?? '');
      if ((numericCode != null && numericCode >= 500 && numericCode <= 599) ||
          error.code?.startsWith('08') == true ||
          const {
            'PGRST000',
            'PGRST001',
            'PGRST002',
            'PGRST003',
          }.contains(error.code)) {
        return const AppFailure(
          FailureKind.server,
          'Service temporarily unavailable',
          'Please try again in a little while.',
        );
      }
    }
    if (error is StorageException) {
      if (error.statusCode == '429' ||
          const {
            'toomanyrequests',
            'ratelimit',
          }.contains(error.error?.trim().toLowerCase())) {
        return const AppFailure(
          FailureKind.server,
          'Please wait before retrying',
          'Too many requests were made. Wait a little before trying again.',
        );
      }
      final statusCode = int.tryParse(error.statusCode ?? '');
      if (statusCode != null && statusCode >= 500) {
        return const AppFailure(
          FailureKind.server,
          'Service temporarily unavailable',
          'Please try again in a little while.',
        );
      }
    }
    return AppFailure(FailureKind.unknown, 'Something went wrong', fallback);
  }
}

/// Whether [error] indicates a missing table column (`42703` or `PGRST204`),
/// including when `postgrest`'s `.maybeSingle()` wraps the raw JSON error body
/// in `PostgrestException(code: '400', message: rawBody)`.
bool isMissingColumnPostgrestError(Object error) {
  if (error is! PostgrestException) return false;
  if (error.code == '42703' || error.code == 'PGRST204') return true;
  if (error.code == '400' && error.message.trimLeft().startsWith('{')) {
    try {
      final decoded = jsonDecode(error.message);
      if (decoded is Map) {
        final nestedCode = decoded['code']?.toString();
        return nestedCode == '42703' || nestedCode == 'PGRST204';
      }
    } on FormatException {
      return false;
    }
  }
  return false;
}
