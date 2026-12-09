import 'package:web/web.dart' as web;

const _ssoHomeserverKey = 'det_sso_homeserver';

class SsoSession {
  SsoSession._();

  Uri get redirectUri => currentWebSsoReturnUrl();

  Future<String?> waitForToken() async {
    throw UnsupportedError('Web SSO completes via page redirect');
  }

  Future<void> cancel() async {}
}

Future<SsoSession> startSsoSession() async => SsoSession._();

/// Returns the clean current page URL (without query/fragment) to pass as
/// Matrix `redirectUrl`.
Uri currentWebSsoReturnUrl() {
  final current = Uri.parse(web.window.location.href);
  return current
      .replace(query: '', fragment: '')
      .replace(queryParameters: null);
}

/// Saves [homeserver] in `localStorage` and navigates the browser window to
/// [redirectUrl] to complete Matrix SSO on Web.
void startWebSsoRedirect(Uri redirectUrl, String homeserver) {
  web.window.localStorage.setItem(_ssoHomeserverKey, homeserver);
  web.window.location.assign(redirectUrl.toString());
}

/// Checks if the current browser URL carries a Matrix SSO `loginToken`
/// callback, cleans the URL from browser history, and returns the pending
/// credentials.
({String homeserver, String token})? consumeWebSsoCallback() {
  final current = Uri.parse(web.window.location.href);
  final token =
      current.queryParameters['loginToken'] ??
      current.queryParameters['login_token'];
  if (token == null || token.isEmpty) return null;

  final homeserver = web.window.localStorage.getItem(_ssoHomeserverKey) ?? '';
  web.window.localStorage.removeItem(_ssoHomeserverKey);

  // Strip loginToken from the visible address bar so reloads don't retry it.
  final remaining = Map<String, String>.from(current.queryParameters)
    ..remove('loginToken')
    ..remove('login_token');
  final clean = current.replace(
    queryParameters: remaining.isEmpty ? null : remaining,
  );
  web.window.history.replaceState(null, '', clean.toString());

  if (homeserver.isEmpty) return null;
  return (homeserver: homeserver, token: token);
}
