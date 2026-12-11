import 'package:det/core/notifications.dart';
import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/emoji_data.dart';
import 'package:det/features/chat/image_packs.dart';
import 'package:det/features/chat/jitsi_call.dart';
import 'package:det/features/chat/reaction_picker.dart';
import 'package:det/features/chat/slash_commands.dart';
import 'package:det/l10n/app_localizations_en.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('slash_commands.dart', () {
    test('parseSlashCommand and unescapeSlash handle commands & escapes', () {
      expect(parseSlashCommand('hello'), isNull);
      expect(parseSlashCommand('/'), isNull);
      expect(parseSlashCommand('//notacommand'), isNull);
      expect(unescapeSlash('//escaped'), '/escaped');
      expect(unescapeSlash('normal'), 'normal');

      final leave = parseSlashCommand('/LEAVE');
      expect(leave?.name, 'leave');
      expect(leave?.args, '');

      final kick = parseSlashCommand('  /Kick @bob:hs.test   spamming ');
      expect(kick?.name, 'kick');
      expect(kick?.args, '@bob:hs.test   spamming');
    });

    test('executeSlashCommand exercises all 15 commands + usage errors', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!slash:hs.test', name: 'Slash Lab');
      final client = await createTestClient(
        name: 'det_slash_exec',
        homeserver: hs,
        suppressStandardSync: false,
      );
      final room = client.getRoomById(RoomId('!slash:hs.test'))!;
      final l10n = AppLocalizationsEn();

      // /me, /shrug, /tableflip, /unflip, /spoiler
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'me', args: 'waves'),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'shrug', args: ''),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'shrug', args: 'oh well'),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'tableflip', args: ''),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'tableflip', args: 'rage'),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'unflip', args: ''),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'unflip', args: 'calm'),
        l10n: l10n,
      );
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'spoiler', args: 'Darth'),
        l10n: l10n,
      );
      expect(hs.sentMessages, contains('waves'));
      expect(hs.sentMessages, contains(r'¯\_(ツ)_/¯'));
      expect(hs.sentMessages, contains(r'oh well ¯\_(ツ)_/¯'));
      expect(hs.sentMessages, contains('(╯°□°)╯︵ ┻━┻'));
      expect(hs.sentMessages, contains('rage (╯°□°)╯︵ ┻━┻'));
      expect(hs.sentMessages, contains('┬─┬ノ( º _ ºノ)'));
      expect(hs.sentMessages, contains('calm ┬─┬ノ( º _ ºノ)'));
      expect(hs.sentMessages, contains('||Darth||'));

      // /nick & /topic
      final nickOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'nick', args: 'Alice Prime'),
        l10n: l10n,
      );
      expect(nickOut.message, l10n.profileSaved);
      expect(hs.displayName, 'Alice Prime');

      final topicOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'topic', args: 'New topic'),
        l10n: l10n,
      );
      expect(topicOut.message, l10n.saved);

      // /join
      String? openedRoom;
      DetNotifications.onOpenRoom = (id) => openedRoom = id;
      await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(
          name: 'join',
          args: '#general:hs.test',
        ),
        l10n: l10n,
      );
      expect(openedRoom, isNotNull);
      DetNotifications.onOpenRoom = null;

      // /invite, /kick, /ban, /unban (test bare localpart + full MXID + reason)
      final invOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'invite', args: 'bob'),
        l10n: l10n,
      );
      expect(invOut.message, l10n.inviteSent);

      final kickOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(
          name: 'kick',
          args: '@bob:hs.test spam',
        ),
        l10n: l10n,
      );
      expect(kickOut.message, l10n.commandDone);

      final banOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'ban', args: 'carol'),
        l10n: l10n,
      );
      expect(banOut.message, l10n.commandDone);

      final unbanOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(
          name: 'unban',
          args: '@carol:hs.test',
        ),
        l10n: l10n,
      );
      expect(unbanOut.message, l10n.commandDone);

      // /ignore & /unignore
      final ignOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'ignore', args: 'spammer'),
        l10n: l10n,
      );
      expect(ignOut.message, l10n.userIgnored);
      await client.oneShotSync();

      final unignOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(
          name: 'unignore',
          args: '@spammer:hs.test',
        ),
        l10n: l10n,
      );
      expect(unignOut.message, l10n.userUnignored);

      // /leave
      final leaveOut = await executeSlashCommand(
        room: room,
        command: const ParsedSlashCommand(name: 'leave', args: ''),
        l10n: l10n,
      );
      expect(leaveOut.leftRoom, isTrue);

      // Usage errors & unknown command
      for (final cmd in [
        'me',
        'spoiler',
        'nick',
        'join',
        'invite',
        'kick',
        'ban',
        'unban',
        'ignore',
        'unignore',
        'doesnotexist',
      ]) {
        await expectLater(
          () => executeSlashCommand(
            room: room,
            command: ParsedSlashCommand(name: cmd, args: ''),
            l10n: l10n,
          ),
          throwsException,
        );
      }

      await disposeTestClient(client);
    });
  });

  group('composer_autocomplete.dart', () {
    test(
      'detectAutocompleteTrigger and applyAutocomplete handle all 4 triggers',
      () {
        expect(detectAutocompleteTrigger('hello', 0), isNull);
        expect(detectAutocompleteTrigger('alice@example.org', 17), isNull);
        expect(detectAutocompleteTrigger('//shrug', 7), isNull);

        final cmd = detectAutocompleteTrigger('/sh', 3);
        expect(cmd?.kind, AutocompleteTriggerKind.command);
        expect(cmd?.query, 'sh');

        final mentionCjk = detectAutocompleteTrigger('你好@bob', 6);
        expect(mentionCjk?.kind, AutocompleteTriggerKind.mention);
        expect(mentionCjk?.start, 2);
        expect(mentionCjk?.query, 'bob');

        final roomTrig = detectAutocompleteTrigger('see #gen', 8);
        expect(roomTrig?.kind, AutocompleteTriggerKind.room);
        expect(roomTrig?.query, 'gen');

        final emojiTrig = detectAutocompleteTrigger('hi :fir', 7);
        expect(emojiTrig?.kind, AutocompleteTriggerKind.emoji);
        expect(emojiTrig?.query, 'fir');

        final applied = applyAutocomplete(
          const TextEditingValue(text: 'hi :fir'),
          emojiTrig!,
          '🔥 ',
        );
        expect(applied.text, 'hi 🔥 ');
        expect(applied.selection.baseOffset, 'hi 🔥 '.length);
      },
    );

    testWidgets(
      'buildAutocompleteItems & ComposerAutocompleteBar render and select items',
      (tester) async {
        final hs = MockMatrixHomeserver();
        hs.seedRoom(roomId: '!ac:hs.test', name: 'General Chat');
        hs.roomState['!ac:hs.test']!.addAll([
          {
            'type': EventTypes.RoomCanonicalAlias,
            'state_key': '',
            'event_id': r'$alias_ev',
            'sender': '@alice:hs.test',
            'origin_server_ts': 1700000002000,
            'content': {'alias': '#general:hs.test'},
          },
          {
            'type': EventTypes.RoomMember,
            'state_key': '@bob:hs.test',
            'event_id': r'$mem_bob',
            'sender': '@bob:hs.test',
            'origin_server_ts': 1700000003000,
            'content': {'membership': 'join', 'displayname': 'Bob Builder'},
          },
        ]);

        final client = (await tester.runAsync(
          () => createTestClient(name: 'det_ac', homeserver: hs),
        ))!;
        final room = client.getRoomById(RoomId('!ac:hs.test'))!;
        await tester.runAsync(() async {
          await room.postLoad();
          await room.requestParticipants();
        });
        final catalog = await tester.runAsync(() => EmojiCatalog.load());
        final packs = ImagePacks(
          emoticons: [
            EmoteImage(
              shortcode: 'partyparrot',
              url: Uri.parse('mxc://hs.test/parrot'),
              client: client,
            ),
          ],
        );
        final palette = DetTheme.palette(DetThemeId.lime, Brightness.light);

        final cmdItems = buildAutocompleteItems(
          trigger: detectAutocompleteTrigger('/sh', 3)!,
          room: room,
          packs: packs,
          catalog: catalog,
          palette: palette,
        );
        expect(cmdItems.any((i) => i.insertText == '/shrug '), isTrue);

        final mentionItems = buildAutocompleteItems(
          trigger: detectAutocompleteTrigger('@', 1)!,
          room: room,
          packs: packs,
          catalog: catalog,
          palette: palette,
        );
        expect(mentionItems.any((i) => i.label == '@room'), isTrue);
        expect(mentionItems.any((i) => i.subtitle == '@bob:hs.test'), isTrue);

        final roomItems = buildAutocompleteItems(
          trigger: detectAutocompleteTrigger('#gen', 4)!,
          room: room,
          packs: packs,
          catalog: catalog,
          palette: palette,
        );
        expect(roomItems.any((i) => i.subtitle == '#general:hs.test'), isTrue);

        final emojiItems = buildAutocompleteItems(
          trigger: detectAutocompleteTrigger(':party', 6)!,
          room: room,
          packs: packs,
          catalog: catalog,
          palette: palette,
        );
        expect(emojiItems.any((i) => i.label == ':partyparrot:'), isTrue);

        AutocompleteItem? selected;
        int? hovered;
        await pumpDetApp(
          tester,
          home: Scaffold(
            body: Column(
              children: [
                ComposerAutocompleteBar(
                  items: const [],
                  selectedIndex: 0,
                  onSelect: (_) {},
                  onHover: (_) {},
                ),
                ComposerAutocompleteBar(
                  items: mentionItems,
                  selectedIndex: 0,
                  onSelect: (item) => selected = item,
                  onHover: (idx) => hovered = idx,
                ),
              ],
            ),
          ),
        );
        await tester.tap(find.text('Bob Builder'));
        await tester.pump();
        expect(selected?.subtitle, '@bob:hs.test');
        expect(hovered, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() => disposeTestClient(client));
      },
    );
  });

  group('reaction_picker.dart', () {
    test('mergeQuickReactions deduplicates and preserves order up to 10', () {
      final merged = mergeQuickReactions(['🚀', '👍', '', '🚀', '✨']);
      expect(merged.length, 10);
      expect(merged.take(3).toList(), ['🚀', '👍', '✨']);
      expect(merged.toSet().length, 10);
    });

    testWidgets(
      'showReactionPicker supports searching, clearing, custom emotes, and selecting',
      (tester) async {
        String? chosen;
        final hs = MockMatrixHomeserver();
        final client = (await tester.runAsync(
          () => createTestClient(name: 'det_react_picker', homeserver: hs),
        ))!;
        final packs = ImagePacks(
          emoticons: [
            EmoteImage(
              shortcode: 'blobcat',
              url: Uri.parse('mxc://hs.test/blobcat'),
              client: client,
            ),
          ],
        );

        await pumpDetApp(
          tester,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showReactionPicker(
                    context: ctx,
                    packs: packs,
                    onSelect: (k) => chosen = k,
                  ),
                  child: const Text('Open Picker'),
                ),
              ),
            ),
          ),
        );

        await tester.runAsync(() => EmojiCatalog.load());
        await tester.tap(find.text('Open Picker'));
        await flushMatrixAsync(tester);

        // Search custom emote + clear search
        await tester.enterText(find.byType(TextField), 'blob');
        await tester.pump();
        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();

        // Tap a quick reaction emoji
        await tester.tap(find.text('👍').first);
        await tester.pumpAndSettle();
        expect(chosen, '👍');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() => disposeTestClient(client));
      },
    );
  });

  group('jitsi_call.dart', () {
    test(
      'jitsiConferenceIdForRoom & buildJitsiConferenceUrl are deterministic',
      () {
        final id1 = jitsiConferenceIdForRoom('!room:hs.test');
        final id2 = jitsiConferenceIdForRoom('!room:hs.test');
        expect(id1, id2);
        expect(id1, startsWith('det_'));

        final url = buildJitsiConferenceUrl(
          const JitsiCallInfo(
            eventType: kMatrixWidgetEventType,
            stateKey: 'j1',
            conferenceId: 'conf_123',
            domain: 'https://jitsi.example.org/',
            audioOnly: true,
            name: 'Standup',
          ),
          displayName: 'Alice',
        );
        expect(url.host, 'jitsi.example.org');
        expect(url.path, '/conf_123');
        expect(url.fragment, contains('startWithVideoMuted=true'));
        expect(url.fragment, contains('userInfo.displayName='));
      },
    );

    test('startJitsiCall, findActiveJitsiCall, and endJitsiCall round-trip via homeserver', () async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(roomId: '!jitsi:hs.test', name: 'Voice Lounge');
      final client = await createTestClient(
        name: 'det_jitsi_rt',
        homeserver: hs,
        suppressStandardSync: false,
      );
      final room = client.getRoomById(RoomId('!jitsi:hs.test'))!;
      expect(findActiveJitsiCall(room), isNull);

      final started = await startJitsiCall(
        room,
        domain: 'https://meet.example.org/',
        audioOnly: true,
      );
      expect(started.domain, 'meet.example.org');
      expect(started.audioOnly, isTrue);

      await room.postLoad();
      final found = findActiveJitsiCall(room);
      expect(found, isNotNull);
      expect(found!.conferenceId, started.conferenceId);
      expect(found.domain, 'meet.example.org');

      await endJitsiCall(room, found);
      await room.postLoad();
      expect(findActiveJitsiCall(room), isNull);

      // Also verify URL-fallback parsing on legacy `m.widget` event
      await client.setRoomStateWithKey(room.id, 'm.widget', 'legacy_jitsi', {
        'type': 'm.jitsi',
        'url': 'https://legacy.jitsi.org/widget?confId=legacy_42',
        'name': 'Legacy Call',
      });
      await client.oneShotSync();
      await room.postLoad();
      final legacy = findActiveJitsiCall(room);
      expect(legacy?.conferenceId, 'legacy_42');
      expect(legacy?.domain, 'legacy.jitsi.org');
      expect(legacy?.name, 'Legacy Call');

      await disposeTestClient(client);
    });
  });
}
