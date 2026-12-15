import 'package:matrix/matrix.dart';

import 'error_log.dart';

/// Official MSC4186 unstable feature flag advertised in `/_matrix/client/versions`.
const String kSimplifiedSlidingSyncFeature = 'org.matrix.simplified_msc3575';

/// MSC4186 sync endpoint path relative to the homeserver base URI.
const String kSimplifiedSlidingSyncPath =
    '/_matrix/client/unstable/org.matrix.simplified_msc3575/sync';

/// Default `required_state` pairs requested for rooms in the `rooms` list so
/// the room list, spaces, encryption badges, and DM names render immediately.
const List<List<String>> kSlidingSyncListRequiredState = <List<String>>[
  ['m.room.create', ''],
  ['m.room.name', ''],
  ['m.room.avatar', ''],
  ['m.room.canonical_alias', ''],
  ['m.room.encryption', ''],
  ['m.room.tombstone', ''],
  ['m.room.power_levels', ''],
  ['m.room.join_rules', ''],
  ['m.room.topic', ''],
  ['m.space.child', '*'],
  ['m.room.member', r'$ME'],
  ['m.room.member', r'$LAZY'],
];

/// Lighter `required_state` for the `invites` list.
const List<List<String>> kSlidingSyncInviteRequiredState = <List<String>>[
  ['m.room.create', ''],
  ['m.room.name', ''],
  ['m.room.avatar', ''],
  ['m.room.encryption', ''],
  ['m.room.member', r'$ME'],
];

/// Focused `required_state` for the `spaces` list so Spaces populate the rail
/// immediately even when older than the top active rooms window.
const List<List<String>> kSlidingSyncSpaceRequiredState = <List<String>>[
  ['m.room.create', ''],
  ['m.room.name', ''],
  ['m.room.avatar', ''],
  ['m.room.canonical_alias', ''],
  ['m.room.topic', ''],
  ['m.room.power_levels', ''],
  ['m.room.join_rules', ''],
  ['m.space.child', '*'],
  ['m.room.member', r'$ME'],
];

/// Full `required_state` requested when actively subscribed to an open room in
/// `ChatPage`, covering pinned messages, calls, beacons, emotes, and widgets.
const List<List<String>> kSlidingSyncSubscribedRequiredState = <List<String>>[
  ...kSlidingSyncListRequiredState,
  ['m.room.pinned_events', ''],
  ['m.room.history_visibility', ''],
  ['m.call.member', '*'],
  ['org.matrix.msc3401.call.member', '*'],
  ['org.matrix.msc3672.beacon_info', '*'],
  ['im.ponies.room_emotes', '*'],
  ['im.vector.modular.widgets', '*'],
  ['m.widget', '*'],
];

/// Returns `true` when a `/_matrix/client/versions` JSON payload advertises
/// MSC4186 Simplified Sliding Sync support.
bool supportsSimplifiedSlidingSync(Map<String, Object?> versionsJson) {
  final unstable = versionsJson['unstable_features'];
  if (unstable is! Map) return false;
  return unstable[kSimplifiedSlidingSyncFeature] == true;
}

/// Checks whether a Matrix error response indicates an expired/unknown
/// Sliding Sync `pos` token (`M_UNKNOWN_POS`), which should trigger a clean
/// position reset without falling back to standard `/sync`.
bool isUnknownSlidingSyncPosError({required int statusCode, String? errcode}) =>
    statusCode == 400 && errcode == 'M_UNKNOWN_POS';

/// Checks whether a Matrix error response indicates the server does not
/// implement MSC4186, so the client should seamlessly fall back to standard
/// `/_matrix/client/v3/sync`.
bool isUnsupportedSlidingSyncError({required int statusCode, String? errcode}) {
  if (statusCode == 404 || statusCode == 405 || statusCode == 501) return true;
  return errcode == 'M_UNRECOGNIZED' || errcode == 'M_UNIMPLEMENTED';
}

