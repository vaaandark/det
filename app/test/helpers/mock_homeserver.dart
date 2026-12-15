import 'dart:convert';

import 'package:det/core/sliding_sync_translator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stateful in-memory Matrix Client-Server mock homeserver for unit, widget,
/// and end-to-end integration tests.
///
/// Supports both MSC4186 Simplified Sliding Sync (with Synapse
/// `SlidingSyncBody` request validation) and legacy `/_matrix/client/v3/sync`,
/// plus messaging, edits, redactions, reactions, state updates, room
/// management, push rules, user directory, profiles, and UIA device flows.
class MockMatrixHomeserver {
  MockMatrixHomeserver({
    this.homeserverUri = 'https://hs.test',
    this.userId = '@alice:hs.test',
    this.deviceId = 'DETTEST01',
    this.accessToken = 'syt_mock_token',
    this.displayName = 'Alice',
    this.supportsSlidingSync = true,
    this.failSlidingSyncWith404 = false,
    this.validateSynapseSlidingSyncBody = true,
    this.uiaStages = const ['m.login.dummy'],
  });

  final String homeserverUri;
  final String userId;
  final String deviceId;
  final String accessToken;
  String displayName;
  String? avatarUrl;

  bool supportsSlidingSync;
  bool failSlidingSyncWith404;
  bool validateSynapseSlidingSyncBody;
  List<String> uiaStages;

  /// When set to a positive integer, the next N Sliding Sync polls return
  /// `400 M_UNKNOWN_POS` before succeeding.
  int injectUnknownPosCount = 0;

  /// Optional Matrix errcode returned by `POST /_matrix/client/v3/login`
  /// (e.g. `'M_FORBIDDEN'` or `'M_USER_DEACTIVATED'`).
  String? failLoginErrcode;

  /// Login flows advertised by `GET /_matrix/client/v3/login`.
  List<Map<String, Object?>> loginFlows = const [
    {'type': 'm.login.password'},
  ];

  /// When set, `POST /_matrix/client/v3/register` requires a registration token
  /// via Matrix UIA (`m.login.registration_token`) matching this string.
  String? requiredRegistrationToken;

  /// When true, `POST /_matrix/client/v3/search` returns 500.
  bool failSearch = false;

  /// Page size used by `POST /_matrix/client/v3/search` pagination.
  int searchPageSize = 30;

  /// When > 0, the next N `PUT /send/` calls commit the event on the server
  /// (bound to `txid`) and then return HTTP 503 to simulate a dropped response.
  int dropSendResponseAfterCommitCount = 0;

  final Map<String, String> _txidToEventId = <String, String>{};
  final List<String> sentTxids = <String>[];

  int slidingSyncCount = 0;
  int standardSyncCount = 0;
  int _eventSeq = 100;
  int _posSeq = 0;
  int _toDeviceSeq = 1;

  final List<({String method, Uri url, String body})> requestLog = [];
  final List<Map<String, Object?>> slidingSyncBodies = [];
  final List<String> sentMessages = [];
  final List<String> deletedDeviceIds = [];
  final Map<String, Map<String, Object?>> rooms = {};
  final Map<String, List<Map<String, Object?>>> roomTimelines = {};
  final Map<String, List<Map<String, Object?>>> roomState = {};
  final Map<String, Map<String, Object?>> globalAccountData = {};
  final Map<String, List<Map<String, Object?>>> roomAccountData = {};
  final Map<String, List<Map<String, Object?>>> invites = {};
  final Set<String> leftRooms = {};
  final List<Map<String, Object?>> devices = [
    {
      'device_id': 'DETTEST01',
      'display_name': 'Det Linux',
      'last_seen_ip': '127.0.0.1',
      'last_seen_ts': 1700000000000,
    },
    {
      'device_id': 'OLDPHONE2',
      'display_name': 'Old Android',
      'last_seen_ip': '10.0.0.2',
      'last_seen_ts': 1699000000000,
    },
  ];
  final List<Map<String, Object?>> directoryUsers = [
    {
      'user_id': '@bob:hs.test',
      'display_name': 'Bob Builder',
      'avatar_url': null,
    },
    {
      'user_id': '@carol:hs.test',
      'display_name': 'Carol Danvers',
      'avatar_url': null,
    },
  ];
  final List<Map<String, Object?>> publicRooms = [
    {
      'room_id': '!public:hs.test',
      'name': 'General Matrix',
      'canonical_alias': '#general:hs.test',
      'topic': 'Public community room',
      'num_joined_members': 42,
      'world_readable': true,
      'guest_can_join': false,
    },
  ];
  final List<Map<String, Object?>> pushKeywordRules = [];

