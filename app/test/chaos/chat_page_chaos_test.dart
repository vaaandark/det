import 'dart:math' as math;

import 'package:det/core/settings.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:flutter/rendering.dart' show RenderIgnorePointer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void _expectNoStrandedScrollIgnore(WidgetTester tester, String tag) {
  for (final element in find.byType(Scrollable).evaluate()) {
    final state = (element as StatefulElement).state as ScrollableState;
    if (state.position.isScrollingNotifier.value) continue;
    void visit(Element child) {
      final ro = child.renderObject;
      if (ro is RenderIgnorePointer && child.widget is IgnorePointer) {
        expect(ro.ignoring, isFalse, reason: 'Stranded IgnorePointer in $tag');
        return;
      }
      if (child.widget is Viewport) return;
      child.visitChildren(visit);
    }

    element.visitChildren(visit);
  }
}

void main() {
  group('Chaos: ChatPage Hostile Events & Mobile Interaction Monkey', () {
    testWidgets(
      'ChatPage renders hostile/malformed Matrix events and survives rapid mobile monkey interactions without exceptions or overflows',
      (tester) async {
        const seed = 20261225;
        final rng = math.Random(seed);
        final hs = MockMatrixHomeserver();
        const rid = '!chat_chaos:hs.test';

        // Seed a gauntlet of hostile/malformed federated Matrix events.
        hs.seedRoom(
          roomId: rid,
          name: 'Chaos Timeline 🔥 Very Long Room Name That Could Overflow Narrow Mobile AppBar',
          messages: [
            // 1. Non-String formatted_body & spoiler + LaTeX + broken markdown
            {
              'type': 'm.room.message',
              'event_id': r'$c1',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000001000,
              'content': {
                'msgtype': 'm.text',
                'body':
                    '```dart\nunclosed **bold** ||spoiler|| \$\$\\frac{1}{0}\$\$ https://example.com/(a) '
                    '${'很长很长的中文消息' * 20}',
                'formatted_body': 99999,
              },
            },
            // 2. Empty body
            {
              'type': 'm.room.message',
              'event_id': r'$c2',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000002000,
              'content': {'msgtype': 'm.text', 'body': ''},
            },
            // 3. Image with hostile zero / negative dimensions
            {
              'type': 'm.room.message',
              'event_id': r'$c3',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000003000,
              'content': {
                'msgtype': 'm.image',
                'body': 'broken_dims.png',
                'url': 'mxc://hs.test/bad_img',
                'info': {'w': 0, 'h': -10, 'mimetype': 'image/png', 'size': -5},
              },
            },
            // 4. Video with non-numeric string dimensions
            {
              'type': 'm.room.message',
              'event_id': r'$c4',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000004000,
              'content': {
                'msgtype': 'm.video',
                'body': 'clip.mp4',
                'url': 'mxc://hs.test/clip',
                'info': {'w': '1280', 'h': '720'},
              },
            },
            // 5. Audio with malformed waveform
            {
              'type': 'm.room.message',
              'event_id': r'$c5',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000005000,
              'content': {
                'msgtype': 'm.audio',
                'body': 'voice.ogg',
                'url': 'mxc://hs.test/voice',
                'org.matrix.msc1767.audio': {
                  'duration': -1,
                  'waveform': ['not-an-int', null, -50, 999999],
                },
              },
            },
            // 6. Malformed poll start event (empty/non-map answers)
            {
              'type': 'org.matrix.msc3381.poll.start',
              'event_id': r'$c6',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000006000,
              'content': {
                'org.matrix.msc3381.poll.start': {
                  'question': {'body': 'Chaos poll?'},
                  'answers': [
                    'invalid_entry',
                    {'id': 'a1', 'org.matrix.msc1767.text': 'Yes'},
                    {'id': null, 'body': 123},
                  ],
                },
              },
            },
            // 7. Reply pointing to a non-existent event
            {
              'type': 'm.room.message',
              'event_id': r'$c7',
              'room_id': rid,
              'sender': '@alice:hs.test',
              'origin_server_ts': 1700000007000,
              'content': {
                'msgtype': 'm.text',
                'body': '> <@ghost:hs.test> missing\n\nReply to ghost',
                'm.relates_to': {
                  'm.in_reply_to': {'event_id': r'$does_not_exist'},
                },
              },
            },
            // 8. Malformed location event
            {
              'type': 'm.room.message',
              'event_id': r'$c8',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000008000,
              'content': {
                'msgtype': 'm.location',
                'body': 'Somewhere',
                'geo_uri': 'geo:not_a_number,NaN',
              },
            },
            // 9. Redacted message
            {
              'type': 'm.room.message',
              'event_id': r'$c9',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000009000,
              'content': <String, Object?>{},
              'unsigned': {
                'redacted_because': {
                  'type': 'm.room.redaction',
                  'sender': '@bob:hs.test',
                },
              },
            },
            // 10. Jumbo emoji + ZWJ sequence
            {
              'type': 'm.room.message',
              'event_id': r'$c10',
              'room_id': rid,
              'sender': '@alice:hs.test',
              'origin_server_ts': 1700000010000,
              'content': {'msgtype': 'm.text', 'body': '👨‍👩‍👧‍👦🔥🎉'},
            },
          ],
        );

        final client = (await tester.runAsync(() async {
          hs.roomState.putIfAbsent(rid, () => []).add({
            'type': 'im.vector.modular.widgets',
            'state_key': 'bad_jitsi',
            'event_id': r'$bad_jitsi_state',
            'origin_server_ts': 1700000000000,
            'sender': '@bob:hs.test',
            'content': {
              'type': 123,
              'url': false,
              'name': ['not-a-string'],
              'data': {'domain': 42, 'conferenceId': true},
            },
          });
          SharedPreferences.setMockInitialValues({});
          return createTestClient(name: 'det_chat_chaos', homeserver: hs);
        }))!;
        final settings = (await tester.runAsync(AppSettings.load))!;
        final room = client.getRoomById(RoomId(rid))!;

        // Use a tight 320x568 viewport first to flush out any overflow bugs.
        await pumpDetApp(
          tester,
          settings: settings,
          surfaceSize: const Size(320, 568),
          home: ChatPage(room: room),
        );
        await flushMatrixAsync(tester);
        expect(tester.takeException(), isNull);

        const composerInputs = <String>[
          '@a',
          ':smi',
          '/shrug chaos',
          '/me dances',
          'plain message 🔥',
          '',
        ];

        // Monkey sequence: scroll, fling, compose, toggle emoji, resize.
        for (var step = 0; step < 18; step++) {
          switch (rng.nextInt(5)) {
            case 0:
              final lists = find.byType(ListView);
              if (lists.evaluate().isNotEmpty) {
                await tester.fling(
                  lists.first,
                  Offset(0, rng.nextBool() ? 220 : -220),
                  800,
                );
                for (var p = 0; p < 6; p++) {
                  await tester.pump(const Duration(milliseconds: 120));
                }
              }
            case 1:
              final fields = find.byType(TextField);
              if (fields.evaluate().isNotEmpty) {
                await tester.enterText(
                  fields.last,
                  composerInputs[rng.nextInt(composerInputs.length)],
                );
                await tester.pump(const Duration(milliseconds: 80));
              }
            case 2:
              final emojiBtn = find.byIcon(Icons.emoji_emotions_outlined);
              if (emojiBtn.evaluate().isNotEmpty) {
                await tester.tap(emojiBtn.first);
                await tester.pump(const Duration(milliseconds: 160));
              }
            case 3:
              tester.view.physicalSize = rng.nextBool()
                  ? const Size(320, 568)
                  : kMobileViewport;
              await tester.pump(const Duration(milliseconds: 160));
            case 4:
              // Submit message if text present
              final fields = find.byType(TextField);
              if (fields.evaluate().isNotEmpty) {
                await tester.enterText(fields.last, 'Chaos send #$step');
                await tester.pump(const Duration(milliseconds: 50));
                final sendIcon = find.byIcon(Icons.arrow_upward_rounded);
                if (sendIcon.evaluate().isNotEmpty) {
                  await tester.tap(sendIcon.first);
                  await flushMatrixAsync(tester, rounds: 2);
                }
              }
          }
          expect(
            tester.takeException(),
            isNull,
            reason: 'seed=$seed chat chaos step=$step',
          );
          _expectNoStrandedScrollIgnore(tester, 'chat step=$step');
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 6));
        await clearTestToasts(tester);
        await tester.runAsync(() => disposeTestClient(client));
      },
    );
  });
}
