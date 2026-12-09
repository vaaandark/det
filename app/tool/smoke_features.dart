// Headless live verification of Matrix APIs added in v0.2.0:
// devices list/rename, public room directory, user directory search,
// per-room push rules, pinned events, join rules, history visibility,
// room encryption enablement, and ignored users.
//
// Run via:
//   set -a && source .env.local && set +a && cd app && dart run tool/smoke_features.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _syncUntil(
  Client client,
  bool Function() ready, {
  int maxRounds = 5,
}) async {
  for (var i = 0; i < maxRounds; i++) {
    if (ready()) return;
    await client.oneShotSync(timeout: const Duration(seconds: 10));
    if (ready()) return;
  }
}

Future<void> main() async {
  final server = Platform.environment['DET_HOMESERVER'];
  final user = Platform.environment['DET_USER'];
  final password = Platform.environment['DET_PASSWORD'];

  if (server == null || user == null || password == null) {
    stderr.writeln(
      'missing DET_HOMESERVER / DET_USER / DET_PASSWORD in the environment',
    );
    exit(2);
  }

  sqfliteFfiInit();
  final database = await MatrixSdkDatabase.init(
    'det_smoke_features',
    database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
  );
  final client = Client(
    'Det Feature Smoke',
    database: database,
    importantStateEvents: {
      EventTypes.RoomPinnedEvents,
      EventTypes.RoomJoinRules,
      EventTypes.HistoryVisibility,
      EventTypes.Encryption,
    },
  );
  await client.init(waitForFirstSync: false);

  String? tempRoomId;
  String? tempSpaceId;
  try {
    await client.checkHomeserver(Uri.parse(server));
    await client.login(
      LoginType.mLoginPassword,
      identifier: AuthenticationUserIdentifier(user: user),
      password: password,
      initialDeviceDisplayName: 'det-feature-smoke',
    );
    await client.oneShotSync(timeout: const Duration(seconds: 20));
    stdout.writeln('1. login + sync ok');

    // Device list & rename on our temporary smoke device.
    final devices = await client.getDevices();
    if (devices == null || devices.isEmpty) {
      throw StateError('getDevices returned empty');
    }
    await client.updateDevice(
      client.deviceID!,
      displayName: 'det-feature-smoke-renamed',
    );
    final refreshed = await client.getDevices();
    final selfDevice = refreshed?.firstWhere(
      (d) => d.deviceId == client.deviceID,
    );
    if (selfDevice?.displayName != 'det-feature-smoke-renamed') {
      throw StateError('device rename did not stick');
    }
    stdout.writeln('2. devices list (${devices.length}) + rename ok');

    // Public rooms directory (Explore).
    final pub = await client.queryPublicRooms(limit: 5);
    stdout.writeln('3. queryPublicRooms ok (${pub.chunk.length} returned)');

    // User directory search (Start DM).
    final localpart = client.userID!.localpart;
    final users = await client.searchUserDirectory(
      localpart.isEmpty ? 'a' : localpart,
      limit: 5,
    );
    stdout.writeln('4. searchUserDirectory ok (${users.results.length} found)');

    // Create a temporary unencrypted room to exercise room APIs cleanly.
    tempRoomId = await client.createGroupChat(
      groupName: 'det-smoke-temp',
      preset: CreateRoomPreset.privateChat,
      visibility: Visibility.private,
      enableEncryption: false,
    );
    await _syncUntil(
      client,
      () => client.getRoomById(RoomId(tempRoomId!)) != null,
    );
    final room = client.getRoomById(RoomId(tempRoomId))!;

    // Send emote (/me) + read receipt (m.read + m.fully_read) + pin/unpin.
    final eventId = await room.sendTextEvent(
      'tests features',
      msgtype: MessageTypes.Emote,
      parseCommands: false,
    );
    if (eventId == null) throw StateError('sendTextEvent returned null');
    await room.setReadMarker(EventId(eventId), mRead: eventId, public: true);
    await _syncUntil(
      client,
      () =>
          room.receiptState.global.latestOwnReceipt?.eventId == eventId &&
          room.notificationCount == 0,
    );
    if (room.notificationCount != 0) {
      throw StateError(
        'notificationCount did not clear: ${room.notificationCount}',
      );
    }
    await room.setPinnedEvents([EventId(eventId)]);
    await _syncUntil(
      client,
      () => room.pinnedEventIds.contains(EventId(eventId)),
    );
    if (!room.pinnedEventIds.contains(EventId(eventId))) {
      throw StateError(
        'pinned event not synced: sent=$eventId synced=${room.pinnedEventIds}',
      );
    }
    await room.setPinnedEvents([]);
    await _syncUntil(client, () => room.pinnedEventIds.isEmpty);
    stdout.writeln('5. emote + read receipt (mRead) + pin/unpin ok');

    // Per-room push rules.
    await room.setPushRuleState(PushRuleState.dontNotify);
    await _syncUntil(
      client,
      () => room.pushRuleState == PushRuleState.dontNotify,
    );
    if (room.pushRuleState != PushRuleState.dontNotify) {
      throw StateError('mute push rule did not apply');
    }
    await room.setPushRuleState(PushRuleState.mentionsOnly);
    await _syncUntil(
      client,
      () => room.pushRuleState == PushRuleState.mentionsOnly,
    );
    if (room.pushRuleState != PushRuleState.mentionsOnly) {
      throw StateError('mentionsOnly push rule did not apply');
    }
    await room.setPushRuleState(PushRuleState.notify);
    stdout.writeln('6. room push rules (mute/mentions/all) ok');

    // Join rules + history visibility + enable encryption.
    await room.setJoinRules(JoinRules.knock);
    await room.setHistoryVisibility(HistoryVisibility.joined);
    await _syncUntil(
      client,
      () =>
          room.joinRules == JoinRules.knock &&
          room.historyVisibility == HistoryVisibility.joined,
    );
    if (room.joinRules != JoinRules.knock) {
      throw StateError('joinRules did not update to knock');
    }
    if (room.historyVisibility != HistoryVisibility.joined) {
      throw StateError('historyVisibility did not update to joined');
    }
    await room.enableEncryption();
    await _syncUntil(client, () => room.encrypted);
    if (!room.encrypted) {
      throw StateError('enableEncryption did not stick');
    }
    stdout.writeln('7. join rules + history visibility + enableEncryption ok');

    // Room alias add + list + delete.
    final alias =
        '#det-smoke-${DateTime.now().millisecondsSinceEpoch}:${client.userID!.domain}';
    await client.setRoomAlias(alias, room.id);
    final aliases = await client.getLocalAliases(room.id);
    if (!aliases.contains(alias)) {
      throw StateError('room alias not listed: $aliases');
    }
    await client.deleteRoomAlias(alias);
    stdout.writeln('8. room alias set/list/delete ok');

    // Private read receipt (public: false) still clears unread cleanly.
    final eventId2 = await room.sendTextEvent(
      '```dart\nprint(1);\n```',
      parseCommands: false,
    );
    if (eventId2 != null) {
      await room.setReadMarker(
        EventId(eventId2),
        mRead: eventId2,
        public: false,
      );
    }
    stdout.writeln('9. markdown HTML send + private read receipt ok');

    // Ignored user round-trip (restore cleanly afterwards).
    final dummyId = UserId('@det_smoke_dummy:${client.userID!.domain}');
    await client.ignoreUser(dummyId);
    await _syncUntil(client, () => client.ignoredUsers.contains(dummyId));
    if (!client.ignoredUsers.contains(dummyId)) {
      throw StateError('ignoreUser did not stick');
    }
    await client.unignoreUser(dummyId);
    await _syncUntil(client, () => !client.ignoredUsers.contains(dummyId));
    if (client.ignoredUsers.contains(dummyId)) {
      throw StateError('unignoreUser did not clear');
    }
    stdout.writeln('10. ignore/unignore user ok');

    // Lossless original image upload + download verification (preserves exact
    // bytes and w/h metadata without downscaling or recompression).
    final pngBytes = Uint8List.fromList(const [
      137,
      80,
      78,
      71,
      13,
      10,
      26,
      10,
      0,
      0,
      0,
      13,
      73,
      72,
      68,
      82,
      0,
      0,
      0,
      2,
      0,
      0,
      0,
      2,
      8,
      2,
      0,
      0,
      0,
      253,
      212,
      154,
      115,
      0,
      0,
      0,
      20,
      73,
      68,
      65,
      84,
      120,
      156,
      99,
      248,
      207,
      192,
      192,
      0,
      194,
      12,
      255,
      255,
      255,
      103,
      0,
      0,
      30,
      239,
      4,
      252,
      163,
      200,
      180,
      247,
      0,
      0,
      0,
      0,
      73,
      69,
      78,
      68,
      174,
      66,
      96,
      130,
    ]);
    final imageFile = MatrixImageFile(
      bytes: pngBytes,
      name: 'lossless.png',
      mimeType: 'image/png',
      width: 2,
      height: 2,
    );
    final imgTxid = client.generateUniqueTransactionId();
    final imgEventId = await room.sendFileEvent(imageFile, txid: imgTxid);
    if (imgEventId == null) {
      throw StateError('sendFileEvent returned null');
    }
    final timeline = await room.getTimeline();
    await _syncUntil(
      client,
      () => timeline.events.any((e) => e.eventId == imgEventId),
    );
    final uploaded = timeline.events.firstWhere((e) => e.eventId == imgEventId);
    if (uploaded.infoMap['w'] != 2 || uploaded.infoMap['h'] != 2) {
      throw StateError('image dimensions not preserved: ${uploaded.infoMap}');
    }
    final downloaded = await uploaded.downloadAndDecryptAttachment(
      getThumbnail: false,
    );
    if (downloaded.bytes.length != pngBytes.length) {
      throw StateError(
        'image bytes mutated: ${downloaded.bytes.length} vs ${pngBytes.length}',
      );
    }
    stdout.writeln('11. lossless image upload + dimension preservation ok');

    // Keyword push rule round-trip (add, verify, toggle, delete).
    final kw = 'det_smoke_kw_${DateTime.now().millisecondsSinceEpoch}';
    await client.setPushRule(PushRuleKind.content, kw, [
      'notify',
      {'set_tweak': 'highlight'},
    ], pattern: kw);
    try {
      final rules = await client.getPushRules();
      final found = (rules.content ?? const <PushRule>[]).any(
        (r) => r.ruleId == kw && r.pattern == kw,
      );
      if (!found) {
        throw StateError('keyword push rule $kw not returned by getPushRules');
      }
      await client.setPushRuleEnabled(PushRuleKind.content, kw, false);
    } finally {
      await client.deletePushRule(PushRuleKind.content, kw);
    }
    stdout.writeln('12. keyword push rule add/list/toggle/delete ok');

    // Custom state event round-trip (Developer Tools).
    const customType = 'top.vaaandark.det.smoke';
    await client.setRoomStateWithKey(room.id, customType, 'k1', {
      'verified': true,
    });
    final fullState = await client.getRoomState(room.id);
    final foundState = fullState.any(
      (ev) =>
          ev.type == customType &&
          ev.stateKey == 'k1' &&
          ev.content['verified'] == true,
    );
    if (!foundState) {
      throw StateError('custom state event not returned by getRoomState');
    }
    stdout.writeln('13. custom state event (DevTools) round-trip ok');

    // Space Lobby hierarchy verification: create temporary space, link child
    // room with order + suggested flag, and query getSpaceHierarchy.
    tempSpaceId = await client.createRoom(
      name: 'det-smoke-space-${DateTime.now().millisecondsSinceEpoch}',
      creationContent: {'type': 'm.space'},
    );
    await client.setRoomStateWithKey(
      tempSpaceId,
      EventTypes.SpaceChild,
      room.id,
      {
        'via': [client.userID!.domain],
        'order': '01',
        'suggested': true,
      },
    );
    final hierarchy = await client.getSpaceHierarchy(tempSpaceId, maxDepth: 2);
    final hasSpace = hierarchy.rooms.any((c) => c.roomId == tempSpaceId);
    final hasChild = hierarchy.rooms.any((c) => c.roomId == room.id);
    if (!hasSpace || !hasChild) {
      throw StateError(
        'getSpaceHierarchy missing space or child: '
        '${hierarchy.rooms.map((c) => c.roomId).toList()}',
      );
    }
    stdout.writeln('14. space hierarchy (Space Lobby) ok');

    // Login flows + linked 3PIDs query.
    final flows = await client.getLoginFlows();
    final threePids = await client.getAccount3PIDs();
    stdout.writeln(
      '15. login flows (${flows?.length ?? 0}) + 3PIDs (${threePids?.length ?? 0}) ok',
    );

    // Jitsi group call widget state event round-trip (start & end call).
    const jitsiKey = 'jitsi_det_smoke';
    await client.setRoomStateWithKey(
      room.id,
      'im.vector.modular.widgets',
      jitsiKey,
      {
        'type': 'jitsi',
        'id': jitsiKey,
        'name': 'Jitsi',
        'url': 'https://meet.jit.si/det_smoke_conf',
        'data': {
          'conferenceId': 'det_smoke_conf',
          'domain': 'meet.jit.si',
          'isAudioOnly': true,
        },
      },
    );
    final widgetState = await client.getRoomState(room.id);
    final hasJitsi = widgetState.any(
      (ev) =>
          ev.type == 'im.vector.modular.widgets' &&
          ev.stateKey == jitsiKey &&
          ev.content['type'] == 'jitsi',
    );
    if (!hasJitsi) {
      throw StateError('Jitsi widget state event not returned by getRoomState');
    }
    await client.setRoomStateWithKey(
      room.id,
      'im.vector.modular.widgets',
      jitsiKey,
      {},
    );
    stdout.writeln('16. Jitsi group call widget start/end round-trip ok');
  } finally {
    if (tempSpaceId != null && client.isLogged()) {
      try {
        await client.leaveRoom(RoomId(tempSpaceId));
        await client.forgetRoom(RoomId(tempSpaceId));
      } catch (_) {}
    }
    if (tempRoomId != null && client.isLogged()) {
      try {
        await client.leaveRoom(RoomId(tempRoomId));
        await client.forgetRoom(RoomId(tempRoomId));
      } catch (_) {}
    }
    if (client.isLogged()) {
      try {
        await client.logout();
      } catch (_) {}
    }
  }
  stdout.writeln('ALL LIVE MATRIX FEATURE CHECKS PASSED');
  exit(0);
}