  /// Optional LiveKit SFU URL advertised in `/.well-known/matrix/client`.
  String? livekitServiceUrl;

  /// Custom Space hierarchy chunks returned by `GET /_matrix/client/v1/rooms/{id}/hierarchy`.
  final Map<String, List<Map<String, Object?>>> spaceHierarchies = {};
  bool failSpaceHierarchy = false;

  /// Seeds a joined room with baseline state and optional initial messages.
  void seedRoom({
    required String roomId,
    String? name,
    String? topic,
    bool encrypted = false,
    bool isSpace = false,
    bool isDm = false,
    List<String> spaceChildren = const [],
    List<Map<String, Object?>> heroes = const [],
    List<Map<String, Object?>> messages = const [],
    int notificationCount = 0,
    int highlightCount = 0,
    Map<String, Object?>? powerLevels,
  }) {
    final now = 1700000000000 + (++_eventSeq) * 1000;
    final state = <Map<String, Object?>>[
      {
        'type': 'm.room.create',
        'state_key': '',
        'event_id': '\$ev_${++_eventSeq}',
        'sender': userId,
        'origin_server_ts': now,
        'content': {
          'creator': userId,
          'room_version': '11',
          if (isSpace) 'type': 'm.space',
        },
      },
      {
        'type': 'm.room.member',
        'state_key': userId,
        'event_id': '\$ev_${++_eventSeq}',
        'sender': userId,
        'origin_server_ts': now + 1,
        'content': {'membership': 'join', 'displayname': displayName},
      },
      if (name != null)
        {
          'type': 'm.room.name',
          'state_key': '',
          'event_id': '\$ev_${++_eventSeq}',
          'sender': userId,
          'origin_server_ts': now + 2,
          'content': {'name': name},
        },
      if (topic != null)
        {
          'type': 'm.room.topic',
          'state_key': '',
          'event_id': '\$ev_${++_eventSeq}',
          'sender': userId,
          'origin_server_ts': now + 3,
          'content': {'topic': topic},
        },
      if (encrypted)
        {
          'type': 'm.room.encryption',
          'state_key': '',
          'event_id': '\$ev_${++_eventSeq}',
          'sender': userId,
          'origin_server_ts': now + 4,
          'content': {'algorithm': 'm.megolm.v1.aes-sha2'},
        },
      if (powerLevels != null)
        {
          'type': 'm.room.power_levels',
          'state_key': '',
          'event_id': '\$ev_${++_eventSeq}',
          'sender': userId,
          'origin_server_ts': now + 5,
          'content': powerLevels,
        },
      for (final childId in spaceChildren)
        {
          'type': 'm.space.child',
          'state_key': childId,
          'event_id': '\$ev_${++_eventSeq}',
          'sender': userId,
          'origin_server_ts': now + 6,
          'content': {
            'via': ['hs.test'],
          },
        },
    ];
    roomState[roomId] = state;
    roomTimelines[roomId] = List<Map<String, Object?>>.from(messages);
    rooms[roomId] = {
      'name': name,
      'is_space': isSpace,
      'is_dm': isDm,
      'heroes': heroes,
      'notification_count': notificationCount,
      'highlight_count': highlightCount,
    };
  }