/// Parsed output of a single MSC4186 Simplified Sliding Sync response.
class TranslatedSlidingSync {
  const TranslatedSlidingSync({
    required this.pos,
    required this.syncUpdate,
    this.toDeviceNextBatch,
    this.listCounts = const <String, int>{},
    this.roomsTouched = 0,
  });

  /// Next sliding sync position token (`pos`) to pass on the following request.
  final String pos;

  /// Standard Matrix SDK [SyncUpdate] ready for `Client.handleSync(...)`.
  final SyncUpdate syncUpdate;

  /// Next `extensions.to_device.next_batch` token, when returned by the server.
  final String? toDeviceNextBatch;

  /// Total room counts reported per list name (e.g. `rooms`, `invites`).
  final Map<String, int> listCounts;

  /// Number of rooms present in this response.
  final int roomsTouched;
}

/// Builds an MSC4186 Simplified Sliding Sync POST request body.
///
/// Unlike legacy MSC3575 proxy sticky requests, MSC4186 (`org.matrix.simplified_msc3575`,
/// as implemented by Synapse, Tuwunel, Continuwuity, and Element X) is stateless
/// with respect to request parameters: every POST must include the full active
/// `lists`, `room_subscriptions`, and `extensions` (each with `enabled: true`),
/// and rooms are unsubscribed simply by omitting them from `room_subscriptions`.
Map<String, Object?> buildSlidingSyncRequestBody({
  required String connId,
  required int roomRangeEnd,
  int inviteRangeEnd = 19,
  int spaceRangeEnd = 49,
  Set<String> activeSubscriptions = const <String>{},
  String? activeTypingRoomId,
  String? toDeviceSince,
  int listTimelineLimit = 1,
  int subscribedTimelineLimit = 20,
}) {
  final safeRoomEnd = roomRangeEnd < 0 ? 0 : roomRangeEnd;
  final safeInviteEnd = inviteRangeEnd < 0 ? 0 : inviteRangeEnd;
  final safeSpaceEnd = spaceRangeEnd < 0 ? 0 : spaceRangeEnd;

  final body = <String, Object?>{
    'conn_id': connId,
    'lists': <String, Object?>{
      'rooms': <String, Object?>{
        'ranges': [
          [0, safeRoomEnd],
        ],
        'required_state': kSlidingSyncListRequiredState,
        'timeline_limit': listTimelineLimit,
        'filters': const <String, Object?>{'is_invite': false},
      },
      'invites': <String, Object?>{
        'ranges': [
          [0, safeInviteEnd],
        ],
        'required_state': kSlidingSyncInviteRequiredState,
        'timeline_limit': listTimelineLimit,
        'filters': const <String, Object?>{'is_invite': true},
      },
      'spaces': <String, Object?>{
        'ranges': [
          [0, safeSpaceEnd],
        ],
        'required_state': kSlidingSyncSpaceRequiredState,
        'timeline_limit': 0,
        'filters': const <String, Object?>{
          'is_invite': false,
          'room_types': ['m.space'],
        },
      },
    },
  };

  if (activeSubscriptions.isNotEmpty) {
    body['room_subscriptions'] = <String, Object?>{
      for (final roomId in activeSubscriptions)
        roomId: <String, Object?>{
          'required_state': kSlidingSyncSubscribedRequiredState,
          'timeline_limit': subscribedTimelineLimit,
        },
    };
  }

  final extensions = <String, Object?>{
    'e2ee': const <String, Object?>{'enabled': true},
    'to_device': <String, Object?>{
      'enabled': true,
      if (toDeviceSince != null && toDeviceSince.isNotEmpty)
        'since': toDeviceSince,
    },
    'account_data': const <String, Object?>{
      'enabled': true,
      'lists': ['rooms', 'spaces'],
      'rooms': ['*'],
    },
    'receipts': const <String, Object?>{
      'enabled': true,
      'lists': ['rooms'],
      'rooms': ['*'],
    },
    if (activeTypingRoomId != null && activeTypingRoomId.isNotEmpty)
      'typing': <String, Object?>{
        'enabled': true,
        'lists': const <String>[],
        'rooms': <String>[activeTypingRoomId],
      },
  };
  body['extensions'] = extensions;

  return body;
}

