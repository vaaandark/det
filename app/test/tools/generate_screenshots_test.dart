import 'dart:io';
import 'dart:ui' as ui;

import 'package:det/core/accounts.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/l10n/app_localizations.dart';
import 'package:det/l10n/l10n.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

Future<void> _loadRealFonts() async {
  Future<void> loadFamily(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      final file = File(path);
      if (file.existsSync()) {
        final bytes = await file.readAsBytes();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
    }
    await loader.load();
  }

  await loadFamily('Inter', const [
    'assets/fonts/Inter-Regular.ttf',
    'assets/fonts/Inter-SemiBold.ttf',
    'assets/fonts/Inter-Bold.ttf',
  ]);
  await loadFamily('DetCJK', const ['assets/fonts/NotoSansSC-400.ttf']);
  await loadFamily('DetEmoji', const ['assets/fonts/Twemoji.Mozilla.ttf']);
  // Map platform font names referenced in fallback chains & code blocks so
  // Flutter's headless test renderer never substitutes Ahem placeholder boxes.
  await loadFamily('Noto Color Emoji', const [
    'assets/fonts/Twemoji.Mozilla.ttf',
  ]);
  await loadFamily('Noto Sans SC', const ['assets/fonts/NotoSansSC-400.ttf']);
  for (final mono in const [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/ubuntu/UbuntuMono-R.ttf',
    'assets/fonts/Inter-Regular.ttf',
  ]) {
    if (File(mono).existsSync()) {
      await loadFamily('monospace', [mono]);
      break;
    }
  }

  // Locate MaterialIcons-Regular.otf from the active Flutter SDK.
  final flutterRoot =
      Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final candidates = <String>[
    '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    '${Platform.environment['HOME']}/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ];
  for (final candidate in candidates) {
    if (File(candidate).existsSync()) {
      await loadFamily('MaterialIcons', [candidate]);
      break;
    }
  }
}

MockMatrixHomeserver _seedShowcaseHomeserver() {
  final hs = MockMatrixHomeserver(
    userId: '@alice:example.org',
    displayName: 'Alice',
    homeserverUri: 'https://matrix.example.org',
  );
  final now = DateTime(2026, 12, 16, 14, 32).millisecondsSinceEpoch;

  hs.seedRoom(
    roomId: '!sp_eng:example.org',
    name: 'Engineering',
    isSpace: true,
    spaceChildren: const [
      '!det_dev:example.org',
      '!matrix_core:example.org',
      '!ops_alerts:example.org',
    ],
  );
  hs.seedRoom(
    roomId: '!sp_comm:example.org',
    name: 'Community',
    isSpace: true,
    spaceChildren: const ['!design:example.org'],
  );

  hs.seedRoom(
    roomId: '!det_dev:example.org',
    name: 'det-dev',
    encrypted: true,
    messages: [
      {
        'type': 'm.room.message',
        'event_id': r'$s1',
        'sender': '@bob:example.org',
        'origin_server_ts': now - 18 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body': 'MSC4186 Sliding Sync 跑起来确实快了不少，冷启动秒开 🚀',
        },
      },
      {
        'type': 'm.room.message',
        'event_id': r'$s2',
        'sender': '@alice:example.org',
        'origin_server_ts': now - 15 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body':
              '刚把 `TimelineReactionIndex` 和 SQLite WAL 也上了，200 条消息滚起来顺滑很多：\n'
              '```dart\n'
              'final index = TimelineReactionIndex.fromTimeline(timeline);\n'
              'await configureDetDatabasePragmas(db); // WAL + NORMAL\n'
              '```',
        },
      },
      {
        'type': 'm.room.message',
        'event_id': r'$s3',
        'sender': '@carol:example.org',
        'origin_server_ts': now - 9 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body':
              '> <@alice:example.org> 刚把 TimelineReactionIndex 和 SQLite WAL 也上了\n\n'
              '实测 Android 和 Windows 端都稳，**双向 vodozemac E2EE** 互操作也全绿了！',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$s2'},
          },
        },
      },
      {
        'type': 'm.room.message',
        'event_id': r'$s4',
        'sender': '@alice:example.org',
        'origin_server_ts': now - 3 * 60000,
        'content': {'msgtype': 'm.text', 'body': '四端混沌测试和发布门禁也都接好了，准备发新版本 ✨'},
      },
      {
        'type': 'm.reaction',
        'event_id': r'$rx1',
        'sender': '@bob:example.org',
        'origin_server_ts': now - 2 * 60000,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$s2',
            'key': '🔥',
          },
        },
      },
      {
        'type': 'm.reaction',
        'event_id': r'$rx2',
        'sender': '@carol:example.org',
        'origin_server_ts': now - 2 * 60000 + 1000,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$s2',
            'key': '🔥',
          },
        },
      },
      {
        'type': 'm.reaction',
        'event_id': r'$rx3',
        'sender': '@alice:example.org',
        'origin_server_ts': now - 2 * 60000 + 2000,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$s2',
            'key': '👍',
          },
        },
      },
      {
        'type': 'm.reaction',
        'event_id': r'$rx4',
        'sender': '@bob:example.org',
        'origin_server_ts': now - 60000,
        'content': {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': r'$s4',
            'key': '🎉',
          },
        },
      },
    ],
  );

  hs.seedRoom(
    roomId: '!dm_bob:example.org',
    name: 'Bob',
    isDm: true,
    encrypted: true,
    notificationCount: 2,
    messages: [
      {
        'type': 'm.room.message',
        'event_id': r'$dm1',
        'sender': '@bob:example.org',
        'origin_server_ts': now - 5 * 60000,
        'content': {'msgtype': 'm.text', 'body': '新版本发了记得喊我试一下手机端 👋'},
      },
    ],
  );

  hs.seedRoom(
    roomId: '!matrix_core:example.org',
    name: 'Matrix Core',
    encrypted: true,
    messages: [
      {
        'type': 'm.room.message',
        'event_id': r'$mc1',
        'sender': '@dave:example.org',
        'origin_server_ts': now - 28 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body': 'Synapse MSC4186 stateless schema check passed.',
        },
      },
    ],
  );

  hs.seedRoom(
    roomId: '!ops_alerts:example.org',
    name: 'Release CI',
    notificationCount: 1,
    highlightCount: 1,
    messages: [
      {
        'type': 'm.room.message',
        'event_id': r'$op1',
        'sender': '@ci-bot:example.org',
        'origin_server_ts': now - 42 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body': 'All 4 platform builds + SLSA attestations green.',
        },
      },
    ],
  );

  hs.seedRoom(
    roomId: '!design:example.org',
    name: 'Design & Themes',
    messages: [
      {
        'type': 'm.room.message',
        'event_id': r'$ds1',
        'sender': '@eve:example.org',
        'origin_server_ts': now - 90 * 60000,
        'content': {
          'msgtype': 'm.text',
          'body': 'Lime & Graphite dark palette contrast looks super clean.',
        },
      },
    ],
  );

  void seedMembers(String roomId, Map<String, String> members) {
    final list = hs.roomState.putIfAbsent(roomId, () => []);
    var idx = 0;
    for (final entry in members.entries) {
      list.add({
        'type': 'm.room.member',
        'state_key': entry.key,
        'event_id': '\$mem_${roomId.hashCode}_${idx++}',
        'sender': entry.key,
        'origin_server_ts': now - 3600000,
        'content': {'membership': 'join', 'displayname': entry.value},
      });
    }
  }

  seedMembers('!det_dev:example.org', const {
    '@bob:example.org': 'Bob',
    '@carol:example.org': 'Carol',
  });
  seedMembers('!dm_bob:example.org', const {'@bob:example.org': 'Bob'});
  seedMembers('!matrix_core:example.org', const {'@dave:example.org': 'Dave'});
  seedMembers('!ops_alerts:example.org', const {
    '@ci-bot:example.org': 'CI Bot',
  });
  seedMembers('!design:example.org', const {'@eve:example.org': 'Eve'});

  return hs;
}

