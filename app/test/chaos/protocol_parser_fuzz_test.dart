import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:det/core/app_updater.dart';
import 'package:det/core/matrix_rtc_livekit.dart';
import 'package:det/core/push_service_io.dart';
import 'package:det/core/qr_scanner.dart';
import 'package:det/core/sliding_sync_translator.dart';
import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/slash_commands.dart';
import 'package:det/features/rooms/room_list_controller.dart';
import 'package:det/features/settings/megolm_key_file.dart';
import 'package:det/ui/format.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

/// Deterministic adversarial value generator for chaos/fuzz tests.
class _ChaosGen {
  _ChaosGen(this.seed) : _rng = math.Random(seed);

  final int seed;
  final math.Random _rng;

  static const List<String> _hostileStrings = <String>[
    '',
    ' ',
    '\n\r\t',
    'null',
    'undefined',
    'NaN',
    'Infinity',
    '0',
    '-1',
    '99999999999999999999',
    '🔥',
    '👨‍👩‍👧‍👦🎉🚀',
    '🇺🇸🇨🇳🏳️‍🌈',
    '中文测试\u200b\u200d\u202e反转文本',
    'https://matrix.to/#/%E0%A4%A',
    'https://matrix.to/#/%ZZ@alice:example.org',
    'https://matrix.to/#/@alice:example.org?via=hs.test',
    'https://matrix.to/#/#room:hs.test',
    'https://matrix.to/#/!room:hs.test',
    'matrix:u/alice:example.org',
    '://broken-uri[:::',
    r'/[invalid(regex*+?^${}()|[]\',
    '```dart\nunclosed fence **bold** _italic_ ||spoiler||',
    '||nested ||spoiler|| text||',
    r'$$\frac{1}{0} + \invalid{$$',
    '> > > quote\n> fallback\n\nactual reply',
    '> no blank line fallback\nsecond line',
    '@alice:hs.test :smile: /shrug /me /nick /join #a:b',
    '/unknown_cmd arg1 arg2',
    '//escaped slash',
    '/',
    '   /me   ',
    'a[b](javascript:alert(1)) [x](https://a.b/(c))',
    '\uD800unpaired-high-surrogate',
    'unpaired-low-surrogate\uDC00',
    '\x00\x01\x02\x7f',
  ];

  String nextString({int maxLen = 64}) {
    final roll = _rng.nextInt(10);
    if (roll < 6) {
      return _hostileStrings[_rng.nextInt(_hostileStrings.length)];
    }
    if (roll == 6) {
      return _hostileStrings[_rng.nextInt(_hostileStrings.length)] *
          (_rng.nextInt(6) + 1);
    }
    final len = _rng.nextInt(maxLen + 1);
    const alphabet =
        'abcXYZ0123456789 !@#\$%^&*()[]{}<>/:.?=-_+~`|\\"\'\n\t中文😀';
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      buf.write(alphabet[_rng.nextInt(alphabet.length)]);
    }
    return buf.toString();
  }

  Object? nextJsonValue({int depth = 0}) {
    final maxChoice = depth >= 2 ? 6 : 8;
    return switch (_rng.nextInt(maxChoice)) {
      0 => null,
      1 => _rng.nextBool(),
      2 => _rng.nextInt(1000) - 500,
      3 => (_rng.nextDouble() - 0.5) * 1e6,
      4 => nextString(maxLen: 32),
      5 => '',
      6 => List<Object?>.generate(
        _rng.nextInt(5),
        (_) => nextJsonValue(depth: depth + 1),
      ),
      _ => <String, Object?>{
        for (var i = 0; i < _rng.nextInt(5); i++)
          nextString(maxLen: 12): nextJsonValue(depth: depth + 1),
      },
    };
  }

  Map<String, Object?> nextJsonMap({int depth = 0, List<String>? extraKeys}) {
    final out = <String, Object?>{};
    if (extraKeys != null) {
      for (final key in extraKeys) {
        if (_rng.nextBool()) {
          out[key] = nextJsonValue(depth: depth + 1);
        }
      }
    }
    final count = _rng.nextInt(4);
    for (var i = 0; i < count; i++) {
      out[nextString(maxLen: 12)] = nextJsonValue(depth: depth + 1);
    }
    return out;
  }
}

