import 'dart:convert';

import 'package:web/web.dart' as web;

const _ssoHomeserverKey = 'det_sso_homeserver';
const _oidcPendingKey = 'det_oidc_pending';

class SsoSession {
  SsoSession._();

  Uri get redirectUri => currentWebSsoReturnUrl();

  Future<String?> waitForToken() async {
    throw UnsupportedError('Web SSO completes via page redirect');
  }

  Future<Uri> waitForOidcUri() async {
    throw UnsupportedError('Web OIDC completes via page redirect');
  }

  Future<void> cancel() async {}
}

Future<SsoSession> startSsoSession() async => SsoSession._();

/// Returns the clean current page URL (without query/fragment) to pass as
/// Matrix `redirectUrl` or OIDC `redirect_uri`.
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

/// Persists the PKCE OIDC session in `localStorage` and navigates the browser
/// window to [authUri].
void startWebOidcRedirect(
  Uri authUri, {
  required Map<String, Object?> pendingState,
}) {
  web.window.localStorage.setItem(_oidcPendingKey, jsonEncode(pendingState));
  web.window.location.assign(authUri.toString());
}

/// Checks if the current browser URL carries an OIDC `code`/`state` or `error`
/// callback (in either query or fragment), strips it from browser history, and
/// returns the stored pending PKCE state.
({Map<String, Object?> pendingState, Uri callbackUri})?
consumeWebOidcCallback() {
  final rawPending = web.window.localStorage.getItem(_oidcPendingKey);
  if (rawPending == null || rawPending.isEmpty) return null;

  final current = Uri.parse(web.window.location.href);
  final fragParams = current.fragment.isNotEmpty
      ? Uri.splitQueryString(current.fragment)
      : const <String, String>{};
  final hasCode =
      current.queryParameters.containsKey('code') ||
      fragParams.containsKey('code');
  final hasError =
      current.queryParameters.containsKey('error') ||
      fragParams.containsKey('error');
  if (!hasCode && !hasError) return null;

  web.window.localStorage.removeItem(_oidcPendingKey);
  final clean = current
      .replace(query: '', fragment: '')
      .replace(queryParameters: null);
  web.window.history.replaceState(null, '', clean.toString());

  try {
    final decoded = jsonDecode(rawPending);
    if (decoded is Map) {
      return (
        pendingState: Map<String, Object?>.from(decoded),
        callbackUri: current,
      );
    }
  } catch (_) {}
  return null;
}