Future<void> _saveScreenshot(
  WidgetTester tester,
  String relativePath,
  GlobalKey boundaryKey,
) async {
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final outFile = File(relativePath);
    outFile.parent.createSync(recursive: true);
    await outFile.writeAsBytes(byteData!.buffer.asUint8List());
  });
}

void main() {
  testWidgets(
    'Generate README showcase screenshots',
    skip: Platform.environment['DET_GENERATE_SCREENSHOTS'] != '1',
    (tester) async {
      await tester.runAsync(_loadRealFonts);
      final hs = _seedShowcaseHomeserver();
      final client = (await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        return createTestClient(name: 'det_screenshots', homeserver: hs);
      }))!;
      final settings = (await tester.runAsync(AppSettings.load))!;

      final accounts = [
        Account(
          id: 'showcase',
          userId: hs.userId,
          homeserver: hs.homeserverUri,
        ),
      ];

      Future<void> captureDesktop(
        String filename,
        Brightness brightness,
        DetThemeId themeId,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        final key = GlobalKey();
        tester.view.devicePixelRatio = 1.5;
        tester.view.physicalSize = const Size(1240 * 1.5, 780 * 1.5);

        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: AppSettingsScope(
              settings: settings,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: const Locale('zh'),
                localizationsDelegates: detLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                theme: DetTheme.build(
                  themeId,
                  brightness,
                  platform: TargetPlatform.linux,
                ),
                home: RoomListPage(
                  client: client,
                  settings: settings,
                  accounts: accounts,
                  activeAccountId: 'showcase',
                  onSwitchAccount: (_) {},
                  onAddAccount: () {},
                ),
              ),
            ),
          ),
        );
        await flushMatrixAsync(tester, rounds: 4);
        await tester.tap(find.text('det-dev').first);
        await flushMatrixAsync(tester, rounds: 5);
        await tester.pump(const Duration(milliseconds: 250));
        await _saveScreenshot(tester, '../docs/screenshots/$filename', key);
      }

      await captureDesktop(
        'desktop-light.png',
        Brightness.light,
        DetThemeId.lime,
      );
      await captureDesktop(
        'desktop-dark.png',
        Brightness.dark,
        DetThemeId.lime,
      );

      // Mobile screenshots (RoomList + ChatPage).
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
      final mobileKey = GlobalKey();

      await tester.pumpWidget(
        RepaintBoundary(
          key: mobileKey,
          child: AppSettingsScope(
            settings: settings,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: const Locale('zh'),
              localizationsDelegates: detLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: DetTheme.build(
                DetThemeId.lime,
                Brightness.light,
                platform: TargetPlatform.android,
              ),
              home: RoomListPage(
                client: client,
                settings: settings,
                accounts: accounts,
                activeAccountId: 'showcase',
                onSwitchAccount: (_) {},
                onAddAccount: () {},
              ),
            ),
          ),
        ),
      );
      await flushMatrixAsync(tester, rounds: 4);
      await _saveScreenshot(
        tester,
        '../docs/screenshots/mobile-rooms.png',
        mobileKey,
      );

      await tester.tap(find.text('det-dev').first);
      await flushMatrixAsync(tester, rounds: 5);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ChatPage), findsOneWidget);
      await _saveScreenshot(
        tester,
        '../docs/screenshots/mobile-chat.png',
        mobileKey,
      );

      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await clearTestToasts(tester);
      await tester.runAsync(() => disposeTestClient(client));
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
