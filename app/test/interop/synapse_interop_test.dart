import 'dart:convert';
import 'dart:io';

import 'package:det/core/det_client.dart';
import 'package:det/core/message_outbox.dart';
import 'package:det/core/secure_store.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// End-to-end interoperability suite executed against a **real** Matrix Synapse
/// homeserver (spun up via Docker in CI using `scripts/start-synapse-interop.sh`).
///
/// Automatically skipped during local offline unit test runs when
/// `DET_INTEROP_HOMESERVER` is unset. In CI (`interop` job), the variable is
/// set to `http://127.0.0.1:8008` and every single test must pass.
void main() {
  final homeserverUrl =
      Platform.environment['DET_INTEROP_HOMESERVER']?.trim() ?? '';
  final skipReason = homeserverUrl.isEmpty
      ? 'Set DET_INTEROP_HOMESERVER (e.g. http://127.0.0.1:8008) to run live Synapse interop tests'
      : null;

  HttpOverrides? previousHttpOverrides;
  late http.Client rawHttp;
  late String runId;

  late DetMatrixClient alice;
  late DetMatrixClient bob;
  late String aliceUser;
  late String alicePassword;
  late String bobUser;

  Future<Map<String, dynamic>> registerUser(
    String username,
    String password,
  ) async {
    final uri = Uri.parse('$homeserverUrl/_matrix/client/v3/register');
    final body = jsonEncode({
      'username': username,
      'password': password,
      'initial_device_display_name': 'Det Interop CI',
      'auth': {'type': 'm.login.dummy'},
    });
    var resp = await rawHttp.post(
      uri,
      headers: {'content-type': 'application/json'},
      body: body,
    );
    if (resp.statusCode == 401) {
      final challenge = jsonDecode(resp.body) as Map<String, dynamic>;
      final session = challenge['session'] as String?;
      resp = await rawHttp.post(
        uri,
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'username': username,
          'password': password,
          'initial_device_display_name': 'Det Interop CI',
          'auth': {'type': 'm.login.dummy', 'session': ?session},
        }),
      );
    }
    expect(
      resp.statusCode,
      200,
      reason:
          'Registration failed for $username: ${resp.statusCode} ${resp.body}',
    );
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<DetMatrixClient> createLiveClient({
    required String name,
    required Map<String, dynamic> auth,
  }) async {
    sqfliteFfiInit();
    final db = await MatrixSdkDatabase.init(
      name,
      database: await databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
    );
    final client = DetMatrixClient(
      name,
      database: db,
      httpClient: http.Client(),
      syncFilter: buildDetSyncFilter(),
      importantStateEvents: {
        EventTypes.RoomPowerLevels,
        EventTypes.RoomTopic,
        EventTypes.RoomPinnedEvents,
        EventTypes.RoomJoinRules,
        EventTypes.HistoryVisibility,
        EventTypes.Encryption,
        'm.space.child',
      },
      logLevel: Level.warning,
    );
    client.backgroundSync = false;
    await client.init(
      newToken: auth['access_token'] as String,
      newUserID: UserId(auth['user_id'] as String),
      newHomeserver: Uri.parse(homeserverUrl),
      newDeviceID: DeviceId(auth['device_id'] as String),
      newDeviceName: 'Det Interop CI',
      waitForFirstSync: false,
      waitUntilLoadCompletedLoaded: true,
    );
    return client;
  }

  Future<void> waitUntil(
    Future<bool> Function() predicate, {
    Duration timeout = const Duration(seconds: 15),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    fail(reason ?? 'Timed out waiting for condition after $timeout');
  }

  group('Live Matrix Synapse Interoperability', skip: skipReason, () {
    setUpAll(() async {
      // flutter_test installs a blocking HttpOverrides by default; restore real
      // dart:io sockets strictly for live interop tests.
      previousHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      SharedPreferences.setMockInitialValues({});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      MessageOutbox.instance.resetForTest();
      SlidingSyncController.clearCapabilityCache();
      SlidingSyncController.instance.httpClientFactory = http.Client.new;
      SlidingSyncController.instance.pollTimeout = const Duration(seconds: 3);
      SlidingSyncController.instance.initialBackoff = const Duration(
        milliseconds: 300,
      );

      rawHttp = http.Client();
      runId = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      aliceUser = 'det_alice_$runId';
      alicePassword = 'InteropPass!$runId';
      bobUser = 'det_bob_$runId';

      final aliceAuth = await registerUser(aliceUser, alicePassword);
      final bobAuth = await registerUser(bobUser, 'InteropBob!$runId');

      alice = await createLiveClient(
        name: 'interop_alice_$runId',
        auth: aliceAuth,
      );
      bob = await createLiveClient(name: 'interop_bob_$runId', auth: bobAuth);

      // Vault tokens via SecureStore as done in production app.dart.
      expect(
        await SecureStore.storeSessionToken('alice', alice.accessToken!),
        isTrue,
      );
      expect(await SecureStore.readSessionToken('alice'), alice.accessToken);
    });

    tearDownAll(() async {
      await SlidingSyncController.instance.detach();
      await alice.dispose();
      await bob.dispose();
      rawHttp.close();
      SecureStore.setBackendForTest(null);
      HttpOverrides.global = previousHttpOverrides;
    });

    test(
      '1. /_matrix/client/versions advertises MSC4186 Simplified Sliding Sync',
      () async {
        final resp = await rawHttp.get(
          Uri.parse('$homeserverUrl/_matrix/client/versions'),
        );
        expect(resp.statusCode, 200);
        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final unstable =
            (json['unstable_features'] as Map?)?.cast<String, dynamic>() ?? {};
        expect(
          unstable['org.matrix.simplified_msc3575'],
          isTrue,
          reason: 'Real Synapse should advertise org.matrix.simplified_msc3575',
        );
      },
    );

    late RoomId sharedRoomId;
    late String uniqueSearchMarker;

    test('2. Negotiates native MSC4186 Sliding Sync against real Synapse Pydantic validator', () async {
      await SlidingSyncController.instance.attach(
        alice,
        accountId: 'interop-alice-$runId',
        mode: SyncTransportMode.auto,
      );
      await waitUntil(
        () async =>
            SlidingSyncController.instance.activeTransport ==
                ActiveSyncTransport.slidingSync &&
            SlidingSyncController.instance.isSlidingSyncActive,
        reason:
            'SlidingSyncController did not activate MSC4186 against real Synapse '
            '(fallback=${SlidingSyncController.instance.lastFallbackReason})',
      );
      expect(SlidingSyncController.instance.lastFallbackReason, isNull);
    });

    test('3. Two-user room create, invite, join, MessageOutbox send, reply, edit, reaction, and redaction over real Synapse', () async {
      uniqueSearchMarker = 'det_synapse_interop_$runId';

      sharedRoomId = RoomId(
        await alice.createRoom(
          name: 'Interop Room $runId',
          topic: 'Real Synapse CI topic',
          invite: [bob.userID!],
        ),
      );

      // Bob syncs via standard /v3/sync and joins.
      await bob.oneShotSync(timeout: Duration.zero);
      await bob.joinRoomById(sharedRoomId);
      await bob.oneShotSync(timeout: Duration.zero);

      final bobRoom = bob.getRoomById(sharedRoomId);
      expect(bobRoom, isNotNull);

      // Wait for Alice's MSC4186 Sliding Sync to observe the room.
      await waitUntil(
        () async {
          await SlidingSyncController.syncOnce(alice);
          return alice.getRoomById(sharedRoomId) != null;
        },
        reason:
            'Alice did not observe newly created room via MSC4186 Sliding Sync',
      );
      final aliceRoom = alice.getRoomById(sharedRoomId)!;
      SlidingSyncController.instance.subscribeRoom(sharedRoomId);

      // Alice sends text via MessageOutbox (explicit det_tx_ txid).
      final aliceMsgId = await MessageOutbox.instance.sendText(
        aliceRoom,
        'Hello Bob $uniqueSearchMarker',
      );
      expect(aliceMsgId, isNotNull);
      expect(aliceMsgId, startsWith(r'$'));

      // Bob receives Alice's message from real Synapse.
      Event? aliceEventOnBob;
      await waitUntil(() async {
        await bob.oneShotSync(timeout: Duration.zero);
        final tl = await bobRoom!.getTimeline();
        for (final e in tl.events) {
          if (e.eventId == aliceMsgId) {
            aliceEventOnBob = e;
            return true;
          }
        }
        return false;
      }, reason: 'Bob did not receive Alice message from real Synapse');
      expect(aliceEventOnBob!.body, contains(uniqueSearchMarker));

      // Bob replies, reacts, and edits his reply via MessageOutbox.
      final bobReplyId = await MessageOutbox.instance.sendText(
        bobRoom!,
        'Initial reply from Bob',
        inReplyTo: aliceEventOnBob,
      );
      expect(bobReplyId, isNotNull);

      final reactionId = await MessageOutbox.instance.sendReaction(
        bobRoom,
        aliceEventOnBob!.eventId,
        '👍',
      );
      expect(reactionId, isNotNull);

      final editId = await MessageOutbox.instance.sendText(
        bobRoom,
        'Edited reply from Bob',
        editEventId: bobReplyId,
      );
      expect(editId, isNotNull);

      // Alice observes Bob's reply & edit through real Synapse MSC4186 Sliding Sync.
      await waitUntil(
        () async {
          await SlidingSyncController.syncOnce(alice);
          final tl = await aliceRoom.getTimeline();
          for (final e in tl.events) {
            if (e.eventId == bobReplyId) {
              final display = e.getDisplayEvent(tl);
              if (display.body.contains('Edited reply from Bob')) {
                return true;
              }
            }
          }
          return false;
        },
        reason:
            'Alice did not receive Bob edited reply over MSC4186 Sliding Sync',
      );

      // Alice sends a message and redacts it via MessageOutbox.
      final toDeleteId = await MessageOutbox.instance.sendText(
        aliceRoom,
        'Temporary message to redact',
      );
      expect(toDeleteId, isNotNull);
      final redactEventId = await MessageOutbox.instance.redactEvent(
        aliceRoom,
        toDeleteId!,
        reason: 'interop-cleanup',
      );
      expect(redactEventId, isNotNull);
    });

    test('4. Real Synapse txid idempotency: duplicate PUT with identical det_tx_ creates exactly one event', () async {
      final marker = 'txid_idem_$runId';
      final txid = MessageOutbox.instance.generateTxid();
      expect(txid, startsWith('det_tx_'));

      final encodedRoom = Uri.encodeComponent(sharedRoomId);
      final encodedTxid = Uri.encodeComponent(txid);
      final sendUri = Uri.parse(
        '$homeserverUrl/_matrix/client/v3/rooms/$encodedRoom/send/m.room.message/$encodedTxid',
      );
      final payload = jsonEncode({
        'msgtype': 'm.text',
        'body': 'Idempotent payload $marker',
      });
      final headers = {
        'authorization': 'Bearer ${alice.accessToken}',
        'content-type': 'application/json',
      };

      // PUT twice with the exact same txnId against real Synapse.
      final r1 = await rawHttp.put(sendUri, headers: headers, body: payload);
      final r2 = await rawHttp.put(sendUri, headers: headers, body: payload);
      expect(r1.statusCode, 200, reason: r1.body);
      expect(r2.statusCode, 200, reason: r2.body);

      final id1 = (jsonDecode(r1.body) as Map)['event_id'];
      final id2 = (jsonDecode(r2.body) as Map)['event_id'];
      expect(id1, isNotNull);
      expect(
        id2,
        equals(id1),
        reason: 'Synapse must return identical event_id for duplicate txnId',
      );

      // Verify /messages contains exactly ONE event with that marker.
      final msgsResp = await rawHttp.get(
        Uri.parse(
          '$homeserverUrl/_matrix/client/v3/rooms/$encodedRoom/messages?dir=b&limit=50',
        ),
        headers: {'authorization': 'Bearer ${alice.accessToken}'},
      );
      expect(msgsResp.statusCode, 200);
      final chunk = ((jsonDecode(msgsResp.body) as Map)['chunk'] as List)
          .cast<Map<String, dynamic>>();
      final matches = chunk.where((e) {
        final content = e['content'];
        return content is Map &&
            content['body'] == 'Idempotent payload $marker';
      }).toList();
      expect(matches, hasLength(1));
    });

    test('5. Spaces (m.space + m.space.child) & server-side search against real Synapse', () async {
      final spaceId = await alice.createRoom(
        name: 'Interop Space $runId',
        creationContent: {'type': 'm.space'},
      );
      await alice.setRoomStateWithKey(spaceId, 'm.space.child', sharedRoomId, {
        'via': ['interop.local'],
      });

      // Verify m.space.child state persisted on real Synapse.
      final stateResp = await rawHttp.get(
        Uri.parse(
          '$homeserverUrl/_matrix/client/v3/rooms/${Uri.encodeComponent(spaceId)}'
          '/state/m.space.child/${Uri.encodeComponent(sharedRoomId)}',
        ),
        headers: {'authorization': 'Bearer ${alice.accessToken}'},
      );
      expect(stateResp.statusCode, 200, reason: stateResp.body);
      final stateJson = jsonDecode(stateResp.body) as Map<String, dynamic>;
      expect(stateJson['via'], contains('interop.local'));

      // Verify real Synapse POST /_matrix/client/v3/search finds Alice's message.
      final searchResp = await rawHttp.post(
        Uri.parse('$homeserverUrl/_matrix/client/v3/search'),
        headers: {
          'authorization': 'Bearer ${alice.accessToken}',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'search_categories': {
            'room_events': {
              'search_term': uniqueSearchMarker,
              'order_by': 'recent',
            },
          },
        }),
      );
      expect(searchResp.statusCode, 200, reason: searchResp.body);
      final searchJson = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final roomEvents =
          ((searchJson['search_categories'] as Map)['room_events'] as Map);
      final results = (roomEvents['results'] as List?) ?? const [];
      expect(
        results,
        isNotEmpty,
        reason: 'Synapse search should return Alice message',
      );
    });

    test('6. Multi-device UIA deletion (m.login.password) & encrypted room state on real Synapse', () async {
      // Login a second device for Alice.
      final loginResp = await rawHttp.post(
        Uri.parse('$homeserverUrl/_matrix/client/v3/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': aliceUser},
          'password': alicePassword,
          'initial_device_display_name': 'Det Second Device',
        }),
      );
      expect(loginResp.statusCode, 200, reason: loginResp.body);
      final secondDeviceId =
          (jsonDecode(loginResp.body) as Map)['device_id'] as String;

      // List devices -> second device must exist.
      final devicesBefore = await alice.getDevices() ?? const <Device>[];
      expect(devicesBefore.any((d) => d.deviceId == secondDeviceId), isTrue);

      // Delete second device via real UIA password flow.
      final deleteUri = Uri.parse(
        '$homeserverUrl/_matrix/client/v3/devices/${Uri.encodeComponent(secondDeviceId)}',
      );
      final authHeaders = {
        'authorization': 'Bearer ${alice.accessToken}',
        'content-type': 'application/json',
      };
      final challengeResp = await rawHttp.delete(
        deleteUri,
        headers: authHeaders,
        body: '{}',
      );
      expect(challengeResp.statusCode, 401);
      final session =
          (jsonDecode(challengeResp.body) as Map)['session'] as String;

      final confirmResp = await rawHttp.delete(
        deleteUri,
        headers: authHeaders,
        body: jsonEncode({
          'auth': {
            'type': 'm.login.password',
            'session': session,
            'identifier': {'type': 'm.id.user', 'user': aliceUser},
            'password': alicePassword,
          },
        }),
      );
      expect(confirmResp.statusCode, 200, reason: confirmResp.body);

      final devicesAfter = await alice.getDevices() ?? const <Device>[];
      expect(devicesAfter.any((d) => d.deviceId == secondDeviceId), isFalse);

      // Encrypted room creation (m.megolm.v1.aes-sha2) & /keys/query verification.
      final encRoomId = await alice.createRoom(
        name: 'Encrypted Interop $runId',
        initialState: [
          StateEvent(
            type: EventTypes.Encryption,
            stateKey: '',
            content: {'algorithm': 'm.megolm.v1.aes-sha2'},
          ),
        ],
      );
      final encStateResp = await rawHttp.get(
        Uri.parse(
          '$homeserverUrl/_matrix/client/v3/rooms/${Uri.encodeComponent(encRoomId)}'
          '/state/m.room.encryption/',
        ),
        headers: {'authorization': 'Bearer ${alice.accessToken}'},
      );
      expect(encStateResp.statusCode, 200, reason: encStateResp.body);
      expect(
        (jsonDecode(encStateResp.body) as Map)['algorithm'],
        'm.megolm.v1.aes-sha2',
      );

      final keysResp = await rawHttp.post(
        Uri.parse('$homeserverUrl/_matrix/client/v3/keys/query'),
        headers: authHeaders,
        body: jsonEncode({
          'device_keys': {alice.userID!: <Object?>[], bob.userID!: <Object?>[]},
        }),
      );
      expect(keysResp.statusCode, 200, reason: keysResp.body);
    });

    test(
      '7. Clean fallback to standard /_matrix/client/v3/sync on real Synapse',
      () async {
        await SlidingSyncController.instance.setMode(
          SyncTransportMode.standardOnly,
        );
        expect(
          SlidingSyncController.instance.activeTransport,
          ActiveSyncTransport.standard,
        );
        expect(SlidingSyncController.instance.isSlidingSyncActive, isFalse);

        final bobRoom = bob.getRoomById(sharedRoomId)!;
        final fallbackMsgId = await MessageOutbox.instance.sendText(
          bobRoom,
          'Standard sync message $runId',
        );
        expect(fallbackMsgId, isNotNull);

        final aliceRoom = alice.getRoomById(sharedRoomId)!;
        await waitUntil(
          () async {
            await SlidingSyncController.syncOnce(alice);
            final tl = await aliceRoom.getTimeline();
            return tl.events.any((e) => e.eventId == fallbackMsgId);
          },
          reason: 'Alice did not receive message via /v3/sync fallback on real Synapse',
        );
      },
    );
  });
}
