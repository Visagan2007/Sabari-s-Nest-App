import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/network/app_failure.dart';
import 'package:hostel_admin/core/network/transport_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('AppFailure classification gaps', () {
    test('AuthException with HTTP 401 requires sign-in', () {
      final failure = AppFailure.from(
        const AuthException('Unauthorized', statusCode: '401'),
      );
      expect(failure.kind, FailureKind.sessionExpired);
      expect(failure.requiresSignIn, isTrue);
    });

    test('StorageException 429 and rate-limit errors map to retry wait', () {
      for (final error in const [
        StorageException('rate limited', statusCode: '429'),
        StorageException('rate limited', error: 'TooManyRequests'),
        StorageException('rate limited', error: 'rateLimit'),
      ]) {
        final failure = AppFailure.from(error);
        expect(failure.kind, FailureKind.server);
        expect(failure.title, 'Please wait before retrying');
      }
    });

    test('AuthRetryableFetchException respects HTTP status codes', () {
      expect(
        AppFailure.from(AuthRetryableFetchException()).kind,
        FailureKind.connection,
      );
      expect(
        AppFailure.from(AuthRetryableFetchException(), offline: true).kind,
        FailureKind.offline,
      );
      expect(
        AppFailure.from(AuthRetryableFetchException(statusCode: '408')).kind,
        FailureKind.timeout,
      );

      final rateLimited = AppFailure.from(
        AuthRetryableFetchException(statusCode: '429'),
      );
      expect(rateLimited.kind, FailureKind.server);
      expect(rateLimited.title, 'Please wait before retrying');

      expect(
        AppFailure.from(AuthRetryableFetchException(statusCode: '503')).kind,
        FailureKind.server,
      );
    });

    test('Postgres 57014 statement_timeout maps to timeout', () {
      const error = PostgrestException(
        message: 'canceling statement due to statement timeout',
        code: '57014',
      );
      expect(AppFailure.from(error).kind, FailureKind.timeout);
      expect(AppFailure.from(error, offline: true).kind, FailureKind.timeout);
    });

    test(
      'isSocketFailure matches SocketException, TlsException, HttpException',
      () {
        expect(isSocketFailure(const SocketException('reset')), isTrue);
        expect(isSocketFailure(const TlsException('handshake')), isTrue);
        expect(isSocketFailure(const HttpException('closed')), isTrue);
        expect(isSocketFailure(StateError('other')), isFalse);

        expect(
          AppFailure.from(const TlsException('handshake')).kind,
          FailureKind.connection,
        );
        expect(
          AppFailure.from(const HttpException('closed'), offline: true).kind,
          FailureKind.offline,
        );
      },
    );
  });
}