  /// Appends a remote message to [roomId] so subsequent syncs deliver it.
  String injectMessage({
    required String roomId,
    required String sender,
    required String body,
    String msgtype = 'm.text',
    Map<String, Object?> extraContent = const {},
  }) {
    final eventId = '\$ev_${++_eventSeq}';
    final ev = <String, Object?>{
      'type': 'm.room.message',
      'event_id': eventId,
      'room_id': roomId,
      'sender': sender,
      'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
      'content': <String, Object?>{
        'msgtype': msgtype,
        'body': body,
        ...extraContent,
      },
    };
    roomTimelines.putIfAbsent(roomId, () => []).add(ev);
    final meta = rooms[roomId];
    if (meta != null && sender != userId) {
      meta['notification_count'] =
          ((meta['notification_count'] as int?) ?? 0) + 1;
    }
    return eventId;
  }

  /// Creates an `http.Client` backed by this stateful homeserver.
  http.Client createHttpClient() => MockClient(_handle);

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    final bodyText = request.body;
    requestLog.add((method: request.method, url: request.url, body: bodyText));

    // 0. /.well-known/matrix/client
    if (path == '/.well-known/matrix/client') {
      return _json({
        'm.homeserver': {'base_url': homeserverUri},
        if (livekitServiceUrl != null)
          'org.matrix.msc4143.rtc_foci': [
            {'type': 'livekit', 'livekit_service_url': livekitServiceUrl},
          ],
      });
    }
    if (path.endsWith('/openid/request_token') && request.method == 'POST') {
      return _json({
        'access_token': 'oid_tok_1',
        'token_type': 'Bearer',
        'matrix_server_name': 'hs.test',
        'expires_in': 3600,
      });
    }
    if (path.endsWith('/sfu/get') && request.method == 'POST') {
      return _json({'url': 'wss://livekit.hs.test', 'jwt': 'eyJ.mock.jwt'});
    }

    // 1. /_matrix/client/versions
    if (path == '/_matrix/client/versions') {
      return _json({
        'versions': ['r0.6.1', 'v1.1', 'v1.11'],
        'unstable_features': {
          kSimplifiedSlidingSyncFeature: supportsSlidingSync,
        },
      });
    }

    // 2. MSC4186 Simplified Sliding Sync
    if (path == kSimplifiedSlidingSyncPath && request.method == 'POST') {
      slidingSyncCount++;
      if (failSlidingSyncWith404) {
        return _json({
          'errcode': 'M_UNRECOGNIZED',
          'error': 'Unrecognized request',
        }, status: 404);
      }
      final parsed = jsonDecode(bodyText) as Map<String, Object?>;
      slidingSyncBodies.add(parsed);

      if (validateSynapseSlidingSyncBody) {
        final validationError = _validateSlidingSyncBody(parsed);
        if (validationError != null) {
          return _json({
            'errcode': 'M_BAD_JSON',
            'error': validationError,
          }, status: 400);
        }
      }

      if (injectUnknownPosCount > 0 &&
          request.url.queryParameters['pos'] != null) {
        injectUnknownPosCount--;
        return _json({
          'errcode': 'M_UNKNOWN_POS',
          'error': 'Expired sliding sync pos',
        }, status: 400);
      }

      if (request.url.queryParameters['pos'] != null &&
          request.url.queryParameters['timeout'] != '0') {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }

      final pos = 'ss_${++_posSeq}';
      final encodedRooms = <String, Object?>{};
      for (final entry in rooms.entries) {
        final rid = entry.key;
        if (leftRooms.contains(rid)) {
          encodedRooms[rid] = {
            'membership': 'leave',
            'timeline': [
              {
                'type': 'm.room.member',
                'state_key': userId,
                'event_id': '\$leave_$rid',
                'sender': userId,
                'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
                'content': {'membership': 'leave'},
              },
            ],
          };
          continue;
        }
        final meta = entry.value;
        final tl = roomTimelines[rid] ?? const [];
        encodedRooms[rid] = {
          'initial': request.url.queryParameters['pos'] == null,
          'joined_count': 2,
          'invited_count': 0,
          'notification_count': meta['notification_count'] ?? 0,
          'highlight_count': meta['highlight_count'] ?? 0,
          if ((meta['heroes'] as List?)?.isNotEmpty == true)
            'heroes': meta['heroes'],
          'required_state': roomState[rid] ?? const [],
          'timeline': tl,
          'prev_batch': 'pb_$rid',
          'limited': false,
          if (meta['is_dm'] == true) 'is_dm': true,
        };
      }
      for (final inv in invites.entries) {
        encodedRooms[inv.key] = {'invite_state': inv.value};
      }

      return _json({
        'pos': pos,
        'lists': {
          'rooms': {'count': rooms.length - leftRooms.length},
          'invites': {'count': invites.length},
          'spaces': {
            'count': rooms.values.where((m) => m['is_space'] == true).length,
          },
        },
        'rooms': encodedRooms,
        'extensions': {
          'e2ee': {
            'device_one_time_keys_count': {'signed_curve25519': 50},
            'device_unused_fallback_key_types': ['signed_curve25519'],
          },
          'to_device': {'next_batch': '${++_toDeviceSeq}', 'events': []},
          'account_data': {
            'global': [
              for (final e in globalAccountData.entries)
                {'type': e.key, 'content': e.value},
            ],
            'rooms': roomAccountData,
          },
        },
      });
    }

