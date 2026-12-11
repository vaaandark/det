import 'dart:convert';
import 'dart:io';

/// Waits for the homeserver or OIDC provider to redirect the browser back to a
/// loopback URL after SSO / OIDC login. This avoids registering a custom URL
/// scheme on every platform.
class SsoSession {
  SsoSession._(this._server);

  final HttpServer _server;

  Uri get redirectUri =>
      Uri.parse('http://127.0.0.1:${_server.port}/sso-callback');

  Future<Uri> _waitForCallbackUri() async {
    Uri? matched;
    try {
      await for (final request in _server) {
        final uri = request.uri;
        if (uri.path != '/sso-callback') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          continue;
        }
        request.response.persistentConnection = false;
        request.response.headers.contentType = ContentType.html;
        request.response.write(
          '<!doctype html><meta charset="utf-8">'
          '<title>det</title>'
          '<body style="font-family:sans-serif;padding:40px">'
          '<h2>登录完成</h2><p>可以关闭此页面并返回 det。</p></body>',
        );
        await request.response.close();
        matched = uri;
        break;
      }
    } finally {
      if (matched != null) {
        try {
          await _server.close();
        } catch (_) {}
      } else {
        await cancel();
      }
    }
    if (matched != null) return matched;
    throw StateError('SSO session closed before callback was received');
  }

  Future<String?> waitForToken() async {
    final uri = await _waitForCallbackUri();
    return uri.queryParameters['loginToken'] ??
        uri.queryParameters['login_token'];
  }

  Future<Uri> waitForOidcUri() => _waitForCallbackUri();

  Future<void> cancel() async {
    try {
      await _server.close(force: true);
    } catch (_) {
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