/// Translates an MSC4186 Simplified Sliding Sync JSON response into a standard
/// Matrix SDK [SyncUpdate] plus sliding-sync metadata (`pos`, list counts, and
/// `to_device.next_batch`).
///
/// When [knownRoomLastEventIds] is supplied, an `initial: true` room payload
/// that reports `limited: true` (common after `M_UNKNOWN_POS` or app restart)
/// is downgraded to `limited: false` if the room's locally cached last event is
/// still present in the incoming timeline — preventing unnecessary wipes of
/// cached local SQLite history when no messages were actually missed.
TranslatedSlidingSync translateSlidingSyncResponse(
  Map<String, Object?> json, {
  String? currentUserId,
  Map<String, String> knownRoomLastEventIds = const <String, String>{},
}) {
  final rawPos = json['pos'];
  final pos = rawPos is String ? rawPos.trim() : '';

  final listCounts = <String, int>{};
  final rawLists = json['lists'];
  if (rawLists is Map) {
    rawLists.forEach((key, value) {
      if (key is String && value is Map) {
        final count = value['count'];
        if (count is num && count.isFinite) {
          listCounts[key] = count.toInt();
        }
      }
    });
  }

  final joinRooms = <String, JoinedRoomUpdate>{};
  final inviteRooms = <String, InvitedRoomUpdate>{};
  final leaveRooms = <String, LeftRoomUpdate>{};
  var roomsTouched = 0;

  final rawRooms = json['rooms'];
  if (rawRooms is Map) {
    rawRooms.forEach((rawRoomId, rawRoomData) {
      if (rawRoomId is! String || rawRoomData is! Map) return;
      final roomData = _asStringKeyedMap(rawRoomData);
      roomsTouched++;

      final rawInviteState =
          roomData['invite_state'] ?? roomData['stripped_state'];
      if (rawInviteState is List && rawInviteState.isNotEmpty) {
        final stripped = _parseStrippedState(rawInviteState);
        inviteRooms[rawRoomId] = InvitedRoomUpdate(inviteState: stripped);
        return;
      }

      final stateEvents = List<MatrixEvent>.of(
        _parseMatrixEvents(roomData['required_state']),
      );
      final timelineEvents = _parseMatrixEvents(roomData['timeline']);
      final isInitial = roomData['initial'] == true;
      var limited = roomData['limited'] is bool
          ? roomData['limited'] as bool
          : null;
      if (isInitial && limited == true) {
        final knownLastId = knownRoomLastEventIds[rawRoomId];
        if (knownLastId != null &&
            knownLastId.isNotEmpty &&
            timelineEvents.any((e) => e.eventId == knownLastId)) {
          limited = false;
        }
      }
      final rawPrevBatch = roomData['prev_batch'];
      final prevBatch = rawPrevBatch is String ? rawPrevBatch : null;

      final timeline =
          (timelineEvents.isNotEmpty ||
              limited != null ||
              (prevBatch != null && prevBatch.isNotEmpty))
          ? TimelineUpdate(
              events: timelineEvents,
              limited: limited,
              prevBatch: prevBatch,
            )
          : null;

      if (_isLeftRoom(
        roomData: roomData,
        stateEvents: stateEvents,
        timelineEvents: timelineEvents,
        currentUserId: currentUserId,
      )) {
        leaveRooms[rawRoomId] = LeftRoomUpdate(
          state: stateEvents.isEmpty ? null : stateEvents,
          timeline: timeline,
        );
        return;
      }

      _hydrateHeroMemberProfiles(
        roomId: rawRoomId,
        roomData: roomData,
        stateEvents: stateEvents,
      );

      final summary = _parseRoomSummary(roomData);
      final rawNotifCount = roomData['notification_count'];
      final notifCount = rawNotifCount is num && rawNotifCount.isFinite
          ? rawNotifCount
          : null;
      final rawHighlightCount = roomData['highlight_count'];
      final highlightCount =
          rawHighlightCount is num && rawHighlightCount.isFinite
          ? rawHighlightCount
          : null;
      final unread = (notifCount != null || highlightCount != null)
          ? UnreadNotificationCounts(
              notificationCount: notifCount?.toInt(),
              highlightCount: highlightCount?.toInt(),
            )
          : null;

      joinRooms[rawRoomId] = JoinedRoomUpdate(
        summary: summary,
        state: stateEvents.isEmpty ? null : stateEvents,
        timeline: timeline,
        unreadNotifications: unread,
      );
    });
  }

  List<BasicEvent>? globalAccountData;
  List<BasicEventWithSender>? toDeviceEvents;
  String? toDeviceNextBatch;
  DeviceListsUpdate? deviceLists;
  Map<String, int>? oneTimeKeysCount;
  List<String>? unusedFallbackKeyTypes;

  final rawExtensions = json['extensions'];
  if (rawExtensions is Map) {
    final extensions = _asStringKeyedMap(rawExtensions);

    // 1. E2EE extension (device lists + OTK / fallback key counts)
    final rawE2ee = extensions['e2ee'];
    if (rawE2ee is Map) {
      final e2ee = _asStringKeyedMap(rawE2ee);
      final rawDeviceLists = e2ee['device_lists'];
      if (rawDeviceLists is Map) {
        try {
          deviceLists = DeviceListsUpdate.fromJson(
            _asStringKeyedMap(rawDeviceLists),
          );
        } on Object catch (e) {
          DetErrorLog.debug('SlidingSyncTranslator.deviceLists', e);
        }
      }
      final rawOtk = e2ee['device_one_time_keys_count'];
      if (rawOtk is Map) {
        final parsed = <String, int>{};
        rawOtk.forEach((k, v) {
          if (k is String && v is num && v.isFinite) parsed[k] = v.toInt();
        });
        oneTimeKeysCount = parsed;
      }
      final rawFallback =
          e2ee['device_unused_fallback_key_types'] ??
          e2ee['org.matrix.msc2732.device_unused_fallback_key_types'];
      if (rawFallback is List) {
        unusedFallbackKeyTypes = rawFallback.whereType<String>().toList();
      }
    }

    // 2. to-device extension
    final rawToDevice = extensions['to_device'];
    if (rawToDevice is Map) {
      final toDevice = _asStringKeyedMap(rawToDevice);
      final next = toDevice['next_batch'];
      if (next is String && next.isNotEmpty) {
        toDeviceNextBatch = next;
      }
      final rawEvents = toDevice['events'];
      if (rawEvents is List && rawEvents.isNotEmpty) {
        final parsed = <BasicEventWithSender>[];
        for (final item in rawEvents) {
          if (item is Map) {
            try {
              parsed.add(
                BasicEventWithSender.fromJson(_asStringKeyedMap(item)),
              );
            } on Object catch (e) {
              DetErrorLog.debug('SlidingSyncTranslator.toDeviceEvent', e);
            }
          }
        }
        if (parsed.isNotEmpty) {
          toDeviceEvents = parsed;
        }
      }
    }

    // 3. account_data extension (global + per-room)
    final rawAccountData = extensions['account_data'];
    if (rawAccountData is Map) {
      final accountData = _asStringKeyedMap(rawAccountData);
      final rawGlobal = accountData['global'];
      if (rawGlobal is List && rawGlobal.isNotEmpty) {
        final parsed = _parseBasicEvents(rawGlobal);
        if (parsed.isNotEmpty) globalAccountData = parsed;
      }
      final rawPerRoom = accountData['rooms'];
      if (rawPerRoom is Map) {
        rawPerRoom.forEach((roomId, events) {
          if (roomId is! String || events is! List || events.isEmpty) return;
          final parsed = _parseBasicEvents(events);
          if (parsed.isEmpty) return;
          final left = leaveRooms[roomId];
          if (left != null) {
            left.accountData = <BasicEvent>[...?left.accountData, ...parsed];
            return;
          }
          if (inviteRooms.containsKey(roomId)) return;
          final joined = joinRooms.putIfAbsent(
            roomId,
            () => JoinedRoomUpdate(),
          );
          joined.accountData = <BasicEvent>[...?joined.accountData, ...parsed];
        });
      }
    }

    // 4. receipts extension (ephemeral per-room)
    final rawReceipts = extensions['receipts'];
    if (rawReceipts is Map) {
      _mergeEphemeralExtension(
        _asStringKeyedMap(rawReceipts)['rooms'],
        joinRooms,
        excludedRoomIds: <String>{...leaveRooms.keys, ...inviteRooms.keys},
      );
    }

    // 5. typing extension (ephemeral per-room)
    final rawTyping = extensions['typing'];
    if (rawTyping is Map) {
      _mergeEphemeralExtension(
        _asStringKeyedMap(rawTyping)['rooms'],
        joinRooms,
        excludedRoomIds: <String>{...leaveRooms.keys, ...inviteRooms.keys},
      );
    }
  }

  final hasRooms =
      joinRooms.isNotEmpty || inviteRooms.isNotEmpty || leaveRooms.isNotEmpty;
  final syncUpdate = SyncUpdate(
    nextBatch: pos,
    rooms: hasRooms
        ? RoomsUpdate(
            join: joinRooms.isEmpty ? null : joinRooms,
            invite: inviteRooms.isEmpty ? null : inviteRooms,
            leave: leaveRooms.isEmpty ? null : leaveRooms,
          )
        : null,
    accountData: globalAccountData,
    toDevice: toDeviceEvents,
    deviceLists: deviceLists,
    deviceOneTimeKeysCount: oneTimeKeysCount,
    deviceUnusedFallbackKeyTypes: unusedFallbackKeyTypes,
  );

  return TranslatedSlidingSync(
    pos: pos,
    syncUpdate: syncUpdate,
    toDeviceNextBatch: toDeviceNextBatch,
    listCounts: listCounts,
    roomsTouched: roomsTouched,
  );
}

