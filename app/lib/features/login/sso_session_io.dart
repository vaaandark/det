import 'dart:io';

/// Waits for the homeserver to redirect the browser back to a loopback URL
/// after SSO. This avoids registering a custom URL scheme on every platform.
class SsoSession {
  SsoSession._(this._server);

  final HttpServer _server;

  Uri get redirectUri =>
      Uri.parse('http://127.0.0.1:${_server.port}/sso-callback');

  Future<String?> waitForToken() async {
    final request = await _server.first;
    final token =
        request.uri.queryParameters['loginToken'] ??
        request.uri.queryParameters['login_token'];
    request.response.headers.contentType = ContentType.html;
    request.response.write(
      '<!doctype html><meta charset="utf-8">'
      '<title>det</title>'
      '<body style="font-family:sans-serif;padding:40px">'
      '<h2>登录完成</h2><p>可以关闭此页面并返回 det。</p></body>',
    );
    await request.response.close();
    await cancel();
    return token;
  }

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
