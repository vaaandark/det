import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/error_log.dart';

/// Returns `true` only for the loopback callback path (`/sso-callback`),
/// ignoring browser side-requests such as `/favicon.ico`.
bool isSsoCallbackPath(Uri uri) => uri.path == '/sso-callback';

/// Waits for the homeserver or OIDC provider to redirect the browser back to a
/// loopback URL after SSO / OIDC login. This avoids registering a custom URL
/// scheme on every platform.
class SsoSession {
  SsoSession._(this._server);

  final HttpServer _server;
  bool _closed = false;

  Uri get redirectUri =>
      Uri.parse('http://127.0.0.1:${_server.port}/sso-callback');

  Future<Uri> _waitForCallbackUri() async {
    final completer = Completer<Uri>();
    final sub = _server.listen(
      (request) async {
        final uri = request.uri;
        request.response.persistentConnection = false;
        request.response.headers.set(HttpHeaders.connectionHeader, 'close');
        if (!isSsoCallbackPath(uri)) {
          request.response.statusCode = HttpStatus.notFound;
          request.response.contentLength = 0;
          await request.response.close();
          return;
        }
        final htmlBytes = utf8.encode(
          '<!doctype html><meta charset="utf-8">'
          '<title>det</title>'
          '<body style="font-family:sans-serif;padding:40px">'
          '<h2>登录完成</h2><p>可以关闭此页面并返回 det。</p></body>',
        );
        request.response.headers.contentType = ContentType.html;
        request.response.contentLength = htmlBytes.length;
        request.response.add(htmlBytes);
        await request.response.flush();
        await request.response.close();
        if (!completer.isCompleted) {
          completer.complete(uri);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('SSO session closed before callback was received'),
          );
        }
      },
    );
    try {
      return await completer.future;
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await cancel();
      unawaited(sub.cancel());
    }
  }

  Future<String?> waitForToken() async {
    final uri = await _waitForCallbackUri();
    return uri.queryParameters['loginToken'] ??
        uri.queryParameters['login_token'];
  }

  Future<Uri> waitForOidcUri() => _waitForCallbackUri();

  Future<void> cancel() async {
    if (_closed) return;
    _closed = true;
    try {
      await _server.close(force: true);
    } on Object catch (e, s) {
      DetErrorLog.debug('sso_session_io:82', e, s);
      // Already closed.
    }
  }
}

Future<SsoSession> startSsoSession() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  return SsoSession._(server);
}

Uri currentWebSsoReturnUrl() => Uri.parse('http://127.0.0.1/');

void startWebSsoRedirect(Uri redirectUrl, String homeserver) {}

({String homeserver, String token})? consumeWebSsoCallback() => null;

void startWebOidcRedirect(
  Uri authUri, {
  required Map<String, Object?> pendingState,
}) {
  // No-op on native platforms; native uses loopback SsoSession.
  jsonEncode(pendingState);
}

({Map<String, Object?> pendingState, Uri callbackUri})?
consumeWebOidcCallback() => null;