void _mergeEphemeralExtension(
  Object? rawRooms,
  Map<String, JoinedRoomUpdate> joinRooms, {
  Set<String> excludedRoomIds = const <String>{},
}) {
  if (rawRooms is! Map) return;
  rawRooms.forEach((roomId, payload) {
    if (roomId is! String || excludedRoomIds.contains(roomId)) return;
    final events = <BasicEvent>[];
    if (payload is Map) {
      try {
        events.add(BasicEvent.fromJson(_asStringKeyedMap(payload)));
      } on Object catch (e) {
        DetErrorLog.debug('SlidingSyncTranslator.accountDataEvent', e);
      }
    } else if (payload is List) {
      events.addAll(_parseBasicEvents(payload));
    }
    if (events.isEmpty) return;
    final joined = joinRooms.putIfAbsent(roomId, () => JoinedRoomUpdate());
    joined.ephemeral = <BasicEvent>[...?joined.ephemeral, ...events];
  });
}

void _hydrateHeroMemberProfiles({
  required String roomId,
  required Map<String, Object?> roomData,
  required List<MatrixEvent> stateEvents,
}) {
  final rawHeroes = roomData['heroes'];
  if (rawHeroes is! List || rawHeroes.isEmpty) return;

  final existingMembers = <String>{
    for (final ev in stateEvents)
      if (ev.type == EventTypes.RoomMember && ev.stateKey != null) ev.stateKey!,
  };

  for (final item in rawHeroes) {
    if (item is! Map) continue;
    final userId = item['user_id'];
    if (userId is! String || userId.isEmpty) continue;
    if (existingMembers.contains(userId)) continue;
    final displayName = item['displayname'] ?? item['name'];
    final avatarUrl = item['avatar_url'] ?? item['avatar'];
    if ((displayName is! String || displayName.isEmpty) &&
        (avatarUrl is! String || avatarUrl.isEmpty)) {
      continue;
    }
    try {
      stateEvents.add(
        MatrixEvent.fromJson(<String, Object?>{
          'type': EventTypes.RoomMember,
          'state_key': userId,
          'event_id': '\$ss_hero_${roomId}_$userId',
          'sender': userId,
          'origin_server_ts': 1,
          'content': <String, Object?>{
            'membership': 'join',
            if (displayName is String && displayName.isNotEmpty)
              'displayname': displayName,
            if (avatarUrl is String && avatarUrl.isNotEmpty)
              'avatar_url': avatarUrl,
          },
        }),
      );
      existingMembers.add(userId);
    } on Object catch (e) {
      DetErrorLog.debug('SlidingSyncTranslator.heroMemberEvent', e);
    }
  }
}