    // 3. Legacy /_matrix/client/v3/sync
    if (path == '/_matrix/client/v3/sync') {
      standardSyncCount++;
      if (request.url.queryParameters['since'] != null &&
          request.url.queryParameters['timeout'] != '0') {
        await Future<void>.delayed(const Duration(milliseconds: 35));
      }
      final join = <String, Object?>{};
      for (final entry in rooms.entries) {
        final rid = entry.key;
        if (leftRooms.contains(rid)) continue;
        final meta = entry.value;
        join[rid] = {
          'state': {'events': roomState[rid] ?? const []},
          'timeline': {
            'events': roomTimelines[rid] ?? const [],
            'limited': false,
            'prev_batch': 'pb_$rid',
          },
          'unread_notifications': {
            'notification_count': meta['notification_count'] ?? 0,
            'highlight_count': meta['highlight_count'] ?? 0,
          },
          'account_data': {'events': roomAccountData[rid] ?? const []},
        };
      }
      return _json({
        'next_batch': 'v3_${++_posSeq}',
        'rooms': {'join': join, 'invite': {}, 'leave': {}},
        'account_data': {
          'events': [
            for (final e in globalAccountData.entries)
              {'type': e.key, 'content': e.value},
          ],
        },
      });
    }

    // 4. Filter
    if (path.contains('/filter')) {
      return _json({'filter_id': 'f_mock_1'});
    }

    // 5. Auth / login / register / logout / whoami
    if ((path == '/_matrix/client/v3/login' ||
            path == '/_matrix/client/r0/login') &&
        request.method == 'GET') {
      return _json({'flows': loginFlows});
    }
    if ((path == '/_matrix/client/v3/login' ||
            path == '/_matrix/client/r0/login') &&
        request.method == 'POST') {
      if (failLoginErrcode != null) {
        return _json({
          'errcode': failLoginErrcode,
          'error': 'Mock login error: $failLoginErrcode',
        }, status: 403);
      }
      return _json({
        'user_id': userId,
        'access_token': accessToken,
        'device_id': deviceId,
      });
    }
    if ((path == '/_matrix/client/v3/register' ||
            path == '/_matrix/client/r0/register') &&
        request.method == 'POST') {
      final req = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      if (requiredRegistrationToken != null) {
        final auth = req['auth'];
        if (auth is! Map ||
            auth['type'] != 'm.login.registration_token' ||
            auth['token'] != requiredRegistrationToken) {
          return _json({
            'session': 'reg_sess_1',
            'flows': [
              {
                'stages': ['m.login.registration_token'],
              },
            ],
            'params': {},
          }, status: 401);
        }
      }
      return _json({
        'user_id': userId,
        'access_token': accessToken,
        'device_id': deviceId,
      });
    }
    if (path == '/_matrix/client/v3/logout') {
      return _json({});
    }
    if (path == '/_matrix/client/v3/account/whoami') {
      return _json({'user_id': userId, 'device_id': deviceId});
    }

