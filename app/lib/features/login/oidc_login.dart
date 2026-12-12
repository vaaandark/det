import 'dart:convert';

import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/error_log.dart';

/// Parsed OAuth 2.0 / OIDC authorization callback parameters.
class OidcCallbackParams {
  const OidcCallbackParams({
    this.code,
    this.state,
    this.error,
    this.errorDescription,
  });

  final String? code;
  final String? state;
  final String? error;
  final String? errorDescription;

  bool get isSuccess =>
      code != null && code!.isNotEmpty && state != null && state!.isNotEmpty;
}

/// Extracts OIDC `code`, `state`, and `error` parameters from either the URL
/// query string (`response_mode=query`, used on native loopback) or the URL
/// fragment (`response_mode=fragment`, used on HTTPS Web deployments).
OidcCallbackParams parseOidcCallbackParams(Uri uri) {
  final params = <String, String>{};
  if (uri.fragment.isNotEmpty) {
    try {
      params.addAll(Uri.splitQueryString(uri.fragment));
    } on Object catch (e, s) {
      DetErrorLog.warn('oidc_login:32', e, s);
      // Ignore non-query fragments.
    }
  }
  params.addAll(uri.queryParameters);
  return OidcCallbackParams(
    code: params['code']?.trim(),
    state: params['state']?.trim(),
    error: params['error']?.trim(),
    errorDescription: params['error_description']?.trim(),
  );
}

/// Caches dynamically registered OIDC `client_id` values (MSC2966) per issuer
/// and application type so repeated logins reuse the same client registration.
abstract final class OidcClientCache {
  static const String _prefPrefix = 'oidc.client.v1.';

  static String _cacheKey(
    String issuer,
    OidcApplicationType appType,
    Uri redirectBase,
  ) {
    final normalizedRedirect =
        appType == OidcApplicationType.native && redirectBase.scheme == 'http'
        ? redirectBase.replace(port: 80).toString()
        : redirectBase.toString();
    return '$_prefPrefix${appType.name}|$issuer|$normalizedRedirect';
  }

  static Future<OidcClientData?> load({
    required String issuer,
    required OidcApplicationType appType,
    required Uri redirectBase,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey(issuer, appType, redirectBase));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return OidcClientData.fromJson(Map<String, Object?>.from(decoded));
    } on Object catch (e, s) {
      DetErrorLog.warn('oidc_login:74', e, s);
      return null;
    }
  }

  static Future<void> save({
    required String issuer,
    required OidcApplicationType appType,
    required Uri redirectBase,
    required OidcClientData data,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey(issuer, appType, redirectBase),
        jsonEncode({
          'client_id': data.clientId,
          ...data.clientInformation.toJson(),
        }),
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('oidc_login:94', e, s);
    }
  }

  static Future<void> clear({
    required String issuer,
    required OidcApplicationType appType,
    required Uri redirectBase,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey(issuer, appType, redirectBase));
    } on Object catch (e, s) {
      DetErrorLog.warn('oidc_login:105', e, s);
    }
  }
}

/// Checks whether [client]'s currently discovered homeserver advertises native
/// Matrix OIDC / MAS metadata (`/_matrix/client/v1/auth_metadata` / MSC2965).
Future<GetAuthMetadataResponse?> discoverOidcMetadata(Client client) async {
  try {
    final meta = await client.getAuthMetadata();
    if (meta.authorizationEndpoint.toString().isEmpty ||
        meta.tokenEndpoint.toString().isEmpty) {
      return null;
    }
    return meta;
  } on Object catch (e, s) {
    DetErrorLog.warn('oidc_login:119', e, s);
    return null;
  }
}

/// Registers (or loads from cache) a dynamic OIDC client for `det` via MSC2966.
Future<OidcClientData> ensureDetOidcClient({
  required Client client,
  required GetAuthMetadataResponse metadata,
  required Uri redirectUri,
  required bool isWeb,
}) async {
  // MSC2966 requires `web` clients to use https redirect & client URIs. Local
  // `http://localhost` web development falls back to `native` loopback rules.
  final useWebAppType = isWeb && redirectUri.scheme == 'https';
  final appType = useWebAppType
      ? OidcApplicationType.web
      : OidcApplicationType.native;
  final cached = await OidcClientCache.load(
    issuer: metadata.issuer.toString(),
    appType: appType,
    redirectBase: redirectUri,
  );
  if (cached != null) return cached;

  final clientUri = useWebAppType
      ? Uri(
          scheme: redirectUri.scheme,
          host: redirectUri.host,
          port: redirectUri.hasPort ? redirectUri.port : null,
          path: redirectUri.path,
        )
      : Uri.parse('https://vaaandark.top/det/');
  final registered = await client.registerOidcClient(
    redirectUris: [redirectUri],
    applicationType: appType,
    clientInformation: OidcClientInformation(
      clientName: 'det',
      clientUri: clientUri,
      logoUri: null,
      tosUri: null,
      policyUri: null,
    ),
  );
  await OidcClientCache.save(
    issuer: metadata.issuer.toString(),
    appType: appType,
    redirectBase: redirectUri,
    data: registered,
  );
  return registered;
}

/// Serializes a pending web OIDC PKCE session for `localStorage` persistence
/// across the browser redirect.
Map<String, Object?> encodePendingWebOidc({
  required String homeserver,
  required OidcLoginSession session,
}) => {
  'homeserver': homeserver,
  'client_id': session.oidcClientData.clientId,
  'client_name': session.oidcClientData.clientInformation.clientName,
  'client_uri': session.oidcClientData.clientInformation.clientUri.toString(),
  'auth_uri': session.authenticationUri.toString(),
  'redirect_uri': session.redirectUri.toString(),
  'code_verifier': session.codeVerifier,
  'state': session.state,
};

/// Reconstructs a stored web OIDC PKCE session from `localStorage`.
({String homeserver, OidcLoginSession session})? decodePendingWebOidc(
  Map<String, Object?> raw,
) {
  final homeserver = raw['homeserver'] as String?;
  final clientId = raw['client_id'] as String?;
  final authUri = Uri.tryParse(raw['auth_uri'] as String? ?? '');
  final redirectUri = Uri.tryParse(raw['redirect_uri'] as String? ?? '');
  final codeVerifier = raw['code_verifier'] as String?;
  final state = raw['state'] as String?;
  if (homeserver == null ||
      homeserver.isEmpty ||
      clientId == null ||
      clientId.isEmpty ||
      authUri == null ||
      redirectUri == null ||
      codeVerifier == null ||
      codeVerifier.isEmpty ||
      state == null ||
      state.isEmpty) {
    return null;
  }
  final clientUri =
      Uri.tryParse(raw['client_uri'] as String? ?? '') ??
      Uri.parse('https://vaaandark.top/det/');
  final clientData = OidcClientData(
    clientId: clientId,
    clientIdIssuedAt: null,
    clientInformation: OidcClientInformation(
      clientName: (raw['client_name'] as String?) ?? 'det',
      clientUri: clientUri,
      logoUri: null,
      tosUri: null,
      policyUri: null,
    ),
    additionalProperties: const {},
  );
  return (
    homeserver: homeserver,
    session: OidcLoginSession(
      oidcClientData: clientData,
      authenticationUri: authUri,
      redirectUri: redirectUri,
      codeVerifier: codeVerifier,
      state: state,
    ),
  );
}
