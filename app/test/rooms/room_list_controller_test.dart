import 'package:det/features/rooms/room_list_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('RoomListController (standalone business logic)', () {
    test('filters by query (name, roomId), RoomListFilter chips, partitions sections, and sorts invites first', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!fav:hs.test', name: 'Alpha Fav');
      hs.seedRoom(
        roomId: '!low:hs.test',
        name: 'Quiet Room',
        notificationCount: 3,
      );
      hs.seedRoom(
        roomId: '!dm:hs.test',
        name: 'Bob DM',
        isDm: true,
        notificationCount: 2,
      );
      hs.seedRoom(roomId: '!grp:hs.test', name: 'General Chat');

      final client = await createTestClient(
        name: 'rl_ctrl_basic',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      // Apply favourite & low-priority tags plus an invited room via SyncUpdate
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'ctrl_batch_1',
          accountData: [
            BasicEvent(
              type: 'm.direct',
              content: {
                '@bob:hs.test': ['!dm:hs.test'],
              },
            ),
          ],
          rooms: RoomsUpdate(
            join: {
              RoomId('!fav:hs.test'): JoinedRoomUpdate(
                accountData: [
                  BasicEvent(
                    type: 'm.tag',
                    content: {
                      'tags': {'m.favourite': <String, Object?>{}},
                    },
                  ),
                ],
              ),
              RoomId('!low:hs.test'): JoinedRoomUpdate(
                accountData: [
                  BasicEvent(
                    type: 'm.tag',
                    content: {
                      'tags': {'m.lowpriority': <String, Object?>{}},
                    },
                  ),
                ],
              ),
            },
            invite: {
              RoomId('!inv:hs.test'): InvitedRoomUpdate(
                inviteState: [
                  StrippedStateEvent(
                    type: EventTypes.RoomName,
                    stateKey: '',
                    senderId: UserId('@bob:hs.test'),
                    content: {'name': 'Invited Room'},
                  ),
                ],
              ),
            },
          ),
        ),
      );

      final controller = RoomListController(client);
      addTearDown(controller.dispose);
      var notifications = 0;
      controller.addListener(() => notifications++);

      // Default view: invites pinned first, spaces excluded.
      final all = controller.visibleRooms();
      expect(all, hasLength(5));
      expect(all.first.id, '!inv:hs.test');
      expect(controller.unreadRoomCount(), 3); // !low (3), !dm (2), !inv

      // Section partitioning
      final sections = controller.partitionRooms(all);
      expect(sections.favorites.map((r) => r.id), ['!fav:hs.test']);
      expect(sections.directMessages.map((r) => r.id), ['!dm:hs.test']);
      expect(sections.lowPriority.map((r) => r.id), ['!low:hs.test']);
      expect(sections.lowPriorityUnreadCount, 3);
      expect(
        sections.groupRooms.map((r) => r.id),
        containsAll(['!inv:hs.test', '!grp:hs.test']),
      );

      // Filter toggles
      controller.toggleFilter(RoomListFilter.favorites);
      expect(controller.visibleRooms().map((r) => r.id), ['!fav:hs.test']);
      controller.toggleFilter(RoomListFilter.favorites); // toggle off
      expect(controller.filter, isNull);

      controller.setFilter(RoomListFilter.people);
      expect(controller.visibleRooms().map((r) => r.id), ['!dm:hs.test']);

      controller.setFilter(RoomListFilter.rooms);
      expect(
        controller.visibleRooms().any((r) => r.id == '!dm:hs.test'),
        isFalse,
      );

      controller.setFilter(RoomListFilter.unread);
      expect(
        controller.visibleRooms().map((r) => r.id),
        containsAll(['!inv:hs.test', '!dm:hs.test', '!low:hs.test']),
      );

      // Query matches room name and room ID
      controller.setFilter(null);
      controller.setQuery('general');
      expect(controller.visibleRooms().map((r) => r.id), ['!grp:hs.test']);
      controller.setQuery('!fav:hs.test');
      expect(controller.visibleRooms().map((r) => r.id), ['!fav:hs.test']);

      // Back-step modifier stack: query -> filter -> space
      controller.setFilter(RoomListFilter.favorites);
      expect(controller.hasActiveViewModifiers, isTrue);
      expect(controller.popActiveModifier(), isTrue);
      expect(controller.query, isEmpty);
      expect(controller.filter, RoomListFilter.favorites);
      expect(controller.popActiveModifier(), isTrue);
      expect(controller.filter, isNull);
      expect(controller.popActiveModifier(), isFalse);

      // Low priority toggle
      expect(controller.lowPriorityExpanded, isFalse);
      controller.toggleLowPriorityExpanded();
      expect(controller.lowPriorityExpanded, isTrue);
      expect(notifications, greaterThan(0));
    });

    test('handles nested Spaces, cyclic Space graphs safely, unjoined children, and Space unread badges', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!space_root:hs.test',
        name: 'Root Space',
        isSpace: true,
        spaceChildren: ['!space_sub:hs.test', '!unjoined_child:hs.test'],
      );
      hs.seedRoom(
        roomId: '!space_sub:hs.test',
        name: 'Sub Space',
        isSpace: true,
        // Intentional cycle back to !space_root:hs.test!
        spaceChildren: ['!space_root:hs.test', '!leaf:hs.test'],
      );
      hs.seedRoom(
        roomId: '!leaf:hs.test',
        name: 'Leaf Room',
        notificationCount: 1,
      );
      hs.seedRoom(
        roomId: '!outside:hs.test',
        name: 'Outside Room',
        notificationCount: 5,
      );

      final client = await createTestClient(
        name: 'rl_ctrl_spaces',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final controller = RoomListController(client);
      addTearDown(controller.dispose);

      // Spaces sorted alphabetically
      expect(controller.spaces.map((s) => s.id).toList(), [
        '!space_root:hs.test',
        '!space_sub:hs.test',
      ]);

      final rootSpace = client.getRoomById(RoomId('!space_root:hs.test'))!;
      final leafRoom = client.getRoomById(RoomId('!leaf:hs.test'))!;
      final outsideRoom = client.getRoomById(RoomId('!outside:hs.test'))!;

      // Recursive membership terminates cleanly despite cyclic Space edges
      expect(controller.roomInSpace(leafRoom, rootSpace.id), isTrue);
      expect(controller.roomInSpace(outsideRoom, rootSpace.id), isFalse);
      expect(controller.spaceHasUnread(rootSpace), isTrue);
      expect(controller.unreadRoomCount(rootSpace), 1);

      // Selecting root space scopes visibleRooms & exposes unjoined children
      controller.selectSpace(rootSpace.id);
      expect(controller.selectedSpace?.id, rootSpace.id);
      expect(controller.visibleRooms().map((r) => r.id), ['!leaf:hs.test']);
      expect(controller.unjoinedChildren().map((c) => c.roomId).toList(), [
        '!unjoined_child:hs.test',
      ]);

      // popActiveModifier clears space selection
      expect(controller.popActiveModifier(), isTrue);
      expect(controller.selectedSpaceId, isNull);
    });
  });
}
