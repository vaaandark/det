import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:matrix/matrix.dart';

import '../../core/sliding_sync.dart';

const String kMatrixWidgetEventType = 'im.vector.modular.widgets';
const String kDefaultJitsiDomain = 'meet.jit.si';

/// Represents an active Jitsi conference widget attached to a Matrix room.
class JitsiCallInfo {
  const JitsiCallInfo({
    required this.eventType,
    required this.stateKey,
    required this.conferenceId,
    required this.domain,
    required this.audioOnly,
    required this.name,
  });

  final String eventType;
  final String stateKey;
  final String conferenceId;
  final String domain;
  final bool audioOnly;
  final String name;
}

/// Inspects a room's widget state events for an active Jitsi call (compatible
/// with Element, Cinny, and standard `im.vector.modular.widgets` / `m.widget`).
JitsiCallInfo? findActiveJitsiCall(Room room) {
  for (final eventType in const [kMatrixWidgetEventType, 'm.widget']) {
    final byKey = room.states[eventType];
    if (byKey == null) continue;
    for (final entry in byKey.entries) {
      final content = entry.value.content;
      if (content.isEmpty) continue;
      final rawType = content['type'];
      final type = rawType is String ? rawType.toLowerCase() : null;
      if (type != 'jitsi' && type != 'm.jitsi') continue;

      final data = content['data'];
      var domain = kDefaultJitsiDomain;
      var conferenceId = '';
      var audioOnly = false;
      if (data is Map) {
        final rawD = data['domain'];
        final d = rawD is String ? rawD.trim() : null;
        if (d != null && d.isNotEmpty) domain = d;
        final rawCid = data['conferenceId'];
        final cid = rawCid is String ? rawCid.trim() : null;
        if (cid != null && cid.isNotEmpty) conferenceId = cid;
        audioOnly = data['isAudioOnly'] == true;
      }

      if (conferenceId.isEmpty) {
        final rawUrlVal = content['url'];
        final rawUrl = rawUrlVal is String ? rawUrlVal.trim() : '';
        final parsed = Uri.tryParse(rawUrl);
        if (parsed != null && parsed.host.isNotEmpty) {
          if (domain == kDefaultJitsiDomain) domain = parsed.host;
          final qp = parsed.queryParameters['confId'];
          if (qp != null && qp.isNotEmpty) {
            conferenceId = qp;
          } else if (parsed.pathSegments.isNotEmpty) {
            conferenceId = parsed.pathSegments.last;
          }
        }
      }
      if (conferenceId.isEmpty) continue;

      final rawName = content['name'];
      final name = rawName is String ? rawName.trim() : null;
      return JitsiCallInfo(
        eventType: eventType,
        stateKey: entry.key,
        conferenceId: conferenceId,
        domain: domain,
        audioOnly: audioOnly,
        name: (name != null && name.isNotEmpty) ? name : 'Jitsi',
      );
    }
  }
  return null;
}

/// Builds a direct browser URL to join [call] on its Jitsi server.
Uri buildJitsiConferenceUrl(
  JitsiCallInfo call, {
  String? displayName,
  bool? audioOnly,
}) {
  final cleanDomain = call.domain
      .replaceFirst(RegExp(r'^https?://'), '')
      .replaceAll(RegExp(r'/+$'), '');
  final effectiveAudioOnly = audioOnly ?? call.audioOnly;
  final fragmentParts = <String>[
    'config.disableDeepLinking=true',
    'config.startWithVideoMuted=${effectiveAudioOnly ? 'true' : 'false'}',
    'config.prejoinPageEnabled=true',
    if (displayName != null && displayName.trim().isNotEmpty)
      'userInfo.displayName=${Uri.encodeComponent('"${displayName.trim()}"')}',
  ];
  return Uri.https(
    cleanDomain,
    '/${Uri.encodeComponent(call.conferenceId)}',
  ).replace(fragment: fragmentParts.join('&'));
}

/// Deterministic, URL-safe conference ID derived from [roomId].
String jitsiConferenceIdForRoom(String roomId) {
  final digest = sha256.convert(utf8.encode(roomId)).toString();
  return 'det_${digest.substring(0, 20)}';
}

/// Publishes a standard Matrix Jitsi widget state event in [room] so all
/// participants (in det, Cinny, or Element) see and can join the call.
Future<JitsiCallInfo> startJitsiCall(
  Room room, {
  String domain = kDefaultJitsiDomain,
  bool audioOnly = false,
}) async {
  final cleanDomain = domain.trim().isEmpty
      ? kDefaultJitsiDomain
      : domain
            .trim()
            .replaceFirst(RegExp(r'^https?://'), '')
            .replaceAll(RegExp(r'/+$'), '');
  final conferenceId = jitsiConferenceIdForRoom(room.id);
  final stateKey = 'jitsi_$conferenceId';
  final url = 'https://$cleanDomain/$conferenceId';

  await room.client.setRoomStateWithKey(
    room.id,
    kMatrixWidgetEventType,
    stateKey,
    {
      'type': 'jitsi',
      'id': stateKey,
      'name': 'Jitsi',
      'url': url,
      'creatorUserId': room.client.userID,
      'data': {
        'conferenceId': conferenceId,
        'domain': cleanDomain,
        'isAudioOnly': audioOnly,
      },
    },
  );
  await SlidingSyncController.syncOnce(room.client).catchError((_) {});

  return JitsiCallInfo(
    eventType: kMatrixWidgetEventType,
    stateKey: stateKey,
    conferenceId: conferenceId,
    domain: cleanDomain,
    audioOnly: audioOnly,
    name: 'Jitsi',
  );
}

/// Ends an active Jitsi call in [room] by clearing its widget state event.
Future<void> endJitsiCall(Room room, JitsiCallInfo call) async {
  await room.client.setRoomStateWithKey(
    room.id,
    call.eventType,
    call.stateKey,
    {},
  );
  await SlidingSyncController.syncOnce(room.client).catchError((_) {});
}