    // 6. Send event: /_matrix/client/v3/rooms/{roomId}/send/{type}/{txid}
    final sendMatch = RegExp(
      r'^/_matrix/client/v3/rooms/([^/]+)/send/([^/]+)/([^/]+)$',
    ).firstMatch(path);
    if (sendMatch != null && request.method == 'PUT') {
      final rid = Uri.decodeComponent(sendMatch.group(1)!);
      final type = Uri.decodeComponent(sendMatch.group(2)!);
      final txid = Uri.decodeComponent(sendMatch.group(3)!);
      sentTxids.add(txid);
      final txKey = '$rid|$type|$txid';
      final existingEventId = _txidToEventId[txKey];
      if (existingEventId != null) {
        if (dropSendResponseAfterCommitCount > 0) {
          dropSendResponseAfterCommitCount--;
          return _json({
            'errcode': 'M_UNKNOWN',
            'error': 'Simulated dropped response after commit',
          }, status: 503);
        }
        return _json({'event_id': existingEventId});
      }
      final content = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final eventId = '\$sent_${++_eventSeq}';
      _txidToEventId[txKey] = eventId;
      final ev = <String, Object?>{
        'type': type,
        'event_id': eventId,
        'room_id': rid,
        'sender': userId,
        'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
        'content': content,
      };
      roomTimelines.putIfAbsent(rid, () => []).add(ev);
      if (content['body'] is String) {
        sentMessages.add(content['body'] as String);
      }
      if (dropSendResponseAfterCommitCount > 0) {
        dropSendResponseAfterCommitCount--;
        return _json({
          'errcode': 'M_UNKNOWN',
          'error': 'Simulated dropped response after commit',
        }, status: 503);
      }
      return _json({'event_id': eventId});
    }

    // 7. Redact event
    final redactMatch = RegExp(
      r'^/_matrix/client/v3/rooms/([^/]+)/redact/([^/]+)/([^/]+)$',
    ).firstMatch(path);
    if (redactMatch != null && request.method == 'PUT') {
      final rid = Uri.decodeComponent(redactMatch.group(1)!);
      final targetId = Uri.decodeComponent(redactMatch.group(2)!);
      final eventId = '\$red_${++_eventSeq}';
      roomTimelines.putIfAbsent(rid, () => []).add({
        'type': 'm.room.redaction',
        'event_id': eventId,
        'room_id': rid,
        'redacts': targetId,
        'sender': userId,
        'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
        'content': {'redacts': targetId},
      });
      return _json({'event_id': eventId});
    }

    // 8. State event get / update
    final stateMatch = RegExp(
      r'^/_matrix/client/v3/rooms/([^/]+)/state/([^/]+)(?:/(.*))?$',
    ).firstMatch(path);
    if (stateMatch != null && request.method == 'GET') {
      final rid = Uri.decodeComponent(stateMatch.group(1)!);
      final type = Uri.decodeComponent(stateMatch.group(2)!);
      final stateKey = Uri.decodeComponent(stateMatch.group(3) ?? '');
      final match = (roomState[rid] ?? const []).where(
        (e) => e['type'] == type && (e['state_key'] ?? '') == stateKey,
      );
      if (match.isEmpty) {
        return _json({
          'errcode': 'M_NOT_FOUND',
          'error': 'State event not found',
        }, status: 404);
      }
      return _json((match.last['content'] as Map).cast<String, Object?>());
    }
    if (stateMatch != null && request.method == 'PUT') {
      final rid = Uri.decodeComponent(stateMatch.group(1)!);
      final type = Uri.decodeComponent(stateMatch.group(2)!);
      final stateKey = Uri.decodeComponent(stateMatch.group(3) ?? '');
      final content = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final eventId = '\$st_${++_eventSeq}';
      final ev = <String, Object?>{
        'type': type,
        'state_key': stateKey,
        'event_id': eventId,
        'room_id': rid,
        'sender': userId,
        'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
        'content': content,
      };
      final list = roomState.putIfAbsent(rid, () => []);
      list.removeWhere((e) => e['type'] == type && e['state_key'] == stateKey);
      list.add(ev);
      roomTimelines.putIfAbsent(rid, () => []).add(ev);
      return _json({'event_id': eventId});
    }

