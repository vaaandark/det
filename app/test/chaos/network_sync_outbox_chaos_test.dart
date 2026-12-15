import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:det/core/message_outbox.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/core/sliding_sync_translator.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

/// Deterministic chaos proxy wrapping a [MockMatrixHomeserver] that injects
/// HTTP 500/502/503/429, M_UNKNOWN_POS, HTML error pages, truncated JSON, and
/// socket ClientExceptions on demand.
class _ChaosHttpProxy {
  _ChaosHttpProxy(this.hs, {required int seed}) : _rng = math.Random(seed);

  final MockMatrixHomeserver hs;
  final math.Random _rng;
  double faultProbability = 0.0;
  int injectedFaults = 0;

  http.Client createClient() {
    final inner = hs.createHttpClient();
    return MockClient((request) async {
      final isSync =
          request.url.path == kSimplifiedSlidingSyncPath ||
          request.url.path == '/_matrix/client/v3/sync';
      if (isSync &&
          faultProbability > 0 &&
          _rng.nextDouble() < faultProbability) {
        injectedFaults++;
        switch (_rng.nextInt(6)) {
          case 0:
            return http.Response('<html>502 Bad Gateway</html>', 502);
          case 1:
            return http.Response(
              jsonEncode({
                'errcode': 'M_UNKNOWN_POS',
                'error': 'Chaos expired pos',
              }),
              400,
            );
          case 2:
            return http.Response('{"pos": "trunc', 200);
          case 3:
            return http.Response(
              jsonEncode({'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 10}),
              429,
            );
          case 4:
            throw http.ClientException('Chaos TCP reset', request.url);
          default:
            return http.Response('Service Unavailable', 503);
        }
      }
      final clone = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = request.bodyBytes;
      final streamed = await inner.send(clone);
      return http.Response.fromStream(streamed);
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chaos: Network, Sliding Sync & Outbox Storm', () {
    test('SlidingSyncController + DetNetworkController survive fault storm, rapid room subscriptions, mode flips, and lifecycle churn', () async {
      const seed = 20261222;
      final rng = math.Random(seed);
      SharedPreferences.setMockInitialValues({});
      SlidingSyncController.clearCapabilityCache();

      final hs = MockMatrixHomeserver();
      for (var i = 0; i < 6; i++) {
        hs.seedRoom(roomId: '!chaos_$i:hs.test', name: 'Chaos Room $i');
      }
      final proxy = _ChaosHttpProxy(hs, seed: seed);

      final client = await createTestClient(
        name: 'det_chaos_sync_storm',
        homeserver: hs,
      );
      final ss = SlidingSyncController.instance;
      final net = DetNetworkController.instance;
      ss.initialBackoff = const Duration(milliseconds: 10);
      ss.pollTimeout = const Duration(milliseconds: 60);
      ss.httpClientFactory = proxy.createClient;

      addTearDown(() async {
        ss.httpClientFactory = DetProxy.createHttpClient;
        ss.initialBackoff = const Duration(seconds: 2);
        ss.pollTimeout = const Duration(seconds: 30);
        await ss.detach();
        net.detach(client);
        await disposeTestClient(client);
        SlidingSyncController.clearCapabilityCache();
      });

      net.attach(client);
      await ss.attach(
        client,
        accountId: 'chaos_sync',
        mode: SyncTransportMode.auto,
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(ss.isSlidingSyncActive, isTrue);

      // Turn on 50% fault injection and hammer every public control method.
      proxy.faultProbability = 0.50;
      for (var step = 0; step < 80; step++) {
        switch (rng.nextInt(9)) {
          case 0:
            ss.ensureRoomWindow(rng.nextInt(600) - 20);
          case 1:
            ss.subscribeRoom('!chaos_${rng.nextInt(10)}:hs.test');
          case 2:
            ss.unsubscribeTyping('!chaos_${rng.nextInt(10)}:hs.test');
          case 3:
            ss.setOfflinePaused(rng.nextBool());
          case 4:
            ss.reconnectNow();
          case 5:
            net.onAppLifecycleChanged(
              AppLifecycleState.values[rng.nextInt(
                AppLifecycleState.values.length,
              )],
            );
          case 6:
            unawaited(net.reconnectNow(client, rng.nextBool()));
          case 7:
            if (step % 15 == 0) {
              await ss.setMode(
                ss.mode == SyncTransportMode.auto
                    ? SyncTransportMode.standardOnly
                    : SyncTransportMode.auto,
              );
            }
          case 8:
            await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      // Stabilize network and verify clean recovery.
      proxy.faultProbability = 0.0;
      ss.setOfflinePaused(false);
      await ss.setMode(SyncTransportMode.auto);
      await SlidingSyncController.syncOnce(client);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(ss.isSlidingSyncActive, isTrue);
      expect(ss.subscribedRoomIds.length, lessThanOrEqualTo(4));
      expect(ss.roomRangeEnd, greaterThanOrEqualTo(29));
    });

    test('MessageOutbox maintains strict txid idempotency under double-taps, 503 post-commit drops, and retries', () async {
      SharedPreferences.setMockInitialValues({});
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!outbox_chaos:hs.test', name: 'Outbox Chaos');

      final client = await createTestClient(
        name: 'det_chaos_outbox',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final outbox = MessageOutbox.instance;
      outbox.resetForTest();

      final room = client.getRoomById(RoomId('!outbox_chaos:hs.test'))!;

      // 1. Simulate triple-tap of identical message -> coalesced into a single send.
      final burst = await Future.wait([
        outbox.sendText(room, 'hello chaos'),
        outbox.sendText(room, 'hello chaos'),
        outbox.sendText(room, 'hello chaos'),
      ]);
      expect(burst.toSet().length, 1);
      expect(
        hs.sentMessages.where((m) => m == 'hello chaos').length,
        1,
        reason: 'Triple-tap must only commit once on homeserver',
      );

      // 2. Simulate network drop AFTER server commit (503) followed by retries.
      hs.dropSendResponseAfterCommitCount = 2;
      final committedBefore = hs.sentMessages.length;

      // First attempt commits on server then returns 503.
      await outbox.sendText(room, 'survive drop');
      // Second attempt with identical body reuses persisted txid, hits 503 again.
      await outbox.sendText(room, 'survive drop');
      // Third attempt succeeds and reuses same txid -> server deduplicates!
      await outbox.sendText(room, 'survive drop');

      expect(
        hs.sentMessages
            .skip(committedBefore)
            .where((m) => m == 'survive drop')
            .length,
        1,
        reason: 'Server must commit exact once across retries with reused txid',
      );
      final txidsForSurvive = hs.sentTxids
          .where((t) => t.startsWith('det_tx_'))
          .toList();
      expect(txidsForSurvive.length, greaterThanOrEqualTo(2));
    });
  });
}
