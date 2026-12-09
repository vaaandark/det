class SsoSession {
  SsoSession._();

  Uri get redirectUri => Uri.parse('http://127.0.0.1/');

  Future<String?> waitForToken() async {
    throw UnsupportedError('SSO callback is not available on this platform');
  }

  Future<void> cancel() async {}
}

Future<SsoSession> startSsoSession() async {
  throw UnsupportedError('SSO callback is not available on this platform');
}