    // 9. Receipts, read_markers, typing, messages, members
    if (path.contains('/receipt/') || path.endsWith('/read_markers')) {
      final rm = RegExp(r'^/_matrix/client/v3/rooms/([^/]+)/').firstMatch(path);
      if (rm != null) {
        final rid = Uri.decodeComponent(rm.group(1)!);
        rooms[rid]?['notification_count'] = 0;
        rooms[rid]?['highlight_count'] = 0;
      }
      return _json({});
    }
    if (path.contains('/typing/')) return _json({});
    if (path.endsWith('/messages')) {
      return _json({'start': 's1', 'end': 'e1', 'chunk': []});
    }
    final relMatch = RegExp(
      r'^/_matrix/client/v1/rooms/([^/]+)/relations/([^/]+)',
    ).firstMatch(path);
    if (relMatch != null) {
      final rid = Uri.decodeComponent(relMatch.group(1)!);
      final targetId = Uri.decodeComponent(relMatch.group(2)!);
      final related = (roomTimelines[rid] ?? const []).where((ev) {
        final content = ev['content'];
        if (content is! Map) return false;
        final rel = content['m.relates_to'];
        return rel is Map && rel['event_id'] == targetId;
      }).toList();
      return _json({'chunk': related});
    }
    final hierMatch = RegExp(r'^/_matrix/client/v1/rooms/([^/]+)/hierarchy$')
        .firstMatch(path);
    if (hierMatch != null) {
      if (failSpaceHierarchy) {
        return _json({
          'errcode': 'M_UNKNOWN',
          'error': 'Hierarchy error',
        }, status: 500);
      }
      final sid = Uri.decodeComponent(hierMatch.group(1)!);
      return _json({'rooms': spaceHierarchies[sid] ?? const []});
    }
    if (path.endsWith('/members') || path.endsWith('/joined_members')) {
      final rm = RegExp(r'^/_matrix/client/v3/rooms/([^/]+)/').firstMatch(path);
      final rid = rm == null ? null : Uri.decodeComponent(rm.group(1)!);
      final members = rid == null
          ? const <Map<String, Object?>>[]
          : (roomState[rid] ?? const [])
                .where((e) => e['type'] == 'm.room.member')
                .toList();
      return _json({
        'chunk': members,
        'joined': {
          for (final m in members)
            if (m['state_key'] is String)
              m['state_key'] as String: {
                'display_name': (m['content'] as Map?)?['displayname'],
              },
        },
      });
    }

    // 10. Room leave / join / create
    final leaveMatch = RegExp(r'^/_matrix/client/v3/rooms/([^/]+)/leave$')
        .firstMatch(path);
    if (leaveMatch != null) {
      leftRooms.add(Uri.decodeComponent(leaveMatch.group(1)!));
      return _json({});
    }
    if (path.startsWith('/_matrix/client/v3/join/') || path.endsWith('/join')) {
      final rid = '!joined_${++_eventSeq}:hs.test';
      seedRoom(roomId: rid, name: 'Joined Room');
      return _json({'room_id': rid});
    }
    if (path == '/_matrix/client/v3/createRoom' && request.method == 'POST') {
      final req = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final rid = '!created_${++_eventSeq}:hs.test';
      seedRoom(
        roomId: rid,
        name: req['name'] as String?,
        isDm: req['is_direct'] == true,
      );
      return _json({'room_id': rid});
    }