void main() {
  group('Chaos / Fuzz: Protocol & Server Payload Parsers', () {
    test('translateSlidingSyncResponse survives 200 hostile JSON payloads', () {
      const seed = 20261216;
      final gen = _ChaosGen(seed);
      for (var i = 0; i < 200; i++) {
        final payload = gen.nextJsonMap(
          extraKeys: const ['pos', 'lists', 'rooms', 'extensions', 'txn_id'],
        );
        // Also inject targeted corrupted sub-structures.
        if (i % 3 == 0) {
          payload['lists'] = <String, Object?>{
            'rooms': gen.nextJsonValue(depth: 1),
            'invites': gen.nextJsonValue(depth: 1),
            'spaces': <String, Object?>{'count': gen.nextJsonValue(depth: 2)},
          };
        }
        if (i % 2 == 0) {
          payload['rooms'] = <String, Object?>{
            '!room_$i:hs.test': gen.nextJsonMap(
              depth: 1,
              extraKeys: const [
                'initial',
                'limited',
                'prev_batch',
                'membership',
                'notification_count',
                'highlight_count',
                'joined_count',
                'invited_count',
                'heroes',
                'required_state',
                'timeline',
                'invite_state',
                'is_dm',
                'name',
                'avatar',
              ],
            ),
            '': gen.nextJsonValue(depth: 1),
          };
        }
        if (i % 4 == 0) {
          payload['extensions'] = <String, Object?>{
            'to_device': gen.nextJsonMap(
              depth: 1,
              extraKeys: const ['next_batch', 'events'],
            ),
            'e2ee': gen.nextJsonMap(
              depth: 1,
              extraKeys: const [
                'device_one_time_keys_count',
                'device_unused_fallback_key_types',
                'device_lists',
              ],
            ),
            'account_data': gen.nextJsonMap(
              depth: 1,
              extraKeys: const ['global', 'rooms'],
            ),
            'receipts': gen.nextJsonMap(depth: 1, extraKeys: const ['rooms']),
            'typing': gen.nextJsonMap(depth: 1, extraKeys: const ['rooms']),
          };
        }

        expect(
          () => translateSlidingSyncResponse(
            payload,
            currentUserId: '@alice:hs.test',
            knownRoomLastEventIds: const {'!room_0:hs.test': r'$ev0'},
          ),
          returnsNormally,
          reason: 'seed=$seed case=$i payload=$payload',
        );
        expect(
          () => supportsSimplifiedSlidingSync(payload),
          returnsNormally,
          reason: 'seed=$seed case=$i',
        );
      }
    });

    test(
      'parseUnifiedPushPayload & formatPushPreview survive 200 hostile inputs',
      () {
        const seed = 20261217;
        final gen = _ChaosGen(seed);
        for (var i = 0; i < 200; i++) {
          final rawBytes = i % 5 == 0
              ? Uint8List.fromList(
                  List<int>.generate(
                    gen._rng.nextInt(128),
                    (_) => gen._rng.nextInt(256),
                  ),
                )
              : Uint8List.fromList(
                  utf8.encode(
                    jsonEncode(
                      gen.nextJsonMap(extraKeys: const ['notification'])
                        ..update(
                          'notification',
                          (v) => i % 2 == 0
                              ? gen.nextJsonMap(
                                  depth: 1,
                                  extraKeys: const [
                                    'room_id',
                                    'event_id',
                                    'room_name',
                                    'sender_display_name',
                                    'content',
                                  ],
                                )
                              : v,
                          ifAbsent: () => gen.nextJsonValue(depth: 1),
                        ),
                    ),
                  ),
                );

          expect(
            () => parseUnifiedPushPayload(rawBytes),
            returnsNormally,
            reason: 'seed=$seed case=$i',
          );
          expect(
            () => formatPushPreview(
              eventType: gen.nextString(maxLen: 32),
              messageType: gen._rng.nextBool()
                  ? gen.nextString(maxLen: 24)
                  : null,
              body: gen._rng.nextBool() ? gen.nextString(maxLen: 120) : null,
              redacted: gen._rng.nextBool(),
              unableToDecrypt: gen._rng.nextBool(),
              isZh: gen._rng.nextBool(),
            ),
            returnsNormally,
            reason: 'seed=$seed case=$i',
          );
        }
      },
    );

    test(
      'QR, MatrixRTC well-known, and AppUpdater parsers survive hostile inputs',
      () {
        const seed = 20261218;
        final gen = _ChaosGen(seed);

        for (var i = 0; i < 200; i++) {
          final rawQr = gen.nextString(maxLen: 128);
          expect(
            () => parseMatrixToQrTarget(rawQr),
            returnsNormally,
            reason: 'seed=$seed qr=$rawQr',
          );

          final wellKnown = gen.nextJsonMap(
            extraKeys: const ['org.matrix.msc4143.rtc_foci', 'rtc_foci'],
          );
          if (i % 2 == 0) {
            wellKnown['org.matrix.msc4143.rtc_foci'] = [
              gen.nextJsonMap(
                depth: 1,
                extraKeys: const ['type', 'livekit_service_url'],
              ),
              gen.nextJsonValue(depth: 1),
            ];
          }
          expect(
            () => parseRtcFociFromWellKnown(wellKnown),
            returnsNormally,
            reason: 'seed=$seed case=$i wellKnown=$wellKnown',
          );

          final releaseJson = gen.nextJsonMap(
            extraKeys: const [
              'tag_name',
              'html_url',
              'body',
              'draft',
              'prerelease',
              'assets',
            ],
          );
          if (i % 2 == 0) {
            releaseJson['assets'] = [
              gen.nextJsonMap(
                depth: 1,
                extraKeys: const ['name', 'browser_download_url', 'size'],
              ),
              gen.nextJsonValue(depth: 1),
            ];
          }
          expect(
            () => AppUpdater.parseReleaseJson(
              releaseJson,
              currentVersion: '0.4.2',
              platformOverride: TargetPlatform.android,
            ),
            returnsNormally,
            reason: 'seed=$seed case=$i releaseJson=$releaseJson',
          );
          expect(
            () => AppUpdater.parseSha256Sums(gen.nextString(maxLen: 160)),
            returnsNormally,
            reason: 'seed=$seed sums case=$i',
          );
          expect(
            () => AppUpdater.compareVersions(
              gen.nextString(maxLen: 24),
              gen.nextString(maxLen: 24),
            ),
            returnsNormally,
            reason: 'seed=$seed ver case=$i',
          );
        }
      },
    );

    test('Markdown, slash commands, autocomplete, and format helpers survive 300 hostile strings', () {
      const seed = 20261219;
      final gen = _ChaosGen(seed);

      for (var i = 0; i < 300; i++) {
        final text = gen.nextString(maxLen: 200);
        expect(
          () => parseSlashCommand(text),
          returnsNormally,
          reason: 'seed=$seed slash=$text',
        );
        expect(
          () => unescapeSlash(text),
          returnsNormally,
          reason: 'seed=$seed unescape=$text',
        );
        final cursor = text.isEmpty ? 0 : gen._rng.nextInt(text.length + 3) - 1;
        expect(
          () => detectAutocompleteTrigger(text, cursor),
          returnsNormally,
          reason: 'seed=$seed auto=$text cursor=$cursor',
        );
        expect(
          () => countEmojiOnly(text),
          returnsNormally,
          reason: 'seed=$seed emoji=$text',
        );
        expect(
          () => jumboEmojiFontSize(text),
          returnsNormally,
          reason: 'seed=$seed jumbo=$text',
        );
        expect(
          () => stripReplyFallback(text),
          returnsNormally,
          reason: 'seed=$seed reply=$text',
        );
        expect(
          () => maskSpoilersForPreview(
            text,
            label: 'Spoiler',
            formattedBody: gen._rng.nextBool()
                ? gen.nextString(maxLen: 120)
                : null,
          ),
          returnsNormally,
          reason: 'seed=$seed spoiler=$text',
        );
        expect(
          () => senderAccentColor(
            text,
            gen._rng.nextBool() ? Brightness.dark : Brightness.light,
          ),
          returnsNormally,
          reason: 'seed=$seed color=$text',
        );
      }
    });

    test('decryptMegolmKeyFile rejects corrupted/truncated/bit-flipped armor cleanly', () async {
      const seed = 20261220;
      final gen = _ChaosGen(seed);

      Uint8List fakeAesCtr({
        required List<int> input,
        required List<int> key,
        required List<int> iv,
      }) {
        final out = Uint8List(input.length);
        for (var i = 0; i < input.length; i++) {
          out[i] = input[i] ^ key[i % key.length] ^ iv[i % iv.length];
        }
        return out;
      }

      final valid = await encryptMegolmKeyFile(
        const [
          {
            'algorithm': 'm.megolm.v1.aes-sha2',
            'room_id': '!r1:hs.test',
            'session_id': 'sess1',
            'session_key': 'key1',
          },
        ],
        'correct-passphrase',
        iterations: 1000,
        aesCtr: fakeAesCtr,
      );

      for (var i = 0; i < 60; i++) {
        late final String mutated;
        if (i < 20) {
          mutated = gen.nextString(maxLen: 180);
        } else if (i < 40) {
          // Truncate valid armor at random point
          final cut = gen._rng.nextInt(valid.length);
          mutated = valid.substring(0, cut);
        } else {
          // Flip a character inside the base64 body
          final chars = valid.codeUnits.toList();
          final pos = 30 + gen._rng.nextInt(math.max(1, chars.length - 60));
          chars[pos] = chars[pos] == 65 ? 66 : 65;
          mutated = String.fromCharCodes(chars);
        }
        await expectLater(
          decryptMegolmKeyFile(
            mutated,
            'correct-passphrase',
            aesCtr: fakeAesCtr,
          ),
          throwsA(isA<FormatException>()),
          reason: 'seed=$seed case=$i should throw FormatException cleanly',
        );
      }
    });

    test('RoomListController survives cyclic Space graphs & 500 random state mutations', () async {
      const seed = 20261221;
      final gen = _ChaosGen(seed);
      final hs = MockMatrixHomeserver();

      // Build a cyclic Space graph: S0 -> S1 -> S2 -> S0, S1 -> S1 (self loop),
      // plus dangling unjoined child references.
      hs.seedRoom(
        roomId: '!s0:hs.test',
        name: 'Space Zero',
        isSpace: true,
        spaceChildren: const ['!s1:hs.test', '!r0:hs.test', '!ghost:hs.test'],
      );
      hs.seedRoom(
        roomId: '!s1:hs.test',
        name: 'Space One',
        isSpace: true,
        spaceChildren: const ['!s2:hs.test', '!s1:hs.test', '!r1:hs.test'],
      );
      hs.seedRoom(
        roomId: '!s2:hs.test',
        name: 'Space Two',
        isSpace: true,
        spaceChildren: const ['!s0:hs.test', '!r2:hs.test'],
      );
      for (var r = 0; r < 25; r++) {
        hs.seedRoom(
          roomId: '!r$r:hs.test',
          name: r % 5 == 0 ? '' : 'Room $r ${gen.nextString(maxLen: 10)}',
          notificationCount: r % 3 == 0 ? r : 0,
        );
      }

      final client = await createTestClient(
        name: 'det_chaos_room_ctrl',
        homeserver: hs,
      );
      addTearDown(() => disposeTestClient(client));

      final ctrl = RoomListController(client);
      addTearDown(ctrl.dispose);

      final spaceIds = <String?>[
        null,
        '!s0:hs.test',
        '!s1:hs.test',
        '!s2:hs.test',
        '!nonexistent:hs.test',
      ];
      for (var step = 0; step < 500; step++) {
        switch (gen._rng.nextInt(6)) {
          case 0:
            ctrl.setQuery(gen.nextString(maxLen: 20));
          case 1:
            ctrl.toggleFilter(
              RoomListFilter.values[gen._rng.nextInt(
                RoomListFilter.values.length,
              )],
            );
          case 2:
            ctrl.selectSpace(spaceIds[gen._rng.nextInt(spaceIds.length)]);
          case 3:
            ctrl.toggleLowPriorityExpanded();
          case 4:
            ctrl.popActiveModifier();
          case 5:
            ctrl.setFilter(null);
            ctrl.clearQuery();
        }
        final visible = ctrl.visibleRooms();
        final sections = ctrl.partitionRooms(visible);
        final unjoined = ctrl.unjoinedChildren();
        final spaces = ctrl.spaces;
        for (final sp in spaces) {
          ctrl.spaceHasUnread(sp);
        }
        // Invariants: no spaces in visibleRooms, no duplicates, partitioned sum matches
        expect(
          visible.every((r) => !r.isSpace),
          isTrue,
          reason: 'seed=$seed step=$step',
        );
        expect(
          visible.map((r) => r.id).toSet().length,
          visible.length,
          reason: 'seed=$seed step=$step duplicate rooms',
        );
        expect(
          sections.favorites.length +
              sections.directMessages.length +
              sections.groupRooms.length +
              sections.lowPriority.length,
          visible.length,
          reason: 'seed=$seed step=$step section partition mismatch',
        );
        expect(unjoined, isNotNull);
      }
    });
  });
}
