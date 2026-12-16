import 'package:det/features/chat/attachments.dart';
import 'package:det/ui/blurhash.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('BlurHash decoder', () {
    test('decodes valid BlurHash into RGBA8888 buffer with opaque alpha', () {
      // Standard Wolt reference BlurHash.
      const hash = r'LEHV6nWB2yk8pyo0adR*.7kCMdnj';
      final rgba = decodeBlurHashRgba(hash, width: 16, height: 12);
      expect(rgba, isNotNull);
      expect(rgba!.length, 16 * 12 * 4);
      // Every alpha byte must be 255.
      for (var i = 3; i < rgba.length; i += 4) {
        expect(rgba[i], 255);
      }
      // Verify the image is not a flat single-color fill.
      final uniqueReds = <int>{};
      for (var i = 0; i < rgba.length; i += 4) {
        uniqueReds.add(rgba[i]);
      }
      expect(uniqueReds.length, greaterThan(4));
    });

    test('returns null on malformed hashes or invalid dimensions', () {
      expect(decodeBlurHashRgba(''), isNull);
      expect(decodeBlurHashRgba('abc'), isNull);
      expect(decodeBlurHashRgba('LEHV6nWB2yk8'), isNull); // wrong length
      expect(
        decodeBlurHashRgba('LEHV6nWB2yk8pyo0adR*.7kCMd\u0000j'),
        isNull,
      ); // invalid base83 char
      expect(
        decodeBlurHashRgba(r'LEHV6nWB2yk8pyo0adR*.7kCMdnj', width: 0),
        isNull,
      );
      expect(
        decodeBlurHashRgba(r'LEHV6nWB2yk8pyo0adR*.7kCMdnj', height: -1),
        isNull,
      );
    });

    testWidgets('BlurHashPlaceholder renders RawImage and handles bad hashes', (
      tester,
    ) async {
      clearBlurHashCache();
      addTearDown(clearBlurHashCache);

      await pumpDetApp(
        tester,
        home: const Scaffold(
          body: Column(
            children: [
              BlurHashPlaceholder(
                hash: r'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
                width: 120,
                height: 90,
              ),
              BlurHashPlaceholder(
                hash: 'not-a-valid-hash',
                width: 60,
                height: 60,
              ),
              BlurHashPlaceholder(hash: null, width: 60, height: 60),
            ],
          ),
        ),
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          if (find.byType(RawImage).evaluate().isNotEmpty) break;
        }
      });
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();

      expect(find.byType(RawImage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('shouldPreferInlineThumbnail', () {
    test(
      'selects thumbnail only for non-animated photos that have one',
      () async {
        final hs = MockMatrixHomeserver();
        hs.seedRoom(roomId: '!thumb:hs.test', name: 'Thumb Test');
        final client = await createTestClient(
          name: 'det_thumb_pref',
          homeserver: hs,
        );
        addTearDown(() => disposeTestClient(client));
        final room = client.getRoomById(RoomId('!thumb:hs.test'))!;

        Event makeEvent({
          String type = EventTypes.Message,
          Map<String, Object?> content = const {},
          EventStatus status = EventStatus.synced,
        }) {
          return Event(
            type: type,
            content: content,
            eventId: EventId(r'$ev'),
            senderId: UserId('@bob:hs.test'),
            originServerTs: DateTime.fromMillisecondsSinceEpoch(1700000000000),
            room: room,
            status: status,
          );
        }

        final photoWithThumb = makeEvent(
          content: {
            'msgtype': MessageTypes.Image,
            'body': 'photo.jpg',
            'url': 'mxc://hs.test/orig',
            'info': {
              'mimetype': 'image/jpeg',
              'thumbnail_url': 'mxc://hs.test/thumb',
            },
          },
        );
        expect(shouldPreferInlineThumbnail(photoWithThumb), isTrue);

        final photoNoThumb = makeEvent(
          content: {
            'msgtype': MessageTypes.Image,
            'body': 'photo.png',
            'url': 'mxc://hs.test/orig',
            'info': {'mimetype': 'image/png'},
          },
        );
        expect(shouldPreferInlineThumbnail(photoNoThumb), isFalse);

        final animatedGif = makeEvent(
          content: {
            'msgtype': MessageTypes.Image,
            'body': 'dance.gif',
            'url': 'mxc://hs.test/gif',
            'info': {
              'mimetype': 'image/gif',
              'thumbnail_url': 'mxc://hs.test/gif_thumb',
            },
          },
        );
        expect(shouldPreferInlineThumbnail(animatedGif), isFalse);

        final sticker = makeEvent(
          type: EventTypes.Sticker,
          content: {
            'body': 'grimacing',
            'url': 'mxc://hs.test/sticker',
            'info': {
              'mimetype': 'image/png',
              'thumbnail_url': 'mxc://hs.test/sticker_thumb',
            },
          },
        );
        expect(shouldPreferInlineThumbnail(sticker), isFalse);

        final sendingPhoto = makeEvent(
          status: EventStatus.sending,
          content: {
            'msgtype': MessageTypes.Image,
            'body': 'upload.jpg',
            'url': 'mxc://hs.test/orig',
            'info': {
              'mimetype': 'image/jpeg',
              'thumbnail_url': 'mxc://hs.test/thumb',
            },
          },
        );
        expect(shouldPreferInlineThumbnail(sendingPhoto), isFalse);
      },
    );
  });
}