    // 11. Profile
    if (path.contains('/profile/') && path.endsWith('/displayname')) {
      if (request.method == 'PUT') {
        final req = jsonDecode(bodyText) as Map;
        displayName = (req['displayname'] as String?) ?? displayName;
        return _json({});
      }
      return _json({'displayname': displayName});
    }
    if (path.contains('/profile/') && path.endsWith('/avatar_url')) {
      if (request.method == 'PUT') {
        final req = jsonDecode(bodyText) as Map;
        avatarUrl = req['avatar_url'] as String?;
        return _json({});
      }
      return _json({'avatar_url': avatarUrl});
    }
    if (path.contains('/profile/')) {
      return _json({'displayname': displayName, 'avatar_url': avatarUrl});
    }

    // 12. Devices & UIA delete_devices
    if (path == '/_matrix/client/v3/devices' && request.method == 'GET') {
      return _json({'devices': devices});
    }
    if (path == '/_matrix/client/v3/delete_devices' &&
        request.method == 'POST') {
      final req = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final auth = req['auth'];
      if (auth is! Map || !uiaStages.contains(auth['type'])) {
        return _json({
          'session': 'uia_sess_1',
          'flows': [
            for (final stage in uiaStages)
              {
                'stages': [stage],
              },
          ],
          'params': {},
        }, status: 401);
      }
      final toDelete = (req['devices'] as List? ?? const []).cast<String>();
      deletedDeviceIds.addAll(toDelete);
      devices.removeWhere((d) => toDelete.contains(d['device_id']));
      return _json({});
    }

    // 13. Account data & tags
    final tagMatch = RegExp(
      r'^/_matrix/client/v3/user/[^/]+/rooms/([^/]+)/tags/([^/]+)$',
    ).firstMatch(path);
    if (tagMatch != null) return _json({});
    final adMatch = RegExp(
      r'^/_matrix/client/v3/user/[^/]+/account_data/([^/]+)$',
    ).firstMatch(path);
    if (adMatch != null) {
      final type = Uri.decodeComponent(adMatch.group(1)!);
      if (request.method == 'PUT') {
        globalAccountData[type] = (jsonDecode(bodyText) as Map)
            .cast<String, Object?>();
        return _json({});
      }
      return _json(globalAccountData[type] ?? {});
    }

