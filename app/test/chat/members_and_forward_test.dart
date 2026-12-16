import 'dart:typed_data';

import 'package:det/features/chat/clipboard_attachments_bar.dart';
import 'package:det/features/chat/clipboard_paste.dart';
import 'package:det/features/chat/forward_sheet.dart';
import 'package:det/features/chat/members_drawer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'MembersDrawer groups members by power level, filters by search, and invokes onClose',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!members:hs.test',
        name: 'Core Team',
        powerLevels: {
          'users': {
            '@alice:hs.test': 100,
            '@bob:hs.test': 50,
            '@carol:hs.test': 0,
          },
          'users_default': 0,
        },
      );
      hs.roomState['!members:hs.test']!.addAll([
        {
          'type': 'm.room.member',
          'state_key': '@bob:hs.test',
          'event_id': r'$mem_bob',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000010000,
          'content': {'membership': 'join', 'displayname': 'Bob Mod'},
        },
        {
          'type': 'm.room.member',
          'state_key': '@carol:hs.test',
          'event_id': r'$mem_carol',
          'sender': '@carol:hs.test',
          'origin_server_ts': 1700000011000,
          'content': {'membership': 'join', 'displayname': 'Carol Guest'},
        },
      ]);

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_members_drawer', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!members:hs.test'))!;
      var closed = false;

      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: MembersDrawer(room: room, onClose: () => closed = true),
          ),
        ),
      );
      await flushMatrixAsync(tester);

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Bob Mod'), findsOneWidget);
      expect(find.text('Carol Guest'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Bob');
      await tester.pumpAndSettle();
      expect(find.text('Bob Mod'), findsOneWidget);
      expect(find.text('Carol Guest'), findsNothing);

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);

      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'forwardEventToRoom & showForwardMessageSheet forward message to chosen destination room',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!src:hs.test',
        name: 'Source Room',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$fwd_src_1',
            'room_id': '!src:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Important release notes'},
          },
        ],
      );
      hs.seedRoom(roomId: '!dst:hs.test', name: 'Announcements');

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_forward_sheet', homeserver: hs),
      ))!;
      final srcRoom = client.getRoomById(RoomId('!src:hs.test'))!;
      final timeline = (await tester.runAsync(() => srcRoom.getTimeline()))!;
      final event = timeline.events.firstWhere(
        (e) => e.eventId == r'$fwd_src_1',
      );

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showForwardMessageSheet(
                context: context,
                client: client,
                event: event,
              ),
              child: const Text('Forward'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Forward'));
      await tester.pumpAndSettle();

      expect(find.text('Announcements'), findsOneWidget);
      await tester.tap(find.text('Announcements'));
      await flushMatrixAsync(tester);

      expect(hs.sentMessages, contains('Important release notes'));
      await clearTestToasts(tester);
      expect(tester.takeException(), isNull);

      timeline.cancelSubscriptions();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'forwardEventToRoom preserves m.sticker event type, url, and info instead of sending plain text',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!sticker_src:hs.test',
        name: 'Sticker Source',
        messages: [
          {
            'type': EventTypes.Sticker,
            'event_id': r'$fwd_sticker_1',
            'room_id': '!sticker_src:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'body': 'grimacing',
              'url': 'mxc://hs.test/sticker_grimacing',
              'info': {'w': 256, 'h': 256, 'mimetype': 'image/webp'},
            },
          },
        ],
      );
      hs.seedRoom(roomId: '!sticker_dst:hs.test', name: 'Sticker Dest');

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_forward_sticker', homeserver: hs),
      ))!;
      final srcRoom = client.getRoomById(RoomId('!sticker_src:hs.test'))!;
      final dstRoom = client.getRoomById(RoomId('!sticker_dst:hs.test'))!;
      final timeline = (await tester.runAsync(() => srcRoom.getTimeline()))!;
      final stickerEvent = timeline.events.firstWhere(
        (e) => e.eventId == r'$fwd_sticker_1',
      );

      await tester.runAsync(() => forwardEventToRoom(stickerEvent, dstRoom));

      final forwarded = hs.roomTimelines['!sticker_dst:hs.test']!.where(
        (e) => e['type'] == EventTypes.Sticker,
      );
      expect(forwarded, hasLength(1));
      final content = forwarded.single['content'] as Map;
      expect(content['url'], 'mxc://hs.test/sticker_grimacing');
      expect(content['body'], 'grimacing');
      expect((content['info'] as Map)['mimetype'], 'image/webp');
      expect(
        hs.roomTimelines['!sticker_dst:hs.test']!.where(
          (e) => e['type'] == EventTypes.Message,
        ),
        isEmpty,
      );

      timeline.cancelSubscriptions();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'PendingAttachmentsBar renders staged items and wires single remove & clear-all callbacks',
    (tester) async {
      final removed = <int>[];
      var cleared = false;
      final items = [
        PastedAttachment(
          bytes: Uint8List.fromList([1, 2, 3, 4]),
          name: 'report.pdf',
          mimeType: 'application/pdf',
        ),
        PastedAttachment(
          bytes: Uint8List.fromList([5, 6, 7, 8]),
          name: 'notes.txt',
          mimeType: 'text/plain',
        ),
      ];

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: Scaffold(
          body: Column(
            children: [
              PendingAttachmentsBar(
                attachments: const [],
                onRemove: (_) {},
                onClearAll: () {},
              ),
              PendingAttachmentsBar(
                attachments: items,
                onRemove: removed.add,
                onClearAll: () => cleared = true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('report.pdf'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);

      final closeIcons = find.byIcon(Icons.close);
      // First close icon is header clear-all; next two are per-chip remove icons.
      expect(closeIcons, findsNWidgets(3));
      await tester.tap(closeIcons.at(1));
      await tester.pump();
      expect(removed, [0]);

      await tester.tap(closeIcons.at(0));
      await tester.pump();
      expect(cleared, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
