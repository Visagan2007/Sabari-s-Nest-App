import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/network/app_failure.dart';

/// Keeps a restored resident dashboard read-only until account verification.
class AccountWriteGuard {
  static final instance = AccountWriteGuard();

  bool verified = false;

  http.Client wrap(
    Uri projectUri, {
    http.Client? inner,
    Duration authTimeout = const Duration(seconds: 20),
  }) => _AccountServiceClient(
    projectUri,
    this,
    inner ?? http.Client(),
    authTimeout,
  );
}

class _AccountServiceClient extends http.BaseClient {
  _AccountServiceClient(
    Uri projectUri,
    this._guard,
    this._inner,
    this._authTimeout,
  ) : _origin = projectUri.origin,
      _basePath = projectUri.path.replaceFirst(RegExp(r'/+$'), '');

  final String _origin;
  final String _basePath;
  final AccountWriteGuard _guard;
  final http.Client _inner;
  final Duration _authTimeout;

  static const _readMethods = {'GET', 'HEAD', 'OPTIONS'};
  static const _readRpcs = {
    '/rest/v1/rpc/get_my_payment_summary',
    '/rest/v1/rpc/get_my_roommates',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final url = request.url;
    final path = url.path;
    if (url.origin == _origin &&
        request.method == 'POST' &&
        request is http.Request) {
      if (path == '$_basePath/auth/v1/token' &&
          const {
            'password',
            'refresh_token',
          }.contains(url.queryParameters['grant_type'])) {
        return _sendAuth(request, _authTimeout);
      }
      if (path == '$_basePath/auth/v1/logout') {
        return _sendAuth(request, const Duration(seconds: 8));
      }
    }
    if (_guard.verified ||
        url.origin != _origin ||
        !path.startsWith('$_basePath/') ||
        _readMethods.contains(request.method) ||
        path.startsWith('$_basePath/auth/v1/') ||
        (request.method == 'POST' &&
            _readRpcs.contains(path.substring(_basePath.length)))) {
      return _inner.send(request);
    }
    return Future.error(const AccountVerificationRequiredException());
  }

  Future<http.StreamedResponse> _sendAuth(
    http.Request request,
    Duration timeout,
  ) {
    final abort = Completer<void>();
    final attempt =
        http.AbortableRequest(
            request.method,
            request.url,
            abortTrigger: abort.future,
          )
          ..headers.addAll(request.headers)
          ..bodyBytes = request.bodyBytes
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection;
    // GoTrue saves a successful password response as soon as it reads the
    // body. Bound the full exchange before handing any response to the SDK.
    return _bufferResponse(attempt).timeout(
      timeout,
      onTimeout: () {
        abort.complete();
        throw const AccountRequestTimeoutException();
      },
    );
  }

  Future<http.StreamedResponse> _bufferResponse(http.Request request) async {
    final response = await _inner.send(request);
    final body = await response.stream.toBytes();
    return http.StreamedResponse(
      Stream.value(body),
      response.statusCode,
      headers: response.headers,
      contentLength: body.length,
      request: response.request,
      reasonPhrase: response.reasonPhrase,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
    );
  }

  @override
  void close() => _inner.close();
}
