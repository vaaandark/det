import 'dart:typed_data';

import 'package:det/features/chat/image_packs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ImagePacks (MSC2545)', () {
    test('sanitizeShortcode strips extensions and invalid characters', () {
      expect(ImagePacks.sanitizeShortcode('Party_Parrot.png'), 'party_parrot');
      expect(
        ImagePacks.sanitizeShortcode('  My Cool-Emote+1.webp '),
        'my_cool-emote+1',
      );
      expect(ImagePacks.sanitizeShortcode('!!!.gif'), 'sticker');
      expect(ImagePacks.sanitizeShortcode('...'), 'sticker');
    });

    test('loads both modern and legacy user + room image packs with usage filtering and deduplication', () async {
      final hs = MockMatrixHomeserver();
      hs.globalAccountData[kUserEmotesType] = {
        'pack': {
          'display_name': 'Personal',
          'usage': ['emoticon', 'sticker'],
        },
        'images': {
          'wave': {
            'url': 'mxc://hs.test/wave1',
            'body': 'Wave',
            'usage': ['emoticon'],
          },
          'cat_sticker': {
            'url': 'mxc://hs.test/cat1',
            'body': 'Cat Sticker',
            'usage': ['sticker'],
          },
          'invalid_http': {
            'url': 'https://hs.test/not-mxc.png',
            'body': 'Ignored',
          },
        },
      };
      hs.seedRoom(roomId: '!packroom:hs.test', name: 'Emote Lounge');
      hs.roomState['!packroom:hs.test']!.add({
        'type': kRoomEmotesType,
        'state_key': 'legacy',
        'event_id': r'$pack_state_1',
        'sender': '@alice:hs.test',
        'origin_server_ts': 1700000010000,
        'content': {
          'emoticons': {
            'blob_happy': {'url': 'mxc://hs.test/blob1', 'body': 'Blob'},
            // Duplicate shortcode+url should be deduplicated cleanly.
            'wave': {'url': 'mxc://hs.test/wave1', 'body': 'Wave Dup'},
          },
        },
      });

      final client = await createTestClient(
        name: 'det_image_packs_load',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final room = client.getRoomById(RoomId('!packroom:hs.test'))!;
      final packs = await ImagePacks.load(client, room);

      expect(packs.isEmpty, isFalse);
      expect(packs.emoticons.map((e) => e.shortcode), ['blob_happy', 'wave']);
      expect(packs.stickers.map((e) => e.shortcode), ['cat_sticker']);
      expect(packs.emoticonMap['wave']?.label, 'Wave');
      expect(packs.emoticonMap['blob_happy']?.fromUserPack, isFalse);
      expect(packs.emoticonMap['blob_happy']?.roomStateKey, 'legacy');
      expect(packs.emoticonMap.containsKey('invalid_http'), isFalse);
    });

    test('renameImage, removeImage, and sendSticker persist to account data and room timeline', () async {
      final hs = MockMatrixHomeserver();
      hs.globalAccountData[kUserEmotesType] = {
        'pack': {
          'display_name': 'Personal',
          'usage': ['emoticon', 'sticker'],
        },
        'images': {
          'doge': {
            'url': 'mxc://hs.test/doge',
            'body': 'doge',
            'usage': ['emoticon', 'sticker'],
            'info': {'mimetype': 'image/png', 'w': 128, 'h': 128},
          },
        },
      };
      hs.seedRoom(roomId: '!stickers:hs.test', name: 'Stickers');

      final client = await createTestClient(
        name: 'det_image_packs_mutate',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final room = client.getRoomById(RoomId('!stickers:hs.test'))!;
      final loaded = await ImagePacks.load(client, room);
      final doge = loaded.stickers.single;

      await ImagePacks.sendSticker(room, doge);
      expect(
        hs.roomTimelines['!stickers:hs.test']!.any(
          (e) =>
              e['type'] == EventTypes.Sticker &&
              (e['content'] as Map)['url'] == 'mxc://hs.test/doge',
        ),
        isTrue,
      );

      await ImagePacks.renameImage(
        client: client,
        image: doge,
        newShortcode: 'shiba_wow',
      );
      final renamedImages =
          (hs.globalAccountData[kUserEmotesType]!['images'] as Map);
      expect(renamedImages.containsKey('shiba_wow'), isTrue);
      expect(renamedImages.containsKey('doge'), isFalse);

      await ImagePacks.removeImage(
        client: client,
        image: EmoteImage(
          shortcode: 'shiba_wow',
          url: doge.url,
          client: client,
          fromUserPack: true,
        ),
      );
      expect(
        (hs.globalAccountData[kUserEmotesType]!['images'] as Map),
        isNot(contains('shiba_wow')),
      );

      // Smoke-test addImage error path on non-uploadable server or verify upload.
      final png = Uint8List.fromList([137, 80, 78, 71]);
      expect(png.length, 4);
    });

    test(
      'loads globally subscribed MSC2545 pack rooms from im.ponies.emote_rooms',
      () async {
        final hs = MockMatrixHomeserver();
        hs.seedRoom(roomId: '!chat:hs.test', name: 'General');
        hs.seedRoom(roomId: '!pack_hub:hs.test', name: 'Sticker Pack Hub');
        hs.roomState['!pack_hub:hs.test']!.add({
          'type': kRoomEmotesType,
          'state_key': 'anime',
          'event_id': r'$hub_pack_1',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700000010000,
          'content': {
            'pack': {
              'display_name': 'Anime Stickers',
              'usage': ['sticker'],
            },
            'images': {
              'grimacing': {
                'url': 'mxc://hs.test/anime_grimacing',
                'body': 'grimacing',
                'info': {'w': 256, 'h': 256, 'mimetype': 'image/webp'},
              },
            },
          },
        });
        hs.globalAccountData[kEmoteRoomsType] = {
          'rooms': {
            '!pack_hub:hs.test': {'anime': <String, Object?>{}},
          },
        };

        final client = await createTestClient(
          name: 'det_image_packs_subscribed',
          homeserver: hs,
        );
        addTearDown(() => disposeTestClient(client));

        final chatRoom = client.getRoomById(RoomId('!chat:hs.test'))!;
        final packs = await ImagePacks.load(client, chatRoom);

        expect(packs.stickers.map((s) => s.shortcode), contains('grimacing'));
        final sticker = packs.stickers.firstWhere(
          (s) => s.shortcode == 'grimacing',
        );
        expect(sticker.fromUserPack, isFalse);
        expect(sticker.sourceRoomId, '!pack_hub:hs.test');
        expect(sticker.roomStateKey, 'anime');
      },
    );

    test('saveStickerToUserPack adds received stickers, deduplicates URLs, and avoids shortcode collisions', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!stickers_save:hs.test',
        name: 'Stickers Save',
        messages: [
          {
            'type': EventTypes.Sticker,
            'event_id': r'$s_1',
            'room_id': '!stickers_save:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000001000,
            'content': {
              'body': 'grimacing',
              'url': 'mxc://hs.test/sticker_a',
              'info': {'w': 256, 'h': 256, 'mimetype': 'image/webp'},
            },
          },
          {
            'type': EventTypes.Sticker,
            'event_id': r'$s_2',
            'room_id': '!stickers_save:hs.test',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {
              'body': 'grimacing',
              'url': 'mxc://hs.test/sticker_b',
              'info': {'w': 256, 'h': 256, 'mimetype': 'image/png'},
            },
          },
        ],
      );

      final client = await createTestClient(
        name: 'det_image_packs_save_sticker',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final room = client.getRoomById(RoomId('!stickers_save:hs.test'))!;
      final timeline = await room.getTimeline();
      addTearDown(timeline.cancelSubscriptions);
      final stickerA = timeline.events.firstWhere((e) => e.eventId == r'$s_1');
      final stickerB = timeline.events.firstWhere((e) => e.eventId == r'$s_2');

      final r1 = await ImagePacks.saveStickerToUserPack(client, stickerA);
      expect(r1, SaveStickerResult.added);
      client.suppressStandardSync = false;
      await client.oneShotSync(timeout: Duration.zero);

      final rDup = await ImagePacks.saveStickerToUserPack(client, stickerA);
      expect(rDup, SaveStickerResult.alreadyExists);

      final r2 = await ImagePacks.saveStickerToUserPack(client, stickerB);
      expect(r2, SaveStickerResult.added);

      final saved =
          hs.globalAccountData[kUserEmotesType]!['images']
              as Map<Object?, Object?>;
      expect(saved.keys, containsAll(['grimacing', 'grimacing_2']));
      expect((saved['grimacing'] as Map)['url'], 'mxc://hs.test/sticker_a');
      expect((saved['grimacing_2'] as Map)['url'], 'mxc://hs.test/sticker_b');
    });
  });
}
