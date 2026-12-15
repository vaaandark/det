import 'dart:async';
import 'dart:math' as math;

import 'package:det/core/accounts.dart';
import 'package:det/core/notifications.dart';
import 'package:det/core/proxy_config.dart';
import 'package:det/core/settings.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';
import 'chaos_helpers.dart';

void main() {
  group('Chaos / Monkey: Mobile RoomListPage & Navigation Resilience', () {
    testWidgets(
      'Monkey tour across 1, 3, 29, 30 rooms under Sliding Sync never deadlocks taps or throws',
      (tester) async {
        const seed = 20261223;
        final rng = math.Random(seed);

        for (final roomCount in const [1, 3, 29, 30]) {
          final hs = MockMatrixHomeserver();
          for (var i = 0; i < roomCount; i++) {
            hs.seedRoom(
              roomId: '!m_${roomCount}_$i:hs.test',
              name: 'Room $i',
              notificationCount: i % 4 == 0 ? 2 : 0,
            );
          }

          final ss = SlidingSyncController.instance;
          SlidingSyncController.clearCapabilityCache();
          ss.httpClientFactory = hs.createHttpClient;

          final client = (await tester.runAsync(() async {
            SharedPreferences.setMockInitialValues({});
            final c = await createTestClient(
              name: 'det_monkey_count_$roomCount',
              homeserver: hs,
            );
            final ready = Completer<void>();
            void onChange() {
              if (ss.isSlidingSyncActive &&
                  ss.totalRoomsCount == roomCount &&
                  !ready.isCompleted) {
                ready.complete();
              }
            }

            ss.addListener(onChange);
            try {
              await ss.attach(
                c,
                accountId: 'monkey_$roomCount',
                mode: SyncTransportMode.auto,
              );
              if (ss.isSlidingSyncActive &&
                  ss.totalRoomsCount == roomCount &&
                  !ready.isCompleted) {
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
            surfaceSize: kMobileViewport,
            home: RoomListPage(
              client: client,
              settings: settings,
              accounts: [
                Account(
                  id: 'monkey_$roomCount',
                  userId: hs.userId,
                  homeserver: hs.homeserverUri,
                ),
              ],
              activeAccountId: 'monkey_$roomCount',
              onSwitchAccount: (_) {},
              onAddAccount: () {},
            ),
          );
          await flushMatrixAsync(tester);

          // Random scrolls, overscrolls, flings, and filter toggles.
          for (var step = 0; step < 8; step++) {
            final listFinder = find.byType(ListView).last;
            final dy = (rng.nextBool() ? -1 : 1) * (80.0 + rng.nextInt(260));
            if (step.isEven) {
              await tester.fling(listFinder, Offset(0, dy), 900);
            } else {
              await tester.drag(listFinder, Offset(0, dy));
            }
            for (var p = 0; p < 8; p++) {
              await tester.pump(const Duration(milliseconds: 120));
            }
            expect(
              tester.takeException(),
              isNull,
              reason: 'seed=$seed roomCount=$roomCount step=$step',
            );
            expectNoStrandedScrollIgnorePointer(
              tester,
              'roomCount=$roomCount step=$step',
            );
          }

          // After chaotic scrolling, tapping an onscreen visible room MUST open ChatPage.
          final listRect = tester.getRect(find.byType(ListView).last);
          final candidates = find.textContaining('Room ').evaluate().where((e) {
            final ro = e.renderObject;
            if (ro is! RenderBox || !ro.hasSize) return false;
            final center = ro.localToGlobal(ro.size.center(Offset.zero));
            return center.dy > listRect.top + 16 &&
                center.dy < listRect.bottom - 16;
          }).toList();
          expect(
            candidates,
            isNotEmpty,
            reason:
                'roomCount=$roomCount had no visible room tiles inside viewport',
          );
          await tester.tap(
            find.byElementPredicate((el) => el == candidates.first),
          );
          await flushMatrixAsync(tester);
          expect(
            find.byType(ChatPage),
            findsOneWidget,
            reason: 'roomCount=$roomCount failed to open ChatPage after scroll',
          );
          expect(tester.takeException(), isNull);

          // Pop back to RoomListPage and verify it is still interactive.
          final nav = tester.state<NavigatorState>(
            find.byType(Navigator).first,
          );
          nav.pop();
          await flushMatrixAsync(tester);
          expect(find.byType(RoomListPage), findsOneWidget);
          expectNoStrandedScrollIgnorePointer(
            tester,
            'roomCount=$roomCount after pop',
          );

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await clearTestToasts(tester);
          await tester.runAsync(() async {
            ss.httpClientFactory = DetProxy.createHttpClient;
            await ss.detach();
            await disposeTestClient(client);
            SlidingSyncController.clearCapabilityCache();
          });
        }
      },
    );

    testWidgets(
      'Monkey tour with live sync mutations, search fuzzing, and viewport resizing (320px <-> 1280px)',
      (tester) async {
        const seed = 20261224;
        final rng = math.Random(seed);
        final hs = MockMatrixHomeserver();
        hs.seedRoom(
          roomId: '!sp1:hs.test',
          name: 'Ops Space',
          isSpace: true,
          spaceChildren: const ['!r0:hs.test'],
        );
        for (var i = 0; i < 12; i++) {
          hs.seedRoom(
            roomId: '!r$i:hs.test',
            name: 'Channel $i',
            notificationCount: i % 3 == 0 ? 1 : 0,
          );
        }

        final client = (await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          return createTestClient(name: 'det_monkey_resize', homeserver: hs);
        }))!;
        final settings = (await tester.runAsync(AppSettings.load))!;

        await pumpDetApp(
          tester,
          settings: settings,
          surfaceSize: const Size(320, 568), // Tiny mobile screen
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
        await flushMatrixAsync(tester);

        const viewports = <Size>[
          Size(320, 568),
          Size(390, 844),
          Size(1280, 800),
          Size(360, 740),
        ];
        const queries = <String>[
          'Channel',
          '🔥',
          '[invalid(regex*',
          'zzz_no_match',
          '',
        ];

        for (var step = 0; step < 24; step++) {
          switch (rng.nextInt(6)) {
            case 0:
              // Resize viewport dynamically (phone <-> desktop/foldable)
              tester.view.physicalSize =
                  viewports[rng.nextInt(viewports.length)];
              await tester.pump(const Duration(milliseconds: 120));
              await tester.pump(const Duration(milliseconds: 120));
            case 1:
              // Type random search query
              final fields = find.byType(TextField);
              if (fields.evaluate().isNotEmpty) {
                await tester.enterText(
                  fields.first,
                  queries[rng.nextInt(queries.length)],
                );
                await tester.pump(const Duration(milliseconds: 120));
              }
            case 2:
              // Toggle a filter chip if visible
              final unread = find.text('Unread');
              if (unread.evaluate().isNotEmpty) {
                await tester.tap(unread.first);
                await tester.pump(const Duration(milliseconds: 120));
              }
            case 3:
              // Scroll the room list
              final lists = find.byType(ListView);
              if (lists.evaluate().isNotEmpty) {
                await tester.drag(
                  lists.last,
                  Offset(0, rng.nextBool() ? -140 : 140),
                );
                for (var p = 0; p < 6; p++) {
                  await tester.pump(const Duration(milliseconds: 120));
                }
              }
            case 4:
              // Inject a live Matrix message mid-interaction & sync
              final targetId = '!r${rng.nextInt(12)}:hs.test';
              hs.roomTimelines.putIfAbsent(targetId, () => []).add({
                'type': 'm.room.message',
                'event_id': '\$chaos_msg_$step',
                'room_id': targetId,
                'sender': '@bob:hs.test',
                'origin_server_ts': 1700000100000 + step * 1000,
                'content': {
                  'msgtype': 'm.text',
                  'body': 'Chaos ping $step',
                  // Deliberately hostile non-String formatted_body on every 3rd msg
                  if (step % 3 == 0) 'formatted_body': 12345,
                },
              });
              await tester.runAsync(() async {
                client.suppressStandardSync = false;
                await client.oneShotSync(timeout: Duration.zero);
                client.suppressStandardSync = true;
              });
              await tester.pump(const Duration(milliseconds: 120));
            case 5:
              // Clear search so tiles stay accessible
              final fields = find.byType(TextField);
              if (fields.evaluate().isNotEmpty) {
                await tester.enterText(fields.first, '');
                await tester.pump(const Duration(milliseconds: 120));
              }
          }
          expect(
            tester.takeException(),
            isNull,
            reason: 'seed=$seed resize/monkey step=$step',
          );
          expectNoStrandedScrollIgnorePointer(tester, 'resize step=$step');
        }

        // Reset to mobile & confirm tapping a room still navigates cleanly.
        tester.view.physicalSize = kMobileViewport;
        await tester.pump(const Duration(milliseconds: 120));
        final fields = find.byType(TextField);
        if (fields.evaluate().isNotEmpty) {
          await tester.enterText(fields.first, '');
          await tester.pump(const Duration(milliseconds: 120));
        }
        // Clear any active filter chip
        final clearBtn = find.text('Clear filter');
        if (clearBtn.evaluate().isNotEmpty) {
          await tester.tap(clearBtn.first);
          await tester.pump(const Duration(milliseconds: 120));
        }
        final anyChannel = find.textContaining('Channel ');
        if (anyChannel.evaluate().isNotEmpty) {
          await tester.tap(anyChannel.first);
          await flushMatrixAsync(tester);
          expect(find.byType(ChatPage), findsOneWidget);
        }
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await clearTestToasts(tester);
        await tester.runAsync(() => disposeTestClient(client));
      },
    );

    testWidgets(
      'Android chaos: keyboard insets, landscape flip, PopScope back & cold-start deferred notification',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final hs = MockMatrixHomeserver();
        for (var i = 0; i < 6; i++) {
          hs.seedRoom(
            roomId: '!and_$i:hs.test',
            name: 'Android Chat $i',
            notificationCount: i == 0 ? 1 : 0,
          );
        }

        final client = (await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          return createTestClient(name: 'det_android_chaos', homeserver: hs);
        }))!;
        final settings = (await tester.runAsync(AppSettings.load))!;

        await pumpDetApp(
          tester,
          settings: settings,
          surfaceSize: kMobileViewport,
          home: RoomListPage(
            client: client,
            settings: settings,
            accounts: [
              Account(
                id: 'android_default',
                userId: hs.userId,
                homeserver: hs.homeserverUri,
              ),
            ],
            activeAccountId: 'android_default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        );
        await flushMatrixAsync(tester);

        // 1. Trigger a cold-start deferred notification for a room not yet synced.
        DetNotifications.onOpenRoom?.call('!and_late:hs.test');
        await tester.pump(const Duration(milliseconds: 100));

        // 2. Enter search query + toggle filter, then fire PopScope back repeatedly.
        final searchField = find.byType(TextField).first;
        await tester.enterText(searchField, 'Android');
        await tester.pump(const Duration(milliseconds: 80));
        final unread = find.text('Unread');
        if (unread.evaluate().isNotEmpty) {
          await tester.tap(unread.first);
          await tester.pump(const Duration(milliseconds: 80));
        }

        // Simulate Android soft keyboard rising & collapsing + landscape flip.
        for (final inset in const [320.0, 0.0, 280.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 100));
        }
        tester.view.resetViewInsets();

        for (final size in const [
          Size(844, 390), // Android landscape
          Size(320, 568), // Compact Android portrait
          Size(390, 844), // Standard Android portrait
        ]) {
          tester.view.physicalSize = size;
          await tester.pump(const Duration(milliseconds: 100));
          expectNoStrandedScrollIgnorePointer(tester, 'android $size');
        }

        // Fire Android system back via Navigator.maybePop to unwind modifiers.
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        await nav.maybePop();
        await tester.pump(const Duration(milliseconds: 100));
        await nav.maybePop();
        await tester.pump(const Duration(milliseconds: 100));

        // 3. Now deliver the deferred room via sync — it should auto-open ChatPage!
        hs.seedRoom(roomId: '!and_late:hs.test', name: 'Late Push Room');
        await tester.runAsync(() async {
          client.suppressStandardSync = false;
          await client.oneShotSync(timeout: Duration.zero);
          client.suppressStandardSync = true;
        });
        await flushMatrixAsync(tester);
        expect(find.byType(ChatPage), findsOneWidget);

        // 4. Hammer soft keyboard insets while inside ChatPage.
        for (final inset in const [320.0, 120.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 100));
        }
        tester.view.resetViewInsets();
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(seconds: 6));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await clearTestToasts(tester);
        await tester.runAsync(() => disposeTestClient(client));
      },
    );
  });
}
