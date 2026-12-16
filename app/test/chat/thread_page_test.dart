import 'dart:convert';

import 'package:det/features/chat/attachments.dart';
import 'package:det/features/chat/thread_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'ThreadPage renders root event, replies, and sends an MSC3440 threaded reply',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!threads:hs.test',
        name: 'Engineering',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$root_1',
            'room_id': '!threads:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Thread root discussion topic',
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$reply_1',
            'room_id': '!threads:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'msgtype': 'm.text',
              'body': 'First reply in thread',
              'm.relates_to': {
                'rel_type': RelationshipTypes.thread,
                'event_id': r'$root_1',
                'is_falling_back': true,
                'm.in_reply_to': {'event_id': r'$root_1'},
              },
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_thread_page', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!threads:hs.test'))!;
      final timeline = (await tester.runAsync(() => room.getTimeline()))!;
      final root = timeline.events.firstWhere((e) => e.eventId == r'$root_1');

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: ThreadPage(room: room, root: root, timeline: timeline),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Thread root discussion topic'),
        findsOneWidget,
      );
      expect(find.textContaining('First reply in thread'), findsOneWidget);

      final input = find.byType(TextField);
      expect(input, findsOneWidget);
      await tester.enterText(input, 'Second thread reply!');
      await tester.pump();

      await tester.tap(find.byIcon(Icons.arrow_upward));
      await flushMatrixAsync(tester);

      final sent = hs.roomTimelines['!threads:hs.test']!.where((e) {
        final c = e['content'] as Map?;
        return c?['body'] == 'Second thread reply!';
      }).toList();
      expect(sent, hasLength(1));
      final relates = (sent.single['content'] as Map)['m.relates_to'] as Map?;
      expect(relates?['rel_type'], RelationshipTypes.thread);
      expect(relates?['event_id'], r'$root_1');
      expect(tester.takeException(), isNull);

      timeline.cancelSubscriptions();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'ThreadPage renders m.sticker root and reply events as AttachmentImage',
    (tester) async {
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      );
      clearAttachmentCache();
      addTearDown(clearAttachmentCache);
      primeAttachmentCache(
        r'$sticker_root',
        MatrixFile(
          bytes: pngBytes,
          name: 'root_sticker.png',
          mimeType: 'image/png',
        ),
      );
      primeAttachmentCache(
        r'$sticker_reply',
        MatrixFile(
          bytes: pngBytes,
          name: 'reply_sticker.png',
          mimeType: 'image/png',
        ),
      );

      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!sticker_thread:hs.test',
        name: 'Sticker Thread',
        messages: [
          {
            'type': EventTypes.Sticker,
            'event_id': r'$sticker_root',
            'room_id': '!sticker_thread:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'body': 'root_grimacing',
              'url': 'mxc://hs.test/root_sticker',
              'info': {'w': 128, 'h': 128, 'mimetype': 'image/png'},
            },
          },
          {
            'type': EventTypes.Sticker,
            'event_id': r'$sticker_reply',
            'room_id': '!sticker_thread:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'body': 'reply_wave',
              'url': 'mxc://hs.test/reply_sticker',
              'info': {'w': 128, 'h': 128, 'mimetype': 'image/png'},
              'm.relates_to': {
                'rel_type': RelationshipTypes.thread,
                'event_id': r'$sticker_root',
                'is_falling_back': true,
                'm.in_reply_to': {'event_id': r'$sticker_root'},
              },
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_thread_sticker', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!sticker_thread:hs.test'))!;
      final timeline = (await tester.runAsync(() => room.getTimeline()))!;
      final root = timeline.events.firstWhere(
        (e) => e.eventId == r'$sticker_root',
      );

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: ThreadPage(room: room, root: root, timeline: timeline),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AttachmentImage), findsNWidgets(2));
      expect(find.text('root_grimacing'), findsNothing);
      expect(find.text('reply_wave'), findsNothing);
      expect(tester.takeException(), isNull);

      timeline.cancelSubscriptions();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