    // 14. User directory, publicRooms, pushrules, search, keys
    if (path == '/_matrix/client/v3/user_directory/search') {
      final req = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final q = ((req['search_term'] as String?) ?? '').toLowerCase();
      final matched = directoryUsers.where((u) {
        final id = (u['user_id'] as String).toLowerCase();
        final dn = ((u['display_name'] as String?) ?? '').toLowerCase();
        return id.contains(q) || dn.contains(q);
      }).toList();
      return _json({'results': matched, 'limited': false});
    }
    if (path == '/_matrix/client/v3/publicRooms') {
      return _json({
        'chunk': publicRooms,
        'total_room_count_estimate': publicRooms.length,
      });
    }
    if (path.startsWith('/_matrix/client/v3/pushrules/')) {
      final kwMatch = RegExp(
        r'^/_matrix/client/v3/pushrules/global/content/([^/]+)$',
      ).firstMatch(path);
      if (kwMatch != null) {
        final ruleId = Uri.decodeComponent(kwMatch.group(1)!);
        if (request.method == 'PUT') {
          final body = (jsonDecode(bodyText) as Map).cast<String, Object?>();
          pushKeywordRules.removeWhere((r) => r['rule_id'] == ruleId);
          pushKeywordRules.add({
            'rule_id': ruleId,
            'default': false,
            'enabled': true,
            'pattern': body['pattern'] ?? ruleId,
            'actions': body['actions'] ?? ['notify'],
          });
          return _json({});
        }
        if (request.method == 'DELETE') {
          pushKeywordRules.removeWhere((r) => r['rule_id'] == ruleId);
          return _json({});
        }
      }
      return _json({
        'global': {
          'content': pushKeywordRules,
          'override': [],
          'room': [],
          'sender': [],
          'underride': [],
        },
      });
    }
    if (path == '/_matrix/client/v3/search') {
      if (failSearch) {
        return _json({
          'errcode': 'M_UNKNOWN',
          'error': 'Search unavailable',
        }, status: 500);
      }
      final req = (jsonDecode(bodyText) as Map).cast<String, Object?>();
      final criteria =
          ((req['search_categories'] as Map?)?['room_events'] as Map?) ??
          const <String, Object?>{};
      final term = ((criteria['search_term'] as String?) ?? '').toLowerCase();
      final roomFilter = ((criteria['filter'] as Map?)?['rooms'] as List?)
          ?.cast<String>()
          .toSet();
      final nextBatchParam = request.url.queryParameters['next_batch'];
      final offset = int.tryParse(nextBatchParam ?? '') ?? 0;

      final matches = <Map<String, Object?>>[];
      for (final entry in roomTimelines.entries) {
        if (roomFilter != null && !roomFilter.contains(entry.key)) continue;
        final events = entry.value;
        for (var i = events.length - 1; i >= 0; i--) {
          final ev = events[i];
          if (ev['type'] != 'm.room.message') continue;
          final body = ((ev['content'] as Map?)?['body'] as String?) ?? '';
          if (term.isNotEmpty && !body.toLowerCase().contains(term)) continue;
          matches.add({
            'rank': 1.0,
            'result': ev,
            'context': {
              'events_before': i > 0 ? [events[i - 1]] : <Object?>[],
              'events_after': i + 1 < events.length
                  ? [events[i + 1]]
                  : <Object?>[],
            },
          });
        }
      }
      final page = matches.skip(offset).take(searchPageSize).toList();
      final nextOffset = offset + page.length;
      final hasMore = nextOffset < matches.length;
      return _json({
        'search_categories': {
          'room_events': {
            'count': matches.length,
            'results': page,
            if (hasMore) 'next_batch': '$nextOffset',
          },
        },
      });
    }
    if (path.startsWith('/_matrix/client/v3/keys/')) {
      return _json({
        'device_keys': {},
        'failures': {},
        'one_time_key_counts': {'signed_curve25519': 50},
      });
    }
    if (path == '/_matrix/client/v3/room_keys/version') {
      return _json({
        'errcode': 'M_NOT_FOUND',
        'error': 'No backup',
      }, status: 404);
    }
    if (path == '/_matrix/client/v3/capabilities') {
      return _json({'capabilities': {}});
    }

    return _json({});
  }

  /// Validates a Sliding Sync POST body against Synapse's Pydantic
  /// `SlidingSyncBody` schema. Returns an error message or `null` when valid.
  String? _validateSlidingSyncBody(Map<String, Object?> body) {
    const allowedTop = {'conn_id', 'lists', 'room_subscriptions', 'extensions'};
    for (final key in body.keys) {
      if (!allowedTop.contains(key)) {
        return 'Unknown top-level field: $key';
      }
    }
    final lists = body['lists'];
    if (lists is! Map || lists.isEmpty) {
      return 'lists must be a non-empty map on every MSC4186 request';
    }
    for (final entry in lists.entries) {
      final cfg = entry.value;
      if (cfg is! Map) return 'list ${entry.key} must be an object';
      if (cfg['required_state'] is! List) {
        return 'list ${entry.key} missing required_state';
      }
      if (cfg['timeline_limit'] is! int) {
        return 'list ${entry.key} missing timeline_limit';
      }
    }
    final subs = body['room_subscriptions'];
    if (subs is Map) {
      for (final entry in subs.entries) {
        final cfg = entry.value;
        if (cfg is! Map ||
            cfg['required_state'] is! List ||
            cfg['timeline_limit'] is! int) {
          return 'room_subscription ${entry.key} missing required fields';
        }
      }
    }
    final ext = body['extensions'];
    if (ext is! Map) return 'extensions missing';
    for (final requiredExt in [
      'e2ee',
      'to_device',
      'account_data',
      'receipts',
    ]) {
      final section = ext[requiredExt];
      if (section is! Map || section['enabled'] != true) {
        return 'extension $requiredExt must set enabled=true on every request';
      }
    }
    return null;
  }

  static http.Response _json(Map<String, Object?> body, {int status = 200}) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
}
