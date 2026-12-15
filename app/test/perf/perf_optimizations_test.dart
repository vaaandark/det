import 'dart:io';

import 'package:det/core/database/database_io.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_list_controller.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('Multi-platform performance optimizations correctness', () {
    test('configureDetDatabasePragmas enables WAL, NORMAL sync, cache & busy_timeout', () async {
      sqfliteFfiInit();
      final tmpDir = await Directory.systemTemp.createTemp('det_wal_test_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });
      final dbPath = p.join(tmpDir.path, 'perf.sqlite');
      final db = await databaseFactoryFfiNoIsolate.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      try {
        await configureDetDatabasePragmas(db);
        final modeRows = await db.rawQuery('PRAGMA journal_mode');
        final syncRows = await db.rawQuery('PRAGMA synchronous');
        final busyRows = await db.rawQuery('PRAGMA busy_timeout');
        expect(modeRows.first.values.first.toString().toLowerCase(), 'wal');
        // SQLite NORMAL synchronous mode == 1
        expect(syncRows.first.values.first, 1);
        expect(busyRows.first.values.first, 5000);
      } finally {
        await db.close();
      }
    });

    test(
      'TimelineReactionIndex matches unindexed summarizeReactions identically',
      () async {
        final hs = MockMatrixHomeserver();
        hs.seedRoom(roomId: '!rx:hs.test', name: 'Rx');
        final client = await createTestClient(
          name: 'det_rx_index_test',
          homeserver: hs,
        );
        addTearDown(() => disposeTestClient(client));
        final room = client.getRoomById(RoomId('!rx:hs.test'))!;
        final timeline = await room.getTimeline();
        final msg0 = Event.fromJson({
          'type': 'm.room.message',
          'event_id': r'$m0',
          'room_id': '!rx:hs.test',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000000000,
          'content': {'msgtype': 'm.text', 'body': 'hello'},
        }, room);
        final msg1 = Event.fromJson({
          'type': 'm.room.message',
          'event_id': r'$m1',
          'room_id': '!rx:hs.test',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000001000,
          'content': {'msgtype': 'm.text', 'body': 'no reactions here'},
        }, room);
        timeline.events.addAll([
          msg1,
          msg0,
          Event.fromJson({
            'type': 'm.reaction',
            'event_id': r'$r1',
            'room_id': '!rx:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'm.relates_to': {
                'rel_type': RelationshipTypes.reaction,
                'event_id': r'$m0',
                'key': '👍',
              },
            },
          }, room),
          Event.fromJson({
            'type': 'm.reaction',
            'event_id': r'$r2',
            'room_id': '!rx:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000003000,
            'content': {
              'm.relates_to': {
                'rel_type': RelationshipTypes.reaction,
                'event_id': r'$m0',
                'key': '🔥',
              },
            },
          }, room),
          Event.fromJson({
            'type': 'm.room.redaction',
            'event_id': r'$red1',
            'room_id': '!rx:hs.test',
            'sender': '@bob:hs.test',
            'redacts': r'$r2',
            'origin_server_ts': 1700000004000,
            'content': <String, dynamic>{},
          }, room),
        ]);

        final index = TimelineReactionIndex.fromTimeline(timeline);
        final indexed0 = summarizeReactions(
          targetEvent: msg0,
          timeline: timeline,
          myUserId: '@alice:hs.test',
          reactionIndex: index,
        );
        final unindexed0 = summarizeReactions(
          targetEvent: msg0,
          timeline: timeline,
          myUserId: '@alice:hs.test',
        );
        expect(indexed0.length, 1);
        expect(indexed0.first.key, '👍');
        expect(indexed0.first.mine, isTrue);
        expect(unindexed0.length, 1);
        expect(unindexed0.first.key, indexed0.first.key);

        final indexed1 = summarizeReactions(
          targetEvent: msg1,
          timeline: timeline,
          myUserId: '@alice:hs.test',
          reactionIndex: index,
        );
        expect(indexed1, isEmpty);
      },
    );

    test('RoomListController.spaceMemberIds handles nested & cyclic Spaces in O(E)', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!s1:hs.test',
        name: 'S1',
        isSpace: true,
        spaceChildren: const ['!s2:hs.test', '!r1:hs.test'],
      );
      hs.seedRoom(
        roomId: '!s2:hs.test',
        name: 'S2',
        isSpace: true,
        spaceChildren: const ['!s1:hs.test', '!r2:hs.test'],
      );
      hs.seedRoom(roomId: '!r1:hs.test', name: 'R1');
      hs.seedRoom(roomId: '!r2:hs.test', name: 'R2', notificationCount: 3);
      hs.seedRoom(roomId: '!r3:hs.test', name: 'R3');

      final client = await createTestClient(
        name: 'det_space_members_test',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));
      final ctrl = RoomListController(client);
      addTearDown(ctrl.dispose);

      expect(ctrl.spaceMemberIds('!s1:hs.test'), {
        '!r1:hs.test',
        '!r2:hs.test',
      });
      expect(
        ctrl.spaceHasUnread(client.getRoomById(RoomId('!s1:hs.test'))!),
        isTrue,
      );
      ctrl.selectSpace('!s1:hs.test');
      expect(ctrl.visibleRooms().map((r) => r.id).toSet(), {
        '!r1:hs.test',
        '!r2:hs.test',
      });
    });

    testWidgets(
      'MarkdownText plain-text fast path preserves rich markdown parity',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  MarkdownText(text: 'Hello plain world without markup'),
                  MarkdownText(text: '你好，这是一条普通的中文聊天消息'),
                  MarkdownText(
                    text: '**bold** and `code` and https://matrix.org',
                  ),
                  MarkdownText(text: '- bullet item\n> quote line'),
                  MarkdownText(text: '1. ordered item'),
                ],
              ),
            ),
          ),
        );
        expect(find.text('Hello plain world without markup'), findsOneWidget);
        expect(find.text('你好，这是一条普通的中文聊天消息'), findsOneWidget);
        expect(find.textContaining('bold', findRichText: true), findsOneWidget);
        expect(
          find.textContaining('bullet item', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('ordered item', findRichText: true),
          findsOneWidget,
        );
      },
    );
  });
}
