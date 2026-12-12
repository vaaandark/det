@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:det/core/det_client.dart';
import 'package:det/core/message_outbox.dart';
import 'package:det/core/secure_store.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/settings/megolm_key_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

/// End-to-end interoperability suite executed against a **real** Matrix Synapse
/// homeserver (spun up via Docker in CI using `scripts/start-synapse-interop.sh`)
/// with real Rust `vodozemac` Olm + Megolm E2EE.
///
/// Automatically skipped during local offline unit test runs when
/// `DET_INTEROP_HOMESERVER` is unset. In CI (`real synapse interop` job), both
/// `DET_INTEROP_HOMESERVER` and `DET_VODOZEMAC_LIB` are set and every single
/// test must pass.
void main() {
  final homeserverUrl =
      Platform.environment['DET_INTEROP_HOMESERVER']?.trim() ?? '';
  final vodLibDir = Platform.environment['DET_VODOZEMAC_LIB']?.trim() ?? '';
  final skipReason = homeserverUrl.isEmpty
      ? 'Set DET_INTEROP_HOMESERVER (e.g. http://127.0.0.1:8008) to run live Synapse interop tests'
      : null;

  HttpOverrides? previousHttpOverrides;
  late http.Client rawHttp;
  late String runId;
  bool vodozemacReady = false;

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
      shareKeysWith: ShareKeysWith.all,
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
    Duration timeout = const Duration(seconds: 25),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await predicate()) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    fail(reason ?? 'Timed out waiting for condition after $timeout');
  }

  group('Live Matrix Synapse Interoperability', skip: skipReason, () {
    setUpAll(() async {
      // flutter_test installs a blocking HttpOverrides by default; restore
      // real dart:io sockets strictly for live interop tests.
      previousHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;

      if (vodLibDir.isNotEmpty) {
        await vod.init(
          libraryPath: vodLibDir.endsWith('/') ? vodLibDir : '$vodLibDir/',
        );
        vodozemacReady = true;
      }

      SharedPreferences.setMockInitialValues({});
      SecureStore.setBackendForTest(MemorySecureKeyValueStore());
      MessageOutbox.instance.resetForTest();
      SlidingSyncController.clearCapabilityCache();
      SlidingSyncController.instance.httpClientFactory = http.Client.new;
      SlidingSyncController.instance.pollTimeout = const Duration(seconds: 5);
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

    test('6. Real E2EE (vodozemac Olm + Megolm) bidirectional encrypted messaging over real Synapse & MSC4186', () async {
      expect(
        vodozemacReady,
        isTrue,
        reason: 'DET_VODOZEMAC_LIB must be provided in CI to prove real Olm/Megolm E2EE',
      );
      expect(alice.encryptionEnabled, isTrue);
      expect(bob.encryptionEnabled, isTrue);

      // Ensure both devices have uploaded Olm device & one-time keys.
      await SlidingSyncController.syncOnce(alice);
      await bob.oneShotSync(timeout: Duration.zero);

      final encRoomId = RoomId(
        await alice.createRoom(
          name: 'Encrypted E2EE Interop $runId',
          invite: [bob.userID!],
          initialState: [
            StateEvent(
              type: EventTypes.Encryption,
              stateKey: '',
              content: {'algorithm': 'm.megolm.v1.aes-sha2'},
            ),
          ],
        ),
      );

      // Bob joins the encrypted room.
      await bob.oneShotSync(timeout: Duration.zero);
      await bob.joinRoomById(encRoomId);
      await bob.oneShotSync(timeout: Duration.zero);

      // Alice observes the encrypted room and Bob's membership via MSC4186.
      await waitUntil(() async {
        await SlidingSyncController.syncOnce(alice);
        final r = alice.getRoomById(encRoomId);
        if (r == null || !r.encrypted) return false;
        final members = await r.requestParticipants();
        return members.any(
          (m) => m.id == bob.userID && m.membership == Membership.join,
        );
      }, reason: 'Alice did not see encrypted room + Bob join via MSC4186');

      final aliceEncRoom = alice.getRoomById(encRoomId)!;
      final bobEncRoom = bob.getRoomById(encRoomId)!;
      expect(aliceEncRoom.encrypted, isTrue);
      expect(bobEncRoom.encrypted, isTrue);
      SlidingSyncController.instance.subscribeRoom(encRoomId);

      // Alice encrypts & sends secret plaintext through MessageOutbox.
      final aliceSecret = 'E2EE_ALICE_SECRET_$runId';
      final encEventId = await MessageOutbox.instance.sendText(
        aliceEncRoom,
        aliceSecret,
      );
      expect(encEventId, isNotNull);

      // Wire-level proof on real Synapse: event MUST be m.room.encrypted
      // with Megolm ciphertext and ZERO plaintext leakage.
      final rawMsgsResp = await rawHttp.get(
        Uri.parse(
          '$homeserverUrl/_matrix/client/v3/rooms/${Uri.encodeComponent(encRoomId)}/messages?dir=b&limit=20',
        ),
        headers: {'authorization': 'Bearer ${alice.accessToken}'},
      );
      expect(rawMsgsResp.statusCode, 200, reason: rawMsgsResp.body);
      expect(
        rawMsgsResp.body,
        isNot(contains(aliceSecret)),
        reason: 'Plaintext MUST NEVER appear on wire in an E2EE room',
      );
      final rawChunk = ((jsonDecode(rawMsgsResp.body) as Map)['chunk'] as List)
          .cast<Map<String, dynamic>>();
      final rawEncrypted = rawChunk.firstWhere(
        (e) => e['event_id'] == encEventId,
      );
      expect(rawEncrypted['type'], EventTypes.Encrypted);
      final rawContent = (rawEncrypted['content'] as Map)
          .cast<String, dynamic>();
      expect(rawContent['algorithm'], 'm.megolm.v1.aes-sha2');
      expect((rawContent['ciphertext'] as String?)?.isNotEmpty, isTrue);

      // Bob syncs Olm to-device m.room_key + Megolm event & decrypts plaintext.
      Event? decryptedOnBob;
      await waitUntil(() async {
        await bob.oneShotSync(timeout: Duration.zero);
        await bob.processToDeviceQueue();
        final tl = await bobEncRoom.getTimeline();
        for (final e in tl.events) {
          if (e.eventId == encEventId &&
              !e.isUnableToDecrypt &&
              e.body == aliceSecret) {
            decryptedOnBob = e;
            return true;
          }
        }
        return false;
      }, reason: 'Bob failed to decrypt Alice Megolm message on real Synapse');
      expect(decryptedOnBob!.body, aliceSecret);
      expect(decryptedOnBob!.isUnableToDecrypt, isFalse);

      // Reverse direction: Bob encrypts a reply -> Alice receives Olm
      // to-device room key + Megolm ciphertext via MSC4186 Sliding Sync
      // and decrypts it back to plaintext!
      final bobSecret = 'E2EE_BOB_REPLY_$runId';
      final bobEncEventId = await MessageOutbox.instance.sendText(
        bobEncRoom,
        bobSecret,
      );
      expect(bobEncEventId, isNotNull);

      Event? decryptedOnAlice;
      await waitUntil(
        () async {
          await SlidingSyncController.syncOnce(alice);
          final tl = await aliceEncRoom.getTimeline();
          for (final e in tl.events) {
            if (e.eventId == bobEncEventId &&
                !e.isUnableToDecrypt &&
                e.body == bobSecret) {
              decryptedOnAlice = e;
              return true;
            }
          }
          return false;
        },
        reason:
            'Alice failed to decrypt Bob Megolm reply via MSC4186 Sliding Sync',
      );
      expect(decryptedOnAlice!.body, bobSecret);
      expect(decryptedOnAlice!.isUnableToDecrypt, isFalse);

      // Real Rust vodozemac AES-256-CTR Megolm key file export -> wrong
      // passphrase rejection -> real decrypt -> import roundtrip (no XOR stub).
      final exportPassphrase = 'RealMegolmBackup!$runId';
      final exported = await exportClientRoomKeys(alice, exportPassphrase);
      expect(exported.count, greaterThanOrEqualTo(1));
      final armored = utf8.decode(exported.bytes);
      expect(armored, contains('-----BEGIN MEGOLM SESSION DATA-----'));

      await expectLater(
        decryptMegolmKeyFile(armored, 'wrong-passphrase'),
        throwsA(isA<FormatException>()),
      );

      final decryptedSessions = await decryptMegolmKeyFile(
        armored,
        exportPassphrase,
      );
      expect(
        decryptedSessions.any((s) => s['room_id'] == encRoomId),
        isTrue,
        reason: 'Exported Megolm key file must contain session for $encRoomId',
      );

      final importedCount = await importClientRoomKeys(
        bob,
        exported.bytes,
        exportPassphrase,
      );
      expect(importedCount, greaterThanOrEqualTo(1));
    });

    test('7. Multi-device UIA deletion (m.login.password) on real Synapse', () async {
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
    });

    test('8. Clean fallback to standard /_matrix/client/v3/sync on real Synapse without blocking on background long-poll', () async {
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
      final sw = Stopwatch()..start();
      await waitUntil(
        () async {
          await SlidingSyncController.syncOnce(alice);
          final tl = await aliceRoom.getTimeline();
          return tl.events.any((e) => e.eventId == fallbackMsgId);
        },
        reason: 'Alice did not receive message via /v3/sync fallback on real Synapse',
      );
      sw.stop();
      // Regression guard for the 30s backgroundSync long-poll deadlock fixed
      // in SlidingSyncController.syncOnce: fallback sync should finish fast.
      expect(sw.elapsed, lessThan(const Duration(seconds: 15)));
    });
  });
}
