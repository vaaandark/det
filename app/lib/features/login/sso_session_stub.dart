class SsoSession {
  SsoSession._();

  Uri get redirectUri => Uri.parse('http://127.0.0.1/');

  Future<String?> waitForToken() async {
    throw UnsupportedError('SSO callback is not available on this platform');
  }

  Future<Uri> waitForOidcUri() async {
    throw UnsupportedError('OIDC callback is not available on this platform');
  }

  Future<void> cancel() async {}
}

Future<SsoSession> startSsoSession() async {
  throw UnsupportedError('SSO callback is not available on this platform');
}

Uri currentWebSsoReturnUrl() => Uri.parse('http://127.0.0.1/');

void startWebSsoRedirect(Uri redirectUrl, String homeserver) {}

({String homeserver, String token})? consumeWebSsoCallback() => null;

void startWebOidcRedirect(
  Uri authUri, {
  required Map<String, Object?> pendingState,
}) {}

({Map<String, Object?> pendingState, Uri callbackUri})?
consumeWebOidcCallback() => null;
