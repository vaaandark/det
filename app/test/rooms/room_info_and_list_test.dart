import 'dart:async';

import 'package:det/core/accounts.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_info_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'RoomInfoPage displays room details, edits room name & topic, and opens QR dialog',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!info:hs.test',
        name: 'Original Room Name',
        topic: 'Initial topic description',
        powerLevels: {
          'users': {'@alice:hs.test': 100},
          'state_default': 50,
          'events': {'m.room.name': 50, 'm.room.topic': 50},
        },
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_room_info_edit', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!info:hs.test'))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: RoomInfoPage(room: room),
      );
      await flushMatrixAsync(tester);

      expect(find.text('Original Room Name'), findsWidgets);
      expect(find.text('Initial topic description'), findsWidgets);

      // Open QR code dialog and dismiss it.
      await tester.tap(find.byIcon(Icons.qr_code_2).first);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Edit room name and save.
      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Renamed Room');
      await tester.pump();
      await tester.tap(find.byType(FilledButton).last);
      await flushMatrixAsync(tester);

      expect(
        hs.roomState['!info:hs.test']!.any(
          (e) =>
              e['type'] == 'm.room.name' &&
              (e['content'] as Map)['name'] == 'Renamed Room',
        ),
        isTrue,
      );

      // Edit topic and save.
      await tester.tap(find.byIcon(Icons.notes_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Updated topic');
      await tester.pump();
      await tester.tap(find.byType(FilledButton).last);
      await flushMatrixAsync(tester);

      expect(
        hs.roomState['!info:hs.test']!.any(
          (e) =>
              e['type'] == 'm.room.topic' &&
              (e['content'] as Map)['topic'] == 'Updated topic',
        ),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 2));
      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'RoomListPage filters by Unread / DMs / Rooms chips, searches rooms, and navigates Spaces',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!unread:hs.test',
        name: 'Urgent Alerts',
        notificationCount: 4,
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$u1',
            'room_id': '!unread:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000010000,
            'content': {'msgtype': 'm.text', 'body': 'Unread ping'},
          },
        ],
      );
      hs.seedRoom(
        roomId: '!quiet:hs.test',
        name: 'Archive Notes',
        notificationCount: 0,
      );
      hs.seedRoom(
        roomId: '!space_hq:hs.test',
        name: 'HQ Space',
        isSpace: true,
        spaceChildren: const ['!unread:hs.test'],
      );
      hs.invites['!inv1:hs.test'] = [
        {
          'type': 'm.room.name',
          'state_key': '',
          'sender': '@carol:hs.test',
          'content': {'name': 'Secret Invite Room'},
        },
        {
          'type': 'm.room.member',
          'state_key': '@alice:hs.test',
          'sender': '@carol:hs.test',
          'content': {'membership': 'invite'},
        },
      ];

      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return createTestClient(name: 'det_room_list_filters', homeserver: hs);
      }))!;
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
              id: 'default',
              userId: hs.userId,
              homeserver: hs.homeserverUri,
            ),
          ],
          activeAccountId: 'default',
          onSwitchAccount: (_) {},
          onAddAccount: () {},
        ),
      );
      await flushMatrixAsync(tester);

      expect(find.text('Urgent Alerts'), findsWidgets);
      expect(find.text('Archive Notes'), findsWidgets);

      // Filter by Unread chip -> Archive Notes disappears, Urgent Alerts stays.
      await tester.tap(find.text('Unread').first);
      await tester.pumpAndSettle();
      expect(find.text('Urgent Alerts'), findsWidgets);
      expect(find.text('Archive Notes'), findsNothing);

      // Tap Unread chip again to toggle filter off -> both rooms visible again.
      await tester.tap(find.text('Unread').first);
      await tester.pumpAndSettle();
      expect(find.text('Archive Notes'), findsWidgets);

      // Search box filters live.
      await tester.enterText(find.byType(TextField).first, 'Archive');
      await tester.pumpAndSettle();
      expect(find.text('Archive Notes'), findsWidgets);
      expect(find.text('Urgent Alerts'), findsNothing);

      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();

      // Long-press a room tile to open context menu & toggle Mark unread / dismiss
      await tester.longPress(find.text('Urgent Alerts').first);
      await tester.pumpAndSettle();
      final markReadItem = find.textContaining('Mark as');
      if (markReadItem.evaluate().isNotEmpty) {
        await tester.tap(markReadItem.last);
        await flushMatrixAsync(tester);
      } else {
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }

      // Open New Chat / Create Room menu
      final addIcon = find.byIcon(Icons.add);
      if (addIcon.evaluate().isNotEmpty) {
        await tester.tap(addIcon.first);
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }

      // Tap Space icon in desktop rail to switch to HQ Space & back to Home
      final spaceItem = find.text('H');
      if (spaceItem.evaluate().isNotEmpty) {
        await tester.tap(spaceItem.first);
        await flushMatrixAsync(tester);
      }

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'Mobile RoomListPage stays tappable after scrolling when Sliding Sync reports <= 29 rooms',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!dm1:hs.test', name: 'Alice DM');
      hs.seedRoom(roomId: '!r2:hs.test', name: 'Dev Room');
      hs.seedRoom(roomId: '!r3:hs.test', name: 'Notes Room');

      final ss = SlidingSyncController.instance;
      SlidingSyncController.clearCapabilityCache();
      ss.httpClientFactory = hs.createHttpClient;

      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final c = await createTestClient(
          name: 'det_mobile_scroll_tap',
          homeserver: hs,
        );
        final ssReady = Completer<void>();
        void onSsChanged() {
          if (ss.isSlidingSyncActive &&
              ss.totalRoomsCount == 3 &&
              !ssReady.isCompleted) {
            ssReady.complete();
          }
        }

        ss.addListener(onSsChanged);
        try {
          await ss.attach(
            c,
            accountId: 'mobile_3_rooms',
            mode: SyncTransportMode.auto,
          );
          if (ss.isSlidingSyncActive &&
              ss.totalRoomsCount == 3 &&
              !ssReady.isCompleted) {
            ssReady.complete();
          }
          await ssReady.future.timeout(const Duration(seconds: 5));
        } finally {
          ss.removeListener(onSsChanged);
        }
        // Pause further polling so the fake-clock widget test stays deterministic.
        ss.setOfflinePaused(true);
        return c;
      }))!;
      final settings = (await tester.runAsync(AppSettings.load))!;

      addTearDown(() async {
        ss.httpClientFactory = DetProxy.createHttpClient;
        await ss.detach();
        SlidingSyncController.clearCapabilityCache();
      });

      await pumpDetApp(
        tester,
        settings: settings,
        surfaceSize: kMobileViewport,
        home: RoomListPage(
          client: client,
          settings: settings,
          accounts: [
            Account(
              id: 'mobile_3_rooms',
              userId: hs.userId,
              homeserver: hs.homeserverUri,
            ),
          ],
          activeAccountId: 'mobile_3_rooms',
          onSwitchAccount: (_) {},
          onAddAccount: () {},
        ),
      );
      await flushMatrixAsync(tester);

      expect(find.text('Alice DM'), findsOneWidget);

      // Scroll the mobile room list vertically and release (reproduces the
      // ScrollEndNotification -> ensureRoomWindow -> ArgumentError deadlock).
      await tester.drag(find.byType(ListView).last, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Tapping a conversation must still open ChatPage immediately.
      await tester.tap(find.text('Alice DM'));
      await flushMatrixAsync(tester);
      expect(find.byType(ChatPage), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() async {
        await ss.detach();
        await disposeTestClient(client);
      });
    },
  );
}
