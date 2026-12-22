import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/network/app_failure.dart';

/// Keeps a restored resident dashboard read-only until account verification.
class AccountWriteGuard {
  static final instance = AccountWriteGuard();

  bool verified = false;
  int _wrapEpoch = 0;

  http.Client wrap(
    Uri projectUri, {
    http.Client? inner,
    Duration authTimeout = const Duration(seconds: 20),
  }) {
    verified = false;
    return _AccountServiceClient(
      projectUri,
      this,
      ++_wrapEpoch,
      inner ?? http.Client(),
      authTimeout,
    );
  }
}

class _AccountServiceClient extends http.BaseClient {
  _AccountServiceClient(
    Uri projectUri,
    this._guard,
    this._epoch,
    this._inner,
    this._authTimeout,
  ) : _origin = projectUri.origin,
      _basePath = projectUri.path.replaceFirst(_trailingSlashPattern, '');

  static final RegExp _trailingSlashPattern = RegExp(r'/+$');

  final String _origin;
  final String _basePath;
  final AccountWriteGuard _guard;
  final int _epoch;
  final http.Client _inner;
  final Duration _authTimeout;

  static const _signupTimeout = Duration(seconds: 15);
  static const _readMethods = {'GET', 'HEAD', 'OPTIONS'};
  static const _readRpcs = {
    '/rest/v1/rpc/get_my_payment_summary',
    '/rest/v1/rpc/get_my_roommates',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final url = request.url;
    final path = url.path;
    final method = request.method.toUpperCase();
    if (url.origin == _origin && method == 'POST' && request is http.Request) {
      if (path == '$_basePath/auth/v1/token' &&
          const {
            'password',
            'refresh_token',
          }.contains(url.queryParameters['grant_type'])) {
        return _sendAuth(request, method, _authTimeout);
      }
      if (path == '$_basePath/auth/v1/signup') {
        final signupTimeout = _authTimeout < _signupTimeout
            ? _authTimeout
            : _signupTimeout;
        return _sendAuth(request, method, signupTimeout);
      }
      if (path == '$_basePath/auth/v1/logout') {
        return _sendAuth(request, method, const Duration(seconds: 8));
      }
    }
    if ((_guard.verified && _guard._wrapEpoch == _epoch) ||
        url.origin != _origin ||
        !path.startsWith('$_basePath/') ||
        _readMethods.contains(method) ||
        path.startsWith('$_basePath/auth/v1/') ||
        (method == 'POST' &&
            _readRpcs.contains(path.substring(_basePath.length)))) {
      return _inner.send(request);
    }
    return Future.error(const AccountVerificationRequiredException());
  }

  Future<http.StreamedResponse> _sendAuth(
    http.Request request,
    String method,
    Duration timeout,
  ) {
    final abort = Completer<void>();
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger
            .whenComplete(() {
              if (!abort.isCompleted) abort.complete();
            })
            .catchError((Object _, StackTrace _) {}),
      );
    }
    final attempt =
        http.AbortableRequest(method, request.url, abortTrigger: abort.future)
          ..headers.addAll(request.headers)
          ..bodyBytes = request.bodyBytes
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..persistentConnection = request.persistentConnection;
    // GoTrue saves a successful password or autoconfirm signup response as
    // soon as it reads the body. Bound the full exchange before handing any
    // response to the SDK.
    return _bufferResponse(attempt).timeout(
      timeout,
      onTimeout: () {
        if (!abort.isCompleted) abort.complete();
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
  void close() {
    if (_guard._wrapEpoch == _epoch) _guard.verified = false;
    _inner.close();
  }
}
