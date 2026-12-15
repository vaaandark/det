import 'dart:convert';

import 'package:matrix/matrix.dart';

import 'error_log.dart';

/// A LiveKit SFU focus advertised via MSC4143 (`org.matrix.msc4143.rtc_foci`).
class LiveKitFocus {
  const LiveKitFocus({required this.serviceUrl, this.type = 'livekit'});

  final Uri serviceUrl;
  final String type;
}

/// Short-lived LiveKit SFU room credentials returned by `lk-jwt-service`
/// (`POST <livekit_service_url>/sfu/get`).
class LiveKitSfuCredentials {
  const LiveKitSfuCredentials({required this.url, required this.jwt});

  final Uri url;
  final String jwt;
}

/// Extracts LiveKit SFU foci from a Matrix `/.well-known/matrix/client` JSON
/// payload, supporting both `org.matrix.msc4143.rtc_foci` and stable `rtc_foci`.
List<LiveKitFocus> parseRtcFociFromWellKnown(Map<String, Object?> wellKnown) {
  final raw = wellKnown['org.matrix.msc4143.rtc_foci'] ?? wellKnown['rtc_foci'];
  if (raw is! List) return const [];
  final foci = <LiveKitFocus>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final rawType = item['type'];
    final rawUrl = item['livekit_service_url'];
    final type = rawType is String ? rawType.trim() : null;
    final urlStr = rawUrl is String ? rawUrl.trim() : null;
    if (type != 'livekit' || urlStr == null || urlStr.isEmpty) continue;
    final uri = Uri.tryParse(urlStr);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      foci.add(LiveKitFocus(serviceUrl: uri, type: type!));
    }
  }
  return foci;
}

/// Discovers the homeserver's LiveKit SFU focus via `/.well-known/matrix/client`.
Future<LiveKitFocus?> discoverLiveKitFocus(Client client) async {
  final homeserver = client.homeserver;
  if (homeserver == null) return null;
  try {
    final wellKnownUri = homeserver.resolve('/.well-known/matrix/client');
    final resp = await client.httpClient
        .get(wellKnownUri)
        .timeout(const Duration(seconds: 4));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map) return null;
    final foci = parseRtcFociFromWellKnown(Map<String, Object?>.from(decoded));
    return foci.isEmpty ? null : foci.first;
  } on Object catch (e, s) {
    DetErrorLog.warn('matrix_rtc_livekit:55', e, s);
    return null;
  }
}

/// Exchanges a Matrix OpenID token with `lk-jwt-service` (`POST /sfu/get`) for
/// LiveKit room WebSocket URL and JWT per MSC4143 / MSC4195.
Future<LiveKitSfuCredentials> requestLiveKitSfuCredentials(
  Client client, {
  required String roomId,
  required LiveKitFocus focus,
}) async {
  final userId = client.userID;
  final deviceId = client.deviceID;
  if (userId == null || deviceId == null) {
    throw StateError('Matrix client is not logged in');
  }
  final openId = await client.requestOpenIdToken(userId, const {});
  final endpoint = focus.serviceUrl.resolve('sfu/get');
  final resp = await client.httpClient
      .post(
        endpoint,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'room': roomId,
          'device_id': deviceId,
          'openid_token': {
            'access_token': openId.accessToken,
            'expires_in': openId.expiresIn,
            'matrix_server_name': openId.matrixServerName,
            'token_type': openId.tokenType,
          },
        }),
      )
      .timeout(const Duration(seconds: 6));
  if (resp.statusCode < 200 || resp.statusCode >= 300) {
    throw Exception('LiveKit JWT service returned HTTP ${resp.statusCode}');
  }
  final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
  if (decoded is! Map) {
    throw const FormatException('Invalid LiveKit JWT response');
  }
  final rawUrl = decoded['url'];
  final rawJwt = decoded['jwt'];
  final url = rawUrl is String ? Uri.tryParse(rawUrl) : null;
  final jwt = rawJwt is String ? rawJwt : null;
  if (url == null || jwt == null || jwt.isEmpty) {
    throw const FormatException('Missing url or jwt in LiveKit response');
  }
  return LiveKitSfuCredentials(url: url, jwt: jwt);
}

/// Builds a pre-filled Element Call URL for a Matrix room when joining an
/// external LiveKit SFU conference advertised by the homeserver.
Uri buildElementCallLaunchUrl({
  required String roomId,
  required String livekitServiceUrl,
  String baseUrl = 'https://call.element.io',
}) {
  final base = Uri.parse(baseUrl);
  return base.replace(
    path: '/room/',
    fragment: Uri(
      queryParameters: {
        'roomId': roomId,
        'perParticipantE2EE': 'true',
        'livekit_service_url': livekitServiceUrl,
      },
    ).query,
  );
}