RoomSummary? _parseRoomSummary(Map<String, Object?> roomData) {
  final summaryJson = <String, Object?>{};
  final rawHeroes = roomData['heroes'];
  if (rawHeroes is List && rawHeroes.isNotEmpty) {
    final heroIds = <String>[];
    for (final item in rawHeroes) {
      if (item is String && item.isNotEmpty) {
        heroIds.add(item);
      } else if (item is Map) {
        final uid = item['user_id'];
        if (uid is String && uid.isNotEmpty) {
          heroIds.add(uid);
        }
      }
    }
    if (heroIds.isNotEmpty) {
      summaryJson['m.heroes'] = heroIds;
    }
  }
  final joinedCount = roomData['joined_count'];
  if (joinedCount is num) {
    summaryJson['m.joined_member_count'] = joinedCount.toInt();
  }
  final invitedCount = roomData['invited_count'];
  if (invitedCount is num) {
    summaryJson['m.invited_member_count'] = invitedCount.toInt();
  }
  if (summaryJson.isEmpty) return null;
  try {
    return RoomSummary.fromJson(summaryJson);
  } on Object catch (e) {
    DetErrorLog.debug('SlidingSyncTranslator.roomSummary', e);
    return null;
  }
}

bool _isLeftRoom({
  required Map<String, Object?> roomData,
  required List<MatrixEvent> stateEvents,
  required List<MatrixEvent> timelineEvents,
  required String? currentUserId,
}) {
  final explicit = roomData['membership'];
  if (explicit == 'leave' || explicit == 'ban') return true;
  if (currentUserId == null || currentUserId.isEmpty) return false;

  // Check the latest self-membership event across timeline (newest wins) then
  // required_state so a rejoin after a leave is not misclassified.
  for (final event in timelineEvents.reversed) {
    if (event.type == EventTypes.RoomMember &&
        event.stateKey == currentUserId) {
      final m = event.content['membership'];
      return m == 'leave' || m == 'ban';
    }
  }
  for (final event in stateEvents.reversed) {
    if (event.type == EventTypes.RoomMember &&
        event.stateKey == currentUserId) {
      final m = event.content['membership'];
      return m == 'leave' || m == 'ban';
    }
  }
  return false;
}

