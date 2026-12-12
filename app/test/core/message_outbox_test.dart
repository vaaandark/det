import 'package:det/core/message_outbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('MessageOutbox explicit txid & idempotency', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      MessageOutbox.instance.resetForTest();
    });

    tearDown(() {
      MessageOutbox.instance.resetForTest();
    });

    test('generateTxid produces unique URL-safe det_tx_ identifiers', () {
      final outbox = MessageOutbox.instance;
      final seen = <String>{};
      final validPattern = RegExp(r'^det_tx_[a-z0-9]+_[a-z0-9]+_[0-9a-f]{16}$');
      for (var i = 0; i < 200; i++) {
        final txid = outbox.generateTxid();
        expect(validPattern.hasMatch(txid), isTrue, reason: 'Bad txid: $txid');
        expect(seen.add(txid), isTrue, reason: 'Duplicate txid: $txid');
      }
    });

    test('reuses exact persisted txid across crash/restart after dropped response (no duplicate event)', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!r1:hs.test', name: 'Outbox Room');
      hs.dropSendResponseAfterCommitCount = 1;

      final client = await createTestClient(
        name: 'outbox_retry',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));
      final room = client.getRoomById(RoomId('!r1:hs.test'))!;

      // First send: server commits event then drops the HTTP response (503).
      // matrix SDK marks the pending event as failed and returns null.
      final firstResult = await MessageOutbox.instance.sendText(
        room,
        'idempotent hello',
      );
      expect(firstResult, isNull);
      expect(hs.sentTxids, hasLength(1));
      final firstTxid = hs.sentTxids.first;
      expect(firstTxid, startsWith('det_tx_'));
      expect(hs.sentMessages, ['idempotent hello']);
      expect(MessageOutbox.instance.pendingEntries, hasLength(1));
      expect(MessageOutbox.instance.pendingEntries.first.txid, firstTxid);

      // Simulate app restart (clear in-memory cache; reload from SharedPreferences).
      MessageOutbox.instance.resetForTest();
      await MessageOutbox.instance.ensureLoaded();
      expect(MessageOutbox.instance.pendingEntries, hasLength(1));
      expect(MessageOutbox.instance.pendingEntries.first.txid, firstTxid);

      // Retry sending the restored draft: MUST reuse exact same txid and NOT create duplicate!
      final eventId = await MessageOutbox.instance.sendText(
        room,
        'idempotent hello',
      );
      expect(eventId, isNotNull);
      expect(hs.sentTxids, [firstTxid, firstTxid]);
      expect(hs.sentMessages, ['idempotent hello']); // Only 1 server event!
      expect(MessageOutbox.instance.pendingEntries, isEmpty);
    });

    test('coalesces concurrent double-tap sends for the same payload into one request', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!r1:hs.test', name: 'DoubleTap Room');

      final client = await createTestClient(
        name: 'outbox_dedup',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));
      final room = client.getRoomById(RoomId('!r1:hs.test'))!;

      final results = await Future.wait([
        MessageOutbox.instance.sendText(room, 'tap once'),
        MessageOutbox.instance.sendText(room, 'tap once'),
      ]);
      expect(results[0], isNotNull);
      expect(results[0], equals(results[1]));
      expect(hs.sentTxids, hasLength(1));
      expect(hs.sentMessages, ['tap once']);
    });

    test('subsequent distinct sends of identical text get fresh txids once acknowledged', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!r1:hs.test', name: 'Repeat OK Room');

      final client = await createTestClient(
        name: 'outbox_repeat',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));
      final room = client.getRoomById(RoomId('!r1:hs.test'))!;

      final id1 = await MessageOutbox.instance.sendText(room, 'ok');
      final id2 = await MessageOutbox.instance.sendText(room, 'ok');
      expect(id1, isNot(equals(id2)));
      expect(hs.sentTxids, hasLength(2));
      expect(hs.sentTxids[0], isNot(equals(hs.sentTxids[1])));
      expect(hs.sentMessages, ['ok', 'ok']);
    });

    test('expires stale pending txids after 24h TTL', () async {
      final outbox = MessageOutbox.instance;
      final t0 = DateTime.utc(2026, 12, 10, 0, 0, 0);
      final fp = MessageOutbox.fingerprintFor('text', ['m.text', 'ping']);

      final tx1 = await outbox.acquireTxid(
        roomId: '!r1:hs.test',
        fingerprint: fp,
        now: t0,
      );
      // Same within 24h
      final txSame = await outbox.acquireTxid(
        roomId: '!r1:hs.test',
        fingerprint: fp,
        now: t0.add(const Duration(hours: 2)),
      );
      expect(txSame, tx1);

      // Expired after 25h -> fresh txid
      outbox.resetForTest();
      final tx2 = await outbox.acquireTxid(
        roomId: '!r1:hs.test',
        fingerprint: fp,
        now: t0.add(const Duration(hours: 25)),
      );
      expect(tx2, isNot(equals(tx1)));
    });
  });
}
