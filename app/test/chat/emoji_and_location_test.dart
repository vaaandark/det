import 'package:det/features/chat/emoji_data.dart';
import 'package:det/features/chat/emoji_picker.dart';
import 'package:det/features/chat/image_packs.dart';
import 'package:det/features/chat/live_location_service.dart';
import 'package:det/features/chat/location_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('RecentEmojis & grapheme deletion', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      RecentEmojis.instance.resetForTest();
    });

    tearDown(() {
      RecentEmojis.instance.resetForTest();
    });

    test(
      'mergeSyncedRecentEmojis prioritizes local recency then remote frequency',
      () {
        final merged = mergeSyncedRecentEmojis(
          local: ['🔥', '  ', '👍', '🔥'],
          remote: {'🎉': 5, '❤️': 10, '👍': 20, '🚀': 5},
          maxItems: 4,
        );
        expect(merged, ['🔥', '👍', '❤️', '🎉']);
      },
    );

    test('deleteLastGraphemeAtSelection handles ZWJ emojis, selections, and empty text', () {
      expect(deleteLastGraphemeAtSelection(TextEditingValue.empty).text, '');

      const family = 'Hi 👨‍👩‍👧‍👦';
      final deleted = deleteLastGraphemeAtSelection(
        const TextEditingValue(
          text: family,
          selection: TextSelection.collapsed(offset: family.length),
        ),
      );
      expect(deleted.text, 'Hi ');

      final rangeDeleted = deleteLastGraphemeAtSelection(
        const TextEditingValue(
          text: 'hello world',
          selection: TextSelection(baseOffset: 5, extentOffset: 11),
        ),
      );
      expect(rangeDeleted.text, 'hello');
      expect(rangeDeleted.selection.baseOffset, 5);
    });

    test(
      'RecentEmojis.record persists locally and syncs with attached client',
      () async {
        final hs = MockMatrixHomeserver();
        hs.globalAccountData['io.element.recent_emoji'] = {
          'recent_emoji': [
            ['🎉', 12],
            ['🚀', 4],
          ],
        };
        hs.seedRoom(roomId: '!re:hs.test', name: 'Recent');
        final client = await createTestClient(
          name: 'det_rec_emo',
          homeserver: hs,
        );

        RecentEmojis.instance.attachClient(client);
        await RecentEmojis.instance.syncFromClient();
        expect(RecentEmojis.instance.emojis, containsAllInOrder(['🎉', '🚀']));

        await RecentEmojis.instance.record('🔥');
        expect(RecentEmojis.instance.emojis.first, '🔥');

        RecentEmojis.instance.detachClient(client);
        await disposeTestClient(client);
      },
    );
  });

  testWidgets(
    'EmojiBoard supports category navigation, search, custom emotes, stickers, and backspace',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      RecentEmojis.instance.resetForTest();
      final hs = MockMatrixHomeserver();
      hs.globalAccountData['im.ponies.user_emotes'] = {
        'images': {
          'detwave': {
            'url': 'mxc://hs.test/wave',
            'body': 'Wave',
            'usage': ['emoticon', 'sticker'],
          },
        },
      };
      hs.seedRoom(roomId: '!eb:hs.test', name: 'Emoji Room');
      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_eb', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!eb:hs.test'))!;
      await tester.runAsync(() => EmojiCatalog.load());

      final inserted = <String>[];
      EmoteImage? sentSticker;
      var backspaces = 0;

      await pumpDetApp(
        tester,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: EmojiBoard(
              room: room,
              closeOnText: false,
              onText: inserted.add,
              onSticker: (s) async => sentSticker = s,
              onPacksChanged: (_) {},
              onDismiss: () {},
              onBackspace: () => backspaces++,
            ),
          ),
        ),
      );
      await flushMatrixAsync(tester);

      // Search for a smiley and clear
      await tester.enterText(find.byType(TextField), 'fire');
      await tester.pump();
      expect(find.text('🔥'), findsWidgets);
      await tester.tap(find.text('🔥').first);
      await tester.pump();
      expect(inserted, contains('🔥'));

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();

      // Switch to category tab (nature)
      await tester.tap(find.byIcon(Icons.park_outlined));
      await tester.pump();

      // Tap backspace button
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pump();
      expect(backspaces, 1);

      // Switch to Sticker tab and Custom tab
      final stickerIcon = find.byIcon(Icons.sticky_note_2_outlined);
      if (stickerIcon.evaluate().isNotEmpty) {
        await tester.tap(stickerIcon.first);
        await tester.pump();
      }
      final customIcon = find.byIcon(Icons.auto_awesome_outlined);
      if (customIcon.evaluate().isNotEmpty) {
        await tester.tap(customIcon.first);
        await tester.pump();
      }
      expect(sentSticker, isNull);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      RecentEmojis.instance.resetForTest();
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  group('LiveLocationController & LocationCard', () {
    tearDown(() {
      LiveLocationController.instance.resetForTest();
    });

    test('beacon builders, collapseLiveBeacons, and LiveLocationController start/stop lifecycle', () async {
      final info = buildBeaconInfoContent(
        timeoutMs: 900000,
        live: true,
        description: 'Commute',
        tsMs: 1700000000000,
      );
      expect(info['live'], isTrue);
      expect(info['description'], 'Commute');

      final loc = buildBeaconLocationContent(
        beaconInfoEventId: r'$info1',
        latitude: 37.7749,
        longitude: -122.4194,
        tsMs: 1700000001000,
      );
      expect(
        (loc['org.matrix.msc3488.location'] as Map)['uri'],
        'geo:37.7749,-122.4194',
      );

      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!loc:hs.test', name: 'Location Lab');
      final client = await createTestClient(
        name: 'det_live_loc',
        homeserver: hs,
      );
      final room = client.getRoomById(RoomId('!loc:hs.test'))!;

      // collapseLiveBeacons keeps only newest update per beacon_info session
      final eNew = Event.fromJson({
        'type': kBeaconEventType,
        'event_id': r'$b2',
        'sender': '@alice:hs.test',
        'origin_server_ts': 2000,
        'content': buildBeaconLocationContent(
          beaconInfoEventId: r'$info1',
          latitude: 37.78,
          longitude: -122.42,
        ),
      }, room);
      final eOld = Event.fromJson({
        'type': kBeaconEventType,
        'event_id': r'$b1',
        'sender': '@alice:hs.test',
        'origin_server_ts': 1000,
        'content': buildBeaconLocationContent(
          beaconInfoEventId: r'$info1',
          latitude: 37.77,
          longitude: -122.41,
        ),
      }, room);
      final collapsed = collapseLiveBeacons([eNew, eOld]);
      expect(collapsed.map((e) => e.eventId).toList(), [r'$b2']);

      // Start, inspect remainingMinutes, stopSharing, and stopAll
      final ctrl = LiveLocationController.instance;
      await ctrl.startSharing(
        room,
        duration: const Duration(minutes: 15),
        initialLatitude: 37.7749,
        initialLongitude: -122.4194,
        description: 'Walking',
      );
      expect(ctrl.isSharingIn(room.id), isTrue);
      expect(ctrl.remainingMinutes(room.id), greaterThanOrEqualTo(1));

      await ctrl.stopSharing(room);
      expect(ctrl.isSharingIn(room.id), isFalse);
      expect(ctrl.remainingMinutes(room.id), 0);

      await ctrl.startSharing(
        room,
        duration: const Duration(minutes: 15),
        initialLatitude: 37.7749,
        initialLongitude: -122.4194,
      );
      await ctrl.stopAll();
      expect(ctrl.isSharingIn(room.id), isFalse);

      await disposeTestClient(client);
    });

    testWidgets(
      'LocationCard renders static + beacon locations and showShareLocationDialog validates & submits',
      (tester) async {
        final hs = MockMatrixHomeserver();
        hs.seedRoom(roomId: '!locui:hs.test', name: 'Maps');
        final client = (await tester.runAsync(
          () => createTestClient(name: 'det_loc_ui', homeserver: hs),
        ))!;
        final room = client.getRoomById(RoomId('!locui:hs.test'))!;

        final staticEv = Event.fromJson({
          'type': EventTypes.Message,
          'event_id': r'$loc_static',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000001000,
          'content': {
            'msgtype': MessageTypes.Location,
            'body': 'Coffee Shop',
            'geo_uri': 'geo:35.6762,139.6503',
          },
        }, room);
        final beaconEv = Event.fromJson({
          'type': kBeaconEventType,
          'event_id': r'$loc_beacon',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000002000,
          'content': {
            'org.matrix.msc3488.location': {
              'uri': 'geo:48.8566,2.3522',
              'description': 'Paris Walk',
            },
          },
        }, room);

        SharedLocation? shared;
        await pumpDetApp(
          tester,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  LocationCard(event: staticEv),
                  LocationCard(event: beaconEv),
                  FilledButton(
                    onPressed: () async {
                      shared = await showShareLocationDialog(ctx);
                    },
                    child: const Text('Open Share Dialog'),
                  ),
                ],
              ),
            ),
          ),
        );

        expect(find.text('Coffee Shop'), findsOneWidget);
        expect(find.text('Paris Walk'), findsOneWidget);

        // Open dialog, submit invalid coords -> error, then valid coords -> returns result
        await tester.tap(find.text('Open Share Dialog'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).at(0), '999');
        await tester.enterText(find.byType(TextField).at(1), '10');
        await tester.tap(find.byType(FilledButton).last);
        await tester.pump();
        expect(shared, isNull);

        await tester.enterText(find.byType(TextField).at(0), '37.7749');
        await tester.enterText(find.byType(TextField).at(1), '-122.4194');
        await tester.enterText(find.byType(TextField).at(2), 'SF HQ');
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();

        expect(shared?.latitude, closeTo(37.7749, 0.0001));
        expect(shared?.longitude, closeTo(-122.4194, 0.0001));
        expect(shared?.description, 'SF HQ');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await clearTestToasts(tester);
        await tester.runAsync(() => disposeTestClient(client));
      },
    );
  });
}