List<MatrixEvent> _parseMatrixEvents(Object? raw) {
  if (raw is! List || raw.isEmpty) return const <MatrixEvent>[];
  final out = <MatrixEvent>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(MatrixEvent.fromJson(_asStringKeyedMap(item)));
    } on Object catch (e) {
      DetErrorLog.debug('SlidingSyncTranslator.matrixEvent', e);
    }
  }
  return out;
}

List<StrippedStateEvent> _parseStrippedState(List<Object?> raw) {
  final out = <StrippedStateEvent>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(StrippedStateEvent.fromJson(_asStringKeyedMap(item)));
    } on Object catch (e) {
      DetErrorLog.debug('SlidingSyncTranslator.strippedStateEvent', e);
    }
  }
  return out;
}

List<BasicEvent> _parseBasicEvents(List<Object?> raw) {
  final out = <BasicEvent>[];
  for (final item in raw) {
    if (item is! Map) continue;
    try {
      out.add(BasicEvent.fromJson(_asStringKeyedMap(item)));
    } on Object catch (e) {
      DetErrorLog.debug('SlidingSyncTranslator.basicEvent', e);
    }
  }
  return out;
}

Map<String, Object?> _asStringKeyedMap(Map<Object?, Object?> input) {
  if (input is Map<String, Object?>) return input;
  final out = <String, Object?>{};
  input.forEach((key, value) {
    if (key is String) out[key] = value;
  });
  return out;
}
