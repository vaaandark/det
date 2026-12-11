import 'dart:async';

import 'package:det/core/accounts.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  tearDown(() async {
    SlidingSyncController.instance.httpClientFactory =
        DetProxy.createHttpClient;
    SlidingSyncController.instance.pollTimeout = const Duration(seconds: 30);
    SlidingSyncController.clearCapabilityCache();
  });

  testWidgets(
    'E2E MSC4186: RoomList -> ChatPage -> send & receive live message -> M_UNKNOWN_POS recovery with 0 /v3/sync hits',
    (tester) async {
      final hs = MockMatrixHomeserver(
        supportsSlidingSync: true,
        validateSynapseSlidingSyncBody: true,
      );
      hs.seedRoom(
        roomId: '!e2e:hs.test',
        name: 'MSC4186 Lounge',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$init_1',
            'room_id': '!e2e:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Welcome to Sliding Sync'},
          },
        ],
      );
      hs.seedRoom(
        roomId: '!space_e2e:hs.test',
        name: 'Det Space',
        isSpace: true,
        spaceChildren: const ['!e2e:hs.test'],
      );

      final ctrl = SlidingSyncController.instance;
      SlidingSyncController.clearCapabilityCache();
      ctrl.httpClientFactory = hs.createHttpClient;
      ctrl.pollTimeout = const Duration(milliseconds: 250);

      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final c = await createTestClient(
          name: 'det_e2e_msc4186',
          homeserver: hs,
          suppressStandardSync: true,
          runInitialSync: false,
        );
        DetNetworkController.instance.attach(c);
        await ctrl.attach(c, accountId: 'e2e_1', mode: SyncTransportMode.auto);
        // Wait for initial MSC4186 sync to populate rooms.
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (c.rooms.isEmpty && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        return c;
      }))!;

      expect(ctrl.isSlidingSyncActive, isTrue);
      expect(hs.standardSyncCount, 0);
      expect(hs.slidingSyncCount, greaterThanOrEqualTo(1));

      final settings = (await tester.runAsync(AppSettings.load))!;
      await pumpDetApp(
        tester,
        settings: settings,
        surfaceSize: kDesktopViewport,
        home: RoomListPage(
          client: client,
          settings: settings,
          accounts: [
            Account(
              id: 'e2e_1',
              userId: hs.userId,
              homeserver: hs.homeserverUri,
            ),
          ],
          activeAccountId: 'e2e_1',
          onSwitchAccount: (_) {},
          onAddAccount: () {},
        ),
      );
      await flushMatrixAsync(tester);

      // Room from MSC4186 appears in room list.
      expect(find.text('MSC4186 Lounge'), findsWidgets);

      // Open room in split-view desktop pane.
      await tester.tap(find.text('MSC4186 Lounge').first);
      await flushMatrixAsync(tester);

      // Initial timeline message renders (both in split-view room preview and ChatPage).
      expect(find.textContaining('Welcome to Sliding Sync'), findsWidgets);

      // Verify room subscription was registered in SlidingSyncController.
      expect(ctrl.subscribedRoomIds, contains('!e2e:hs.test'));
      expect(ctrl.activeTypingRoomId, '!e2e:hs.test');

      // Send a message through ChatPage composer.
      final composer = find.byType(TextField).last;
      await tester.enterText(composer, 'Hello from E2E test!');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      await flushMatrixAsync(tester);

      expect(hs.sentMessages, contains('Hello from E2E test!'));

      // Inject a remote reply + M_UNKNOWN_POS expiry and trigger syncOnce.
      hs.injectUnknownPosCount = 1;
      hs.injectMessage(
        roomId: '!e2e:hs.test',
        sender: '@bob:hs.test',
        body: 'Live reply after M_UNKNOWN_POS!',
      );
      await tester.runAsync(() => SlidingSyncController.syncOnce(client));
      await flushMatrixAsync(tester);

      expect(
        find.textContaining('Live reply after M_UNKNOWN_POS!'),
        findsWidgets,
      );
      // Zero /_matrix/client/v3/sync requests fired throughout the entire E2E flow!
      expect(hs.standardSyncCount, 0);
      // Every single Sliding Sync POST passed strict Synapse SlidingSyncBody validation!
      expect(hs.slidingSyncBodies, isNotEmpty);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await clearTestToasts(tester);
      await tester.runAsync(() async {
        DetNetworkController.instance.detach(client);
        await disposeTestClient(client);
      });
    },
  );

  test('E2E Runtime 404 Auto-Fallback: gracefully switches from MSC4186 to legacy /v3/sync and loads rooms', () async {
    SharedPreferences.setMockInitialValues({});
    SlidingSyncController.clearCapabilityCache();

    final hs = MockMatrixHomeserver(
      supportsSlidingSync: true,
      failSlidingSyncWith404: true,
    );
    hs.seedRoom(roomId: '!legacy:hs.test', name: 'Legacy Fallback Room');

    final ctrl = SlidingSyncController.instance;
    ctrl.httpClientFactory = hs.createHttpClient;
    ctrl.pollTimeout = const Duration(milliseconds: 150);

    final fellBack = Completer<void>();
    void listener() {
      if (ctrl.activeTransport == ActiveSyncTransport.standard &&
          ctrl.serverSupportsSlidingSync == false &&
          !fellBack.isCompleted) {
        fellBack.complete();
      }
    }

    ctrl.addListener(listener);
    final client = await createTestClient(
      name: 'det_e2e_404_fallback',
      homeserver: hs,
      suppressStandardSync: true,
      runInitialSync: false,
    );
    addTearDown(() async {
      ctrl.removeListener(listener);
      await disposeTestClient(client);
    });

    await ctrl.attach(
      client,
      accountId: 'e2e_404',
      mode: SyncTransportMode.auto,
    );
    await fellBack.future.timeout(const Duration(seconds: 5));

    expect(ctrl.activeTransport, ActiveSyncTransport.standard);
    expect(client.suppressStandardSync, isFalse);

    await SlidingSyncController.syncOnce(client);
    expect(hs.standardSyncCount, greaterThanOrEqualTo(1));
    expect(client.rooms.any((r) => r.id == '!legacy:hs.test'), isTrue);
  });
}
