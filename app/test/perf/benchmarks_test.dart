import 'dart:io';

import 'package:det/core/accounts.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/emoji_data.dart';
import 'package:det/features/chat/live_location_service.dart';
import 'package:det/features/chat/url_preview.dart';
import 'package:det/features/rooms/command_palette.dart';
import 'package:det/features/rooms/room_list_controller.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/features/search/search_page.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

class _PerfMetric {
  const _PerfMetric({
    required this.name,
    required this.measuredMs,
    required this.budgetMs,
    this.detail = '',
  });

  final String name;
  final double measuredMs;
  final double budgetMs;
  final String detail;
}

double _measureP95Ms({
  required int warmup,
  required int iterations,
  required void Function() action,
}) {
  for (var i = 0; i < warmup; i++) {
    action();
  }
  final samples = List<int>.filled(iterations, 0);
  final sw = Stopwatch();
  for (var i = 0; i < iterations; i++) {
    sw
      ..reset()
      ..start();
    action();
    sw.stop();
    samples[i] = sw.elapsedMicroseconds;
  }
  samples.sort();
  final idx = ((samples.length - 1) * 0.95).round();
  return samples[idx] / 1000.0;
}

void main() {
  final recorded = <_PerfMetric>[];

  tearDownAll(() {
    if (recorded.isEmpty) return;
    final buf = StringBuffer()
      ..writeln()
      ..writeln('### det Engine & UI Scale Performance Benchmarks')
      ..writeln()
      ..writeln('| Benchmark | Measured (ms) | Budget (ms) | Notes |')
      ..writeln('| --- | ---: | ---: | --- |');
    for (final m in recorded) {
      buf.writeln(
        '| ${m.name} | **${m.measuredMs.toStringAsFixed(2)}** | '
        '${m.budgetMs.toStringAsFixed(0)} | ${m.detail} |',
      );
    }
    // ignore: avoid_print
    print(buf.toString());

    final summaryPath = Platform.environment['DET_PERF_SUMMARY_PATH'];
    if (summaryPath != null && summaryPath.isNotEmpty) {
      File(summaryPath).writeAsStringSync('\n$buf\n', mode: FileMode.append);
    }
  });

  test('Engine hot paths: EmojiCatalog search, URL preview HTML parse, timeline search, beacon collapse, reaction aggregation', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    // 1. EmojiCatalog search across full 1,900+ Twemoji dataset (EN + ZH)
    final catalog = await EmojiCatalog.load();
    final emojiP95 = _measureP95Ms(
      warmup: 10,
      iterations: 60,
      action: () {
        catalog.search('smile').length;
        catalog.search('fire').length;
        catalog.search('心').length;
        catalog.search('flag').length;
      },
    );
    recorded.add(
      _PerfMetric(
        name: 'EmojiCatalog.search (4 EN/ZH queries over full Twemoji catalog)',
        measuredMs: emojiP95,
        budgetMs: 30,
        detail: 'p95 / 4 queries',
      ),
    );
    expect(emojiP95, lessThan(30));

    // 2. URL Preview HTML parsing on a realistic 150 KB web page head
    final padding = '<!-- ${'x' * 1000} -->\n' * 140;
    final bigHtml =
        '<!doctype html><html><head>'
        '$padding'
        '<meta property="og:site_name" content="Matrix.org">'
        '<meta property="og:title" content="MSC4186 Simplified Sliding Sync">'
        '<meta property="og:description" content="Fast incremental sync for Matrix clients.">'
        '<meta property="og:image" content="https://matrix.org/card.png">'
        '</head><body></body></html>';
    final pageUri = Uri.parse('https://matrix.org/blog/sliding-sync');
    final previewP95 = _measureP95Ms(
      warmup: 5,
      iterations: 40,
      action: () {
        final data = parseHtmlLinkPreview(pageUri, bigHtml);
        if (data == null || data.title == null) {
          throw StateError('Expected parsed OG preview');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name: 'parseHtmlLinkPreview (~150 KB HTML head)',
        measuredMs: previewP95,
        budgetMs: 50,
        detail: 'p95 / parse',
      ),
    );
    expect(previewP95, lessThan(50));

    // 3. Local E2EE timeline search over 1,000 events + live beacon collapse (500) + reaction aggregation (200)
    final hs = MockMatrixHomeserver();
    hs.seedRoom(roomId: '!perf_tl:hs.test', name: 'Perf Timeline');
    final client = await createTestClient(
      name: 'det_perf_engine',
      homeserver: hs,
    );
    final room = client.getRoomById(RoomId('!perf_tl:hs.test'))!;
    final syntheticEvents = <Event>[
      for (var i = 0; i < 800; i++)
        Event.fromJson({
          'type': 'm.room.message',
          'event_id': '\$msg_$i',
          'room_id': '!perf_tl:hs.test',
          'sender': i.isEven ? '@bob:hs.test' : '@alice:hs.test',
          'origin_server_ts': 1700001000000 - i * 1000,
          'content': {
            'msgtype': 'm.text',
            'body': i % 40 == 0
                ? 'Deployment milestone #$i ready for release'
                : 'Regular chat message number $i in room',
          },
        }, room),
      for (var i = 0; i < 200; i++)
        Event.fromJson({
          'type': 'm.reaction',
          'event_id': '\$react_$i',
          'room_id': '!perf_tl:hs.test',
          'sender': '@user_${i % 40}:hs.test',
          'origin_server_ts': 1700002000000 + i * 100,
          'content': {
            'm.relates_to': {
              'rel_type': RelationshipTypes.reaction,
              'event_id': r'$msg_0',
              'key': const ['👍', '🔥', '🎉', '❤️'][i % 4],
            },
          },
        }, room),
    ];
    final timeline = await room.getTimeline();
    timeline.events.addAll(syntheticEvents);

    final searchP95 = _measureP95Ms(
      warmup: 5,
      iterations: 30,
      action: () {
        final hits = searchTimelineLocally(timeline, 'milestone');
        if (hits.length != 20) {
          throw StateError('Expected 20 search hits, got ${hits.length}');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name:
            'searchTimelineLocally (${timeline.events.length} timeline events)',
        measuredMs: searchP95,
        budgetMs: 80,
        detail: 'p95 / scan',
      ),
    );
    expect(searchP95, lessThan(80));

    final targetEvent = timeline.events.firstWhere(
      (e) => e.eventId == r'$msg_0',
    );
    final reactionP95 = _measureP95Ms(
      warmup: 5,
      iterations: 40,
      action: () {
        final summary = summarizeReactions(
          targetEvent: targetEvent,
          timeline: timeline,
          myUserId: '@alice:hs.test',
        );
        if (summary.length != 4) {
          throw StateError('Expected 4 reaction buckets');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name:
            'summarizeReactions (200 reactions in ${timeline.events.length}-event timeline)',
        measuredMs: reactionP95,
        budgetMs: 40,
        detail: 'p95 / target',
      ),
    );
    expect(reactionP95, lessThan(40));

    final reactionIndex = TimelineReactionIndex.fromTimeline(timeline);
    final viewportEvents = timeline.events.take(20).toList(growable: false);
    final indexedViewportP95 = _measureP95Ms(
      warmup: 5,
      iterations: 60,
      action: () {
        var totalBuckets = 0;
        for (final rowEvent in viewportEvents) {
          totalBuckets += summarizeReactions(
            targetEvent: rowEvent,
            timeline: timeline,
            myUserId: '@alice:hs.test',
            reactionIndex: reactionIndex,
          ).length;
        }
        if (totalBuckets != 4) {
          throw StateError('Expected 4 total reaction buckets');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name: 'summarizeReactions w/ TimelineReactionIndex (20 viewport rows / 1000-event timeline)',
        measuredMs: indexedViewportP95,
        budgetMs: 10,
        detail: 'p95 / 20 rows',
      ),
    );
    expect(indexedViewportP95, lessThan(10));

    // Space graph membership & unread scan across 10 nested Spaces + 200 rooms
    final spaceHs = MockMatrixHomeserver();
    for (var s = 0; s < 10; s++) {
      spaceHs.seedRoom(
        roomId: '!sp_$s:hs.test',
        name: 'Space $s',
        isSpace: true,
        spaceChildren: [
          for (var r = s * 20; r < (s + 1) * 20; r++) '!sr_$r:hs.test',
          if (s < 9) '!sp_${s + 1}:hs.test',
        ],
      );
    }
    for (var r = 0; r < 200; r++) {
      spaceHs.seedRoom(
        roomId: '!sr_$r:hs.test',
        name: 'Space Room $r',
        notificationCount: r % 15 == 0 ? 2 : 0,
      );
    }
    final spaceClient = await createTestClient(
      name: 'det_perf_spaces',
      homeserver: spaceHs,
    );
    final roomCtrl = RoomListController(spaceClient);
    roomCtrl.selectSpace('!sp_0:hs.test');
    final spaceP95 = _measureP95Ms(
      warmup: 5,
      iterations: 40,
      action: () {
        final visible = roomCtrl.visibleRooms();
        if (visible.length != 200) {
          throw StateError('Expected 200 rooms in root space');
        }
        var unreadSpaces = 0;
        for (final sp in roomCtrl.spaces) {
          if (roomCtrl.spaceHasUnread(sp)) unreadSpaces++;
        }
        if (unreadSpaces == 0) {
          throw StateError('Expected unread spaces');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name: 'RoomListController visibleRooms + spaceHasUnread (10 nested Spaces, 200 rooms)',
        measuredMs: spaceP95,
        budgetMs: 25,
        detail: 'p95 / full rebuild',
      ),
    );
    expect(spaceP95, lessThan(25));
    roomCtrl.dispose();
    await disposeTestClient(spaceClient);

    final beacons = <Event>[
      for (var i = 0; i < 500; i++)
        Event.fromJson({
          'type': kBeaconEventType,
          'event_id': '\$b_$i',
          'sender': '@bob:hs.test',
          'origin_server_ts': 1700002000000 - i * 1000,
          'content': buildBeaconLocationContent(
            beaconInfoEventId: '\$session_${i % 5}',
            latitude: 37.7 + i * 0.0001,
            longitude: -122.4,
          ),
        }, room),
    ];
    final beaconP95 = _measureP95Ms(
      warmup: 5,
      iterations: 60,
      action: () {
        final collapsed = collapseLiveBeacons(beacons);
        if (collapsed.length != 5) {
          throw StateError('Expected 5 collapsed sessions');
        }
      },
    );
    recorded.add(
      _PerfMetric(
        name: 'collapseLiveBeacons (500 MSC3672 beacon updates -> 5 sessions)',
        measuredMs: beaconP95,
        budgetMs: 15,
        detail: 'p95 / collapse',
      ),
    );
    expect(beaconP95, lessThan(15));

    timeline.cancelSubscriptions();
    await disposeTestClient(client);
  });

  testWidgets(
    'UI Scale Benchmark: RoomListPage @ 120 rooms (initial build, live search filter, unread toggle) & CommandPalette fuzzy search',
    (tester) async {
      final hs = MockMatrixHomeserver();
      for (var i = 0; i < 120; i++) {
        hs.seedRoom(
          roomId: '!scale_$i:hs.test',
          name: 'Scale Room ${i.toString().padLeft(3, '0')}',
          isDm: i < 25,
          encrypted: i % 3 == 0,
          notificationCount: i % 4 == 0 ? (i % 9) + 1 : 0,
          messages: [
            {
              'type': 'm.room.message',
              'event_id': '\$sl_$i',
              'room_id': '!scale_$i:hs.test',
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700000000000 + i * 60000,
              'content': {
                'msgtype': 'm.text',
                'body': 'Latest preview message in room $i',
              },
            },
          ],
        );
      }

      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return createTestClient(name: 'det_perf_rooms_120', homeserver: hs);
      }))!;
      final settings = (await tester.runAsync(AppSettings.load))!;

      // 1. Initial RoomListPage mount & first settle at 120 rooms
      final mountSw = Stopwatch()..start();
      await pumpDetApp(
        tester,
        settings: settings,
        surfaceSize: kDesktopViewport,
        home: RoomListPage(
          client: client,
          settings: settings,
          accounts: [
            Account(
              id: 'default',
              userId: hs.userId,
              homeserver: hs.homeserverUri,
            ),
          ],
          activeAccountId: 'default',
          onSwitchAccount: (_) {},
          onAddAccount: () {},
        ),
      );
      await tester.pump();
      mountSw.stop();
      final mountMs = mountSw.elapsedMicroseconds / 1000.0;
      recorded.add(
        _PerfMetric(
          name: 'RoomListPage initial build (120 rooms, Desktop)',
          measuredMs: mountMs,
          budgetMs: 2500,
          detail: 'wall mount + first frame',
        ),
      );
      expect(mountMs, lessThan(2500));

      // 2. Live search filter latency over 120 rooms
      final filterSw = Stopwatch()..start();
      await tester.enterText(find.byType(TextField).first, 'Room 119');
      await tester.pump();
      filterSw.stop();
      final filterMs = filterSw.elapsedMicroseconds / 1000.0;
      expect(find.text('Scale Room 119'), findsWidgets);
      recorded.add(
        _PerfMetric(
          name: 'RoomListPage live search filter (120 rooms)',
          measuredMs: filterMs,
          budgetMs: 600,
          detail: 'enterText + rebuild frame',
        ),
      );
      expect(filterMs, lessThan(600));

      // Clear search & measure Unread filter toggle
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      final unreadSw = Stopwatch()..start();
      await tester.tap(find.text('Unread').first);
      await tester.pump();
      unreadSw.stop();
      final unreadMs = unreadSw.elapsedMicroseconds / 1000.0;
      recorded.add(
        _PerfMetric(
          name: 'RoomListPage Unread filter toggle (120 rooms)',
          measuredMs: unreadMs,
          budgetMs: 600,
          detail: 'tap + rebuild frame',
        ),
      );
      expect(unreadMs, lessThan(600));

      // 3. CommandPalette fuzzy search over 120 rooms
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () => showCommandPalette(
                  context: ctx,
                  client: client,
                  rooms: client.rooms,
                ),
                child: const Text('Palette'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Palette'));
      await tester.pumpAndSettle();
      final palSw = Stopwatch()..start();
      await tester.enterText(find.byType(TextField).first, 'Room 042');
      await tester.pump();
      palSw.stop();
      final palMs = palSw.elapsedMicroseconds / 1000.0;
      expect(find.text('Scale Room 042'), findsOneWidget);
      recorded.add(
        _PerfMetric(
          name: 'CommandPalette fuzzy filter (120 rooms)',
          measuredMs: palMs,
          budgetMs: 500,
          detail: 'fuzzy rank + rebuild',
        ),
      );
      expect(palMs, lessThan(500));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );

  testWidgets(
    'UI Scale Benchmark: ChatPage @ 200 rich timeline events (mount, scroll fling, MarkdownText batch, composer autocomplete)',
    (tester) async {
      final hs = MockMatrixHomeserver();
      hs.seedRoom(
        roomId: '!chat_scale:hs.test',
        name: 'Deep Timeline',
        messages: [
          for (var i = 0; i < 200; i++)
            {
              'type': 'm.room.message',
              'event_id': '\$ct_$i',
              'room_id': '!chat_scale:hs.test',
              'sender': i.isEven ? '@bob:hs.test' : '@alice:hs.test',
              'origin_server_ts': 1700000000000 + i * 5000,
              'content': {
                'msgtype': 'm.text',
                'body': i % 10 == 0
                    ? '### Update $i\nCheck **bold**, `inline_code()`, ||spoiler|| and [docs](https://localhost/docs/$i)'
                    : (i % 7 == 0
                          ? '🎉'
                          : 'Timeline message #$i with @alice:hs.test mention'),
              },
            },
        ],
      );

      final client = (await tester.runAsync(
        () => createTestClient(name: 'det_perf_chat_200', homeserver: hs),
      ))!;
      final room = client.getRoomById(RoomId('!chat_scale:hs.test'))!;

      // 1. ChatPage mount + timeline bind at 200 events
      final mountSw = Stopwatch()..start();
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: ChatPage(room: room),
      );
      await flushMatrixAsync(tester);
      mountSw.stop();
      final chatMountMs = mountSw.elapsedMicroseconds / 1000.0;
      recorded.add(
        _PerfMetric(
          name: 'ChatPage mount + render (200 mixed timeline events)',
          measuredMs: chatMountMs,
          budgetMs: 3000,
          detail: 'mount + timeline bind',
        ),
      );
      expect(chatMountMs, lessThan(3000));

      // 2. Scroll fling through timeline
      final listFinder = find.byType(ListView).first;
      final scrollSw = Stopwatch()..start();
      for (var step = 0; step < 5; step++) {
        await tester.drag(listFinder, const Offset(0, 420));
        await tester.pump(const Duration(milliseconds: 16));
      }
      scrollSw.stop();
      final scrollMs = scrollSw.elapsedMicroseconds / 1000.0;
      recorded.add(
        _PerfMetric(
          name: 'ChatPage 5x scroll drag frames (200 events)',
          measuredMs: scrollMs,
          budgetMs: 1200,
          detail: '5 drags + 16ms frames',
        ),
      );
      expect(scrollMs, lessThan(1200));

      // 3. Composer slash-command autocomplete trigger latency
      final composer = find.byType(TextField).last;
      final acSw = Stopwatch()..start();
      await tester.enterText(composer, '/sh');
      await tester.pump();
      acSw.stop();
      final acMs = acSw.elapsedMicroseconds / 1000.0;
      expect(find.byType(ComposerAutocompleteBar), findsOneWidget);
      recorded.add(
        _PerfMetric(
          name: 'ChatPage composer autocomplete trigger (/sh)',
          measuredMs: acMs,
          budgetMs: 500,
          detail: 'input + popup frame',
        ),
      );
      expect(acMs, lessThan(500));

      // 4. MarkdownText rich batch build (50 complex messages in one ScrollView)
      final mdSw = Stopwatch()..start();
      await pumpDetApp(
        tester,
        surfaceSize: kDesktopViewport,
        home: Scaffold(
          body: ListView.builder(
            itemCount: 50,
            itemBuilder: (_, i) => MarkdownText(
              text:
                  '### Block $i\n'
                  '> Quoted line with **bold**, *italic*, ~~strike~~, `code`\n'
                  '```dart\nfinal x = $i * 2;\n```\n'
                  'Ping @alice:hs.test ||hidden|| https://example.org/$i',
            ),
          ),
        ),
      );
      await tester.pump();
      mdSw.stop();
      final mdMs = mdSw.elapsedMicroseconds / 1000.0;
      recorded.add(
        _PerfMetric(
          name: 'MarkdownText rich batch render (50 complex MD blocks)',
          measuredMs: mdMs,
          budgetMs: 1200,
          detail: 'headings/code/spoiler/links',
        ),
      );
      expect(mdMs, lessThan(1200));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
    },
  );
}
