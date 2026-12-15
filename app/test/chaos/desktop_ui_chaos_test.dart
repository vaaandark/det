import 'dart:async';
import 'dart:math' as math;

import 'package:det/core/accounts.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';
import 'chaos_helpers.dart';

void main() {
  group('Chaos / Desktop (Linux & Windows): Split-Pane, Keyboard & Pointer', () {
    for (final platform in const [
      TargetPlatform.linux,
      TargetPlatform.windows,
    ]) {
      testWidgets(
        '${platform.name} split-pane chaos: Ctrl+K, Alt+Arrows, mouse wheel, right-click, resize & hostile sync',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);

          const seed = 20261230;
          final rng = math.Random(seed + platform.index);
          final hs = MockMatrixHomeserver();
          hs.seedRoom(
            roomId: '!space_a:hs.test',
            name: 'Engineering Space',
            isSpace: true,
            spaceChildren: const [
              '!d0:hs.test',
              '!d1:hs.test',
              '!space_b:hs.test',
            ],
          );
          hs.seedRoom(
            roomId: '!space_b:hs.test',
            name: 'Cycle Space',
            isSpace: true,
            spaceChildren: const ['!space_a:hs.test', '!d2:hs.test'],
          );
          for (var i = 0; i < 30; i++) {
            hs.seedRoom(
              roomId: '!d$i:hs.test',
              name: 'Desk Room $i',
              notificationCount: i % 5 == 0 ? 3 : 0,
              messages: [
                {
                  'type': 'm.room.message',
                  'event_id': '\$init_${platform.name}_$i',
                  'sender': '@bob:hs.test',
                  'origin_server_ts': 1700000000000 + i * 1000,
                  'content': {
                    'msgtype': 'm.text',
                    'body': 'Initial message $i',
                    if (i % 4 == 0) 'formatted_body': 98765,
                  },
                },
              ],
            );
          }

          final ss = SlidingSyncController.instance;
          SlidingSyncController.clearCapabilityCache();
          ss.httpClientFactory = hs.createHttpClient;

          final client = (await tester.runAsync(() async {
            SharedPreferences.setMockInitialValues({});
            final c = await createTestClient(
              name: 'det_desktop_chaos_${platform.name}',
              homeserver: hs,
            );
            final ready = Completer<void>();
            void onChange() {
              if (ss.isSlidingSyncActive && !ready.isCompleted) {
                ready.complete();
              }
            }

            ss.addListener(onChange);
            try {
              await ss.attach(
                c,
                accountId: 'desk_${platform.name}',
                mode: SyncTransportMode.auto,
              );
              if (ss.isSlidingSyncActive && !ready.isCompleted) {
                ready.complete();
              }
              await ready.future.timeout(const Duration(seconds: 5));
            } finally {
              ss.removeListener(onChange);
            }
            ss.setOfflinePaused(true);
            return c;
          }))!;
          final settings = (await tester.runAsync(AppSettings.load))!;

          await pumpDetApp(
            tester,
            settings: settings,
            surfaceSize: const Size(1440, 900),
            home: RoomListPage(
              client: client,
              settings: settings,
              accounts: [
                Account(
                  id: 'desk_${platform.name}',
                  userId: hs.userId,
                  homeserver: hs.homeserverUri,
                ),
              ],
              activeAccountId: 'desk_${platform.name}',
              onSwitchAccount: (_) {},
              onAddAccount: () {},
            ),
          );
          await flushMatrixAsync(tester);

          // Select first visible room in split pane.
          await tester.tap(find.textContaining('Desk Room ').first);
          await flushMatrixAsync(tester);
          expect(find.byType(ChatPage), findsOneWidget);

          const desktopSizes = <Size>[
            Size(1440, 900),
            Size(1280, 800),
            Size(840, 720),
            Size(719, 600), // Below wide breakpoint while isDesktopUi == true
            Size(420, 520), // Narrow desktop window
            Size(1024, 768),
          ];

          for (var step = 0; step < 24; step++) {
            switch (rng.nextInt(7)) {
              case 0:
                // Alt+ArrowDown / Alt+ArrowUp rapid room cycling.
                await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
                await tester.sendKeyEvent(
                  rng.nextBool()
                      ? LogicalKeyboardKey.arrowDown
                      : LogicalKeyboardKey.arrowUp,
                );
                await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
                await tester.pump(const Duration(milliseconds: 120));
              case 1:
                // Ctrl+K Command Palette open, arrow navigation, Escape dismiss.
                await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
                await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
                await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
                await tester.pump(const Duration(milliseconds: 120));
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
                await tester.pump(const Duration(milliseconds: 60));
                await tester.sendKeyEvent(LogicalKeyboardKey.escape);
                await tester.pump(const Duration(milliseconds: 120));
              case 2:
                // Mouse wheel scroll over room list.
                final lists = find.byType(ListView);
                if (lists.evaluate().isNotEmpty) {
                  final center = tester.getCenter(lists.first);
                  final pointer = TestPointer(1, PointerDeviceKind.mouse);
                  await tester.sendEventToBinding(pointer.hover(center));
                  await tester.sendEventToBinding(
                    pointer.scroll(Offset(0, rng.nextBool() ? 180 : -180)),
                  );
                  for (var p = 0; p < 5; p++) {
                    await tester.pump(const Duration(milliseconds: 100));
                  }
                }
              case 3:
                // Right-click context menu on a visible room tile, then dismiss.
                final tiles = find.textContaining('Desk Room ');
                if (tiles.evaluate().isNotEmpty) {
                  final target = tiles.first;
                  final rect = tester.getRect(target);
                  final viewRect = Offset.zero & tester.view.physicalSize;
                  if (viewRect.contains(rect.center)) {
                    await tester.tapAt(rect.center, buttons: kSecondaryButton);
                    await tester.pump(const Duration(milliseconds: 120));
                    // Dismiss popup menu safely via Escape.
                    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
                    await tester.pump(const Duration(milliseconds: 120));
                  }
                }
              case 4:
                // Dynamic desktop window resize across single/split breakpoints.
                tester.view.physicalSize =
                    desktopSizes[rng.nextInt(desktopSizes.length)];
                await tester.pump(const Duration(milliseconds: 120));
                await tester.pump(const Duration(milliseconds: 120));
              case 5:
                // Inject hostile live sync message while split-pane is active.
                final rid = '!d${rng.nextInt(30)}:hs.test';
                hs.roomTimelines.putIfAbsent(rid, () => []).add({
                  'type': 'm.room.message',
                  'event_id': '\$desk_chaos_${platform.name}_$step',
                  'room_id': rid,
                  'sender': '@bob:hs.test',
                  'origin_server_ts': 1700001000000 + step * 1000,
                  'content': {
                    'msgtype': step % 3 == 0 ? 'm.image' : 'm.text',
                    'body': 'Desktop chaos $step',
                    if (step % 2 == 0) 'formatted_body': ['not-a-string'],
                    if (step % 3 == 0) 'info': {'w': 0, 'h': -5},
                  },
                });
                await tester.runAsync(() async {
                  client.suppressStandardSync = false;
                  await client.oneShotSync(timeout: Duration.zero);
                  client.suppressStandardSync = true;
                });
                await tester.pump(const Duration(milliseconds: 120));
              case 6:
                // Type in embedded ChatPage composer & send via Enter when wide.
                final chat = find.byType(ChatPage);
                if (chat.evaluate().isNotEmpty) {
                  final composerFields = find.descendant(
                    of: chat,
                    matching: find.byType(TextField),
                  );
                  if (composerFields.evaluate().isNotEmpty) {
                    await tester.enterText(
                      composerFields.last,
                      'Desk ping $step',
                    );
                    await tester.pump(const Duration(milliseconds: 80));
                    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
                    await tester.pump(const Duration(milliseconds: 80));
                  }
                }
            }

            expect(
              tester.takeException(),
              isNull,
              reason: 'platform=${platform.name} seed=$seed step=$step',
            );
            expectNoStrandedScrollIgnorePointer(
              tester,
              'desktop ${platform.name} step=$step',
            );
          }

          // Restore wide desktop size & verify embedded ChatPage works cleanly.
          tester.view.physicalSize = const Size(1440, 900);
          await tester.pump(const Duration(milliseconds: 120));
          await tester.tap(find.textContaining('Desk Room ').first);
          await flushMatrixAsync(tester);
          expect(find.byType(ChatPage), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Drain any fake DNS / debounce / SDK sync timers before teardown.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await clearTestToasts(tester);
          await tester.runAsync(() async {
            ss.httpClientFactory = DetProxy.createHttpClient;
            await ss.detach();
            await disposeTestClient(client);
            SlidingSyncController.clearCapabilityCache();
          });
          await tester.pump(const Duration(seconds: 6));
        },
      );
    }
  });
}
