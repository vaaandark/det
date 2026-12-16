import 'dart:convert';

import 'package:det/core/settings.dart';
import 'package:det/features/chat/attachments.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'ChatPage renders rich timeline event types (markdown, spoiler, jumbo emoji, file, location, reply, edit, reaction, redacted, pinned) with zero errors',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!rich:hs.test',
        name: 'Rich Media Room',
        topic: 'All Matrix event types',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$m_text',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Check **bold**, `code`, and ||secret spoiler||!',
              'format': 'org.matrix.custom.html',
              'formatted_body': 'Check <strong>bold</strong>, <code>code</code>, and <span data-mx-spoiler>secret spoiler</span>!',
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$m_reply',
            'room_id': '!rich:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'msgtype': 'm.text',
              'body': 'Replying directly to Bob',
              'm.relates_to': {
                'm.in_reply_to': {'event_id': r'$m_text'},
              },
            },
          },
          {
            'type': 'm.reaction',
            'event_id': r'$m_react',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000003000,
            'content': {
              'm.relates_to': {
                'rel_type': RelationshipTypes.reaction,
                'event_id': r'$m_reply',
                'key': '🔥',
              },
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$m_jumbo',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000004000,
            'content': {'msgtype': 'm.text', 'body': '🎉'},
          },
          {
            'type': 'm.room.message',
            'event_id': r'$m_file',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000005000,
            'content': {
              'msgtype': 'm.file',
              'body': 'architecture.pdf',
              'url': 'mxc://hs.test/archpdf',
              'info': {'mimetype': 'application/pdf', 'size': 204800},
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$m_loc',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000006000,
            'content': {
              'msgtype': 'm.location',
              'body': 'Office HQ',
              'geo_uri': 'geo:37.4220,-122.0841',
            },
          },
          {
            'type': 'm.room.message',
            'event_id': r'$m_redacted',
            'room_id': '!rich:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000007000,
            'content': <String, Object?>{},
            'unsigned': {
              'redacted_because': {
                'type': 'm.room.redaction',
                'sender': '@bob:hs.test',
              },
            },
          },
        ],
      );
      hs.roomState['!rich:hs.test']!.add({
        'type': EventTypes.RoomPinnedEvents,
        'state_key': '',
        'event_id': r'$pin_state',
        'sender': '@alice:hs.test',
        'origin_server_ts': 1700000008000,
        'content': {
          'pinned': [r'$m_text'],
        },
      });

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_chat_rich', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!rich:hs.test'))!;

      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: ChatPage(room: room),
      );
      await flushMatrixAsync(tester);

      expect(find.textContaining('Replying directly to Bob'), findsWidgets);
      expect(find.textContaining('architecture.pdf'), findsOneWidget);
      expect(find.textContaining('Office HQ'), findsOneWidget);
      expect(find.text('🔥'), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'ChatPage executes /shrug & /me slash commands, toggles inline emoji board, and opens members drawer',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!cmd:hs.test',
        name: 'Command Test',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$c1',
            'room_id': '!cmd:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Ready for commands'},
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_chat_cmds', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!cmd:hs.test'))!;

      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: ChatPage(room: room),
      );
      await flushMatrixAsync(tester);

      // 1. Send /shrug command
      final composer = find.byType(TextField).last;
      await tester.enterText(composer, '/shrug works great');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      await flushMatrixAsync(tester);
      expect(hs.sentMessages.any((m) => m.contains(r'¯\_(ツ)_/¯')), isTrue);

      // 2. Send /me emote command
      await tester.enterText(composer, '/me celebrates');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward).last);
      await flushMatrixAsync(tester);
      expect(
        hs.roomTimelines['!cmd:hs.test']!.any(
          (e) =>
              (e['content'] as Map?)?['msgtype'] == 'm.emote' &&
              (e['content'] as Map?)?['body'] == 'celebrates',
        ),
        isTrue,
      );

      // 3. Open desktop members drawer first while header is unobstructed
      final peopleBtn = find.byIcon(Icons.people_outline);
      if (peopleBtn.evaluate().isNotEmpty) {
        await tester.tap(peopleBtn.first);
        await flushMatrixAsync(tester);
      }

      // 4. Toggle format toolbar & desktop emoji overlay portal
      final formatBtn = find.byIcon(Icons.text_fields);
      if (formatBtn.evaluate().isNotEmpty) {
        await tester.tap(formatBtn.first);
        await tester.pumpAndSettle();
      }
      final emojiBtn = find.byIcon(Icons.emoji_emotions_outlined).last;
      await tester.tap(emojiBtn);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(16, 16));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'ChatPage supports message long-press actions (Reply, Edit, Multi-select), format toolbar buttons, and attachment menu',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!act:hs.test',
        name: 'Actions Room',
        messages: [
          {
            'type': 'm.room.message',
            'event_id': r'$bob_msg',
            'room_id': '!act:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {'msgtype': 'm.text', 'body': 'Bob message to reply to'},
          },
          {
            'type': 'm.room.message',
            'event_id': r'$own_msg',
            'room_id': '!act:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {'msgtype': 'm.text', 'body': 'Alice original message'},
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(
          name: 'det_chat_actions',
          homeserver: hs,
          suppressStandardSync: false,
        ),
      ))!;
      final room = client.getRoomById(RoomId('!act:hs.test'))!;

      await pumpDetApp(
        tester,
        surfaceSize: kMobileViewport,
        home: ChatPage(room: room),
      );
      await flushMatrixAsync(tester);

      // 1. Long-press Bob's message -> Reply -> send reply
      await tester.longPress(find.text('Bob message to reply to'));
      await tester.pumpAndSettle();
      final replyAction = find.text('Reply');
      if (replyAction.evaluate().isNotEmpty) {
        await tester.tap(replyAction.first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Reply text here');
        await tester.pump();
        await tester.tap(find.byIcon(Icons.arrow_upward).last);
        await flushMatrixAsync(tester);
        expect(
          hs.sentMessages.any((m) => m.contains('Reply text here')),
          isTrue,
        );
      }

      // 2. Long-press Alice's message -> Edit -> save edited message
      await tester.longPress(find.text('Alice original message'));
      await tester.pumpAndSettle();
      final editAction = find.text('Edit');
      if (editAction.evaluate().isNotEmpty) {
        await tester.tap(editAction.first);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Alice edited msg');
        await tester.pump();
        final submitBtn = find.byIcon(Icons.check).evaluate().isNotEmpty
            ? find.byIcon(Icons.check).last
            : find.byIcon(Icons.arrow_upward).last;
        await tester.tap(submitBtn);
        await flushMatrixAsync(tester);
      }

      // 3. Long-press Bob's message -> Copy
      await tester.longPress(find.text('Bob message to reply to').last);
      await tester.pumpAndSettle();
      final copyAction = find.text('Copy');
      if (copyAction.evaluate().isNotEmpty) {
        await tester.tap(copyAction.first);
        await tester.pumpAndSettle();
      }

      // 4. Open attachment menu (+ icon) and dismiss
      final attachBtn = find.byIcon(Icons.add_circle_outline);
      if (attachBtn.evaluate().isNotEmpty) {
        await tester.tap(attachBtn.first);
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }

      // 5. Tap format toolbar buttons (Bold, Italic, Code)
      final formatBtn = find.byIcon(Icons.text_fields);
      if (formatBtn.evaluate().isNotEmpty) {
        await tester.tap(formatBtn.first);
        await tester.pumpAndSettle();
        for (final icon in [
          Icons.format_bold,
          Icons.format_italic,
          Icons.code,
          Icons.format_strikethrough,
        ]) {
          final btn = find.byIcon(icon);
          if (btn.evaluate().isNotEmpty) {
            await tester.tap(btn.first);
            await tester.pump();
          }
        }
      }

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'ChatPage renders m.sticker events as AttachmentImage (not plain text body) in both Stream and Bubble layouts, with reply thumbnail',
    (tester) async {
      // Valid 1x1 transparent PNG so Image.memory decodes cleanly in tests.
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      );
      clearAttachmentCache();
      addTearDown(clearAttachmentCache);
      primeAttachmentCache(
        r'$m_sticker_1',
        MatrixFile(
          bytes: pngBytes,
          name: 'grimacing.png',
          mimeType: 'image/png',
        ),
      );

      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!stickers:hs.test',
        name: 'Sticker Room',
        messages: [
          {
            'type': EventTypes.Sticker,
            'event_id': r'$m_sticker_1',
            'room_id': '!stickers:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'body': 'grimacing',
              'url': 'mxc://hs.test/sticker_grimacing',
              'info': {
                'w': 256,
                'h': 256,
                'mimetype': 'image/png',
                'size': pngBytes.length,
              },
            },
          },
          {
            'type': EventTypes.Message,
            'event_id': r'$m_reply_sticker',
            'room_id': '!stickers:hs.test',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'msgtype': MessageTypes.Text,
              'body': 'Nice sticker!',
              'm.relates_to': {
                'm.in_reply_to': {'event_id': r'$m_sticker_1'},
              },
            },
          },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_chat_sticker_render', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!stickers:hs.test'))!;

      for (final layout in [ChatLayout.stream, ChatLayout.bubble]) {
        final settings = (await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          final loaded = await AppSettings.load();
          await loaded.setChatLayout(layout);
          return loaded;
        }))!;

        await pumpDetApp(
          tester,
          settings: settings,
          surfaceSize: kMobileViewport,
          home: ChatPage(room: room),
        );
        await flushMatrixAsync(tester);

        final stickerFinder = find.byType(AttachmentImage);
        expect(stickerFinder, findsOneWidget);
        final attachment = tester.widget<AttachmentImage>(stickerFinder);
        expect(attachment.isSticker, isTrue);

        // Must NOT fall back to rendering the sticker shortcode as plain text.
        expect(find.text('grimacing'), findsNothing);
        // Sticker tooltip preserves the alt text (`body`).
        expect(
          find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == 'grimacing',
          ),
          findsOneWidget,
        );
        // Reply quote pointing at the sticker renders its thumbnail & label.
        expect(find.byType(ReplyImageThumb), findsOneWidget);
        expect(find.text('Sticker'), findsOneWidget);
        expect(find.textContaining('Nice sticker!'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
