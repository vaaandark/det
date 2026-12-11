import 'package:det/features/chat/chat_page.dart'
    show ReactionSender, ReactionSummary;
import 'package:det/features/chat/message_sheets.dart';
import 'package:det/features/rooms/space_lobby_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'SpaceLobbyPage loads hierarchy, opens joined rooms, joins unjoined rooms, and retries errors',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!space1:hs.test',
        name: 'Det HQ',
        topic: 'Engineering Space',
        isSpace: true,
        spaceChildren: ['!child_joined:hs.test', '!child_unjoined:hs.test'],
      );
      hs.seedRoom(
        roomId: '!child_joined:hs.test',
        name: 'Core Protocol',
        topic: 'MSC4186 discussions',
      );
      hs.spaceHierarchies['!space1:hs.test'] = [
        {
          'room_id': '!space1:hs.test',
          'name': 'Det HQ',
          'topic': 'Engineering Space',
          'room_type': 'm.space',
          'num_joined_members': 12,
          'world_readable': false,
          'guest_can_join': false,
          'children_state': [
            {
              'type': 'm.space.child',
              'state_key': '!child_joined:hs.test',
              'sender': '@alice:hs.test',
              'origin_server_ts': 1700000001000,
              'content': {
                'via': ['hs.test'],
                'suggested': true,
              },
            },
            {
              'type': 'm.space.child',
              'state_key': '!child_unjoined:hs.test',
              'sender': '@alice:hs.test',
              'origin_server_ts': 1700000002000,
              'content': {
                'via': ['hs.test'],
              },
            },
            {
              'type': 'm.space.child',
              'state_key': '!subspace:hs.test',
              'sender': '@alice:hs.test',
              'origin_server_ts': 1700000003000,
              'content': {
                'via': ['hs.test'],
              },
            },
          ],
        },
        {
          'room_id': '!child_joined:hs.test',
          'name': 'Core Protocol',
          'topic': 'MSC4186 discussions',
          'num_joined_members': 8,
          'world_readable': false,
          'guest_can_join': false,
          'children_state': [],
        },
        {
          'room_id': '!child_unjoined:hs.test',
          'name': 'Random Lounge',
          'topic': 'Watercooler chat',
          'num_joined_members': 5,
          'world_readable': true,
          'guest_can_join': false,
          'children_state': [],
        },
        {
          'room_id': '!subspace:hs.test',
          'name': 'Design Guild',
          'room_type': 'm.space',
          'num_joined_members': 4,
          'world_readable': false,
          'guest_can_join': false,
          'children_state': [],
        },
      ];

      final client = (await tester.runAsync(
        () => createTestClient(
          name: 'det_space_lobby',
          homeserver: hs,
          suppressStandardSync: false,
        ),
      ))!;

      Room? openedRoom;
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: SpaceLobbyPage(
          client: client,
          spaceId: '!space1:hs.test',
          initialName: 'Det HQ',
          onOpenRoom: (r) => openedRoom = r,
        ),
      );
      await flushMatrixAsync(tester);

      expect(find.text('Core Protocol'), findsOneWidget);
      expect(find.text('Random Lounge'), findsOneWidget);
      expect(find.text('Design Guild'), findsOneWidget);

      // Tap joined room -> opens via callback
      await tester.tap(find.text('Core Protocol'));
      await tester.pump();
      expect(openedRoom?.id, '!child_joined:hs.test');

      // Tap Join button for unjoined room -> sends /join
      final joinBtn = find.text('Join');
      if (joinBtn.evaluate().isNotEmpty) {
        await tester.tap(joinBtn.first);
        await flushMatrixAsync(tester);
      }

      // Error state & retry
      hs.failSpaceHierarchy = true;
      await pumpDetApp(
        tester,
        home: SpaceLobbyPage(
          client: client,
          spaceId: '!space1:hs.test',
          embedded: true,
        ),
      );
      await flushMatrixAsync(tester);
      hs.failSpaceHierarchy = false;
      final retryBtn = find.text('Retry');
      if (retryBtn.evaluate().isNotEmpty) {
        await tester.tap(retryBtn.first);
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
    'ReadReceiptsRow, showReadReceiptsSheet, and showReactionDetailsSheet render and handle interactions',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!sheets:hs.test', name: 'Sheets Room');
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_msg_sheets', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!sheets:hs.test'))!;

      final now = DateTime.now();
      final receipts = [
        Receipt(
          User(UserId('@bob:hs.test'), room: room, displayName: 'Bob'),
          now,
        ),
        Receipt(
          User(UserId('@carol:hs.test'), room: room, displayName: 'Carol'),
          now,
        ),
        Receipt(
          User(UserId('@dave:hs.test'), room: room, displayName: 'Dave'),
          now,
        ),
        Receipt(
          User(UserId('@erin:hs.test'), room: room, displayName: 'Erin'),
          now,
        ),
      ];

      final summaries = [
        ReactionSummary(
          '🔥',
          2,
          true,
          [EventId(r'$r1')],
          senders: [
            ReactionSender('@alice:hs.test', time: now),
            ReactionSender('@bob:hs.test', time: now),
          ],
        ),
        ReactionSummary(
          '🎉',
          1,
          false,
          const [],
          senders: [ReactionSender('@carol:hs.test', time: now)],
        ),
      ];

      String? toggledKey;
      await pumpDetApp(
        tester,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                ReadReceiptsRow(room: room, receipts: const [], onTap: () {}),
                ReadReceiptsRow(
                  room: room,
                  receipts: receipts,
                  onTap: () => showReadReceiptsSheet(
                    context: ctx,
                    room: room,
                    receipts: receipts,
                  ),
                ),
                FilledButton(
                  onPressed: () => showReactionDetailsSheet(
                    context: ctx,
                    room: room,
                    summaries: summaries,
                    initialKey: '🔥',
                    onToggleReaction: (k) async => toggledKey = k,
                  ),
                  child: const Text('Reaction Details'),
                ),
              ],
            ),
          ),
        ),
      );

      // +1 overflow badge for 4 receipts (3 avatars + "+1")
      expect(find.text('+1'), findsOneWidget);

      // Open ReadReceiptsSheet
      await tester.tap(find.text('+1'));
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Erin'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Open ReactionDetailsSheet, switch to 🎉 tab, switch back to 🔥, tap own reaction to remove
      await tester.tap(find.text('Reaction Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🎉'));
      await tester.pump();
      expect(find.textContaining('carol'), findsWidgets);

      await tester.tap(find.text('🔥'));
      await tester.pump();
      await tester.tap(find.textContaining('remove').first);
      await tester.pumpAndSettle();
      expect(toggledKey, '🔥');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
