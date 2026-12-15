import 'dart:math' as math;

import 'package:det/core/accounts.dart';
import 'package:det/core/app_updater.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/chat/chat_page.dart';
import 'package:det/features/rooms/room_list_page.dart';
import 'package:det/ui/adaptive_overlay.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';
import 'chaos_helpers.dart';

void main() {
  group('Chaos / Web & Cross-Platform Responsive Resilience', () {
    testWidgets(
      'Web responsive viewport sweep (360px <-> 720px <-> 840px <-> 1920px) + adaptive overlays never crash',
      (tester) async {
        // Use Android target platform so isDesktopUi tracks viewport width
        // (< 720 = mobile sheet, >= 720 = desktop dialog), matching Web responsive behavior.
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        const seed = 20261231;
        final rng = math.Random(seed);
        final hs = MockMatrixHomeserver();
        for (var i = 0; i < 15; i++) {
          hs.seedRoom(
            roomId: '!w$i:hs.test',
            name: 'Web Room $i',
            notificationCount: i % 3 == 0 ? 1 : 0,
            messages: [
              {
                'type': 'm.room.message',
                'event_id': '\$web_init_$i',
                'sender': '@bob:hs.test',
                'origin_server_ts': 1700000000000 + i * 1000,
                'content': {
                  'msgtype': 'm.text',
                  'body': 'Hello web $i',
                  if (i % 3 == 0) 'formatted_body': {'bad': true},
                },
              },
            ],
          );
        }

        final client = (await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          return createTestClient(
            name: 'det_web_responsive_chaos',
            homeserver: hs,
          );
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
                id: 'web_default',
                userId: hs.userId,
                homeserver: hs.homeserverUri,
              ),
            ],
            activeAccountId: 'web_default',
            onSwitchAccount: (_) {},
            onAddAccount: () {},
          ),
        );
        await flushMatrixAsync(tester);

        // Sweep across every critical Web responsive breakpoint.
        const viewports = <Size>[
          Size(360, 640), // Compact mobile web
          Size(390, 844), // Standard mobile web
          Size(719, 700), // Just below isDesktopUi threshold (720)
          Size(720, 700), // Exactly at isDesktopUi threshold
          Size(768, 1024), // Tablet portrait
          Size(839, 700), // Just below split-pane wide threshold
          Size(840, 700), // At split-pane wide threshold
          Size(844, 390), // Landscape phone
          Size(1280, 800), // Standard desktop web
          Size(1920, 1080), // Ultrawide desktop web
        ];

        for (var i = 0; i < viewports.length * 2; i++) {
          final size = viewports[rng.nextInt(viewports.length)];
          tester.view.physicalSize = size;
          await tester.pump(const Duration(milliseconds: 100));

          // Inject live hostile message on alternating ticks.
          if (i.isEven) {
            final rid = '!w${rng.nextInt(15)}:hs.test';
            hs.roomTimelines.putIfAbsent(rid, () => []).add({
              'type': 'm.room.message',
              'event_id': '\$web_chaos_$i',
              'room_id': rid,
              'sender': '@bob:hs.test',
              'origin_server_ts': 1700002000000 + i * 1000,
              'content': {
                'msgtype': 'm.text',
                'body': 'Web burst $i',
                'formatted_body': i % 4 == 0 ? 404 : '<b>ok</b>',
              },
            });
            await tester.runAsync(() async {
              client.suppressStandardSync = false;
              await client
                  .oneShotSync(timeout: Duration.zero)
                  .timeout(const Duration(seconds: 3));
              client.suppressStandardSync = true;
            });
            await tester.pump(const Duration(milliseconds: 100));
          }

          // Scroll whichever ListView is mounted.
          final lists = find.byType(ListView);
          if (lists.evaluate().isNotEmpty) {
            await tester.drag(lists.last, Offset(0, i.isEven ? -120 : 120));
            for (var p = 0; p < 5; p++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
          }

          expect(
            tester.takeException(),
            isNull,
            reason: 'web sweep step=$i viewport=$size',
          );
          expectNoStrandedScrollIgnorePointer(tester, 'web sweep $size #$i');
        }

        // Open a room in wide desktop web mode and confirm ChatPage mounts cleanly.
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pump(const Duration(milliseconds: 120));
        await tester.tap(find.textContaining('Web Room ').first);
        await flushMatrixAsync(tester);
        expect(find.byType(ChatPage), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await clearTestToasts(tester);
        await tester.runAsync(
          () => disposeTestClient(client).timeout(const Duration(seconds: 3)),
        );
        await tester.pump(const Duration(seconds: 6));
      },
    );

    testWidgets(
      'AdaptiveOverlay menuPositionAt & showAdaptiveSheet survive extreme viewports and coordinates',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        const seed = 20261232;
        final rng = math.Random(seed);
        late BuildContext captured;

        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: DetTheme.build(DetThemeId.lime, Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (ctx) {
                  captured = ctx;
                  return const Center(child: Text('Anchor'));
                },
              ),
            ),
          ),
        );

        const sizes = <Size>[
          Size(120, 120),
          Size(320, 480),
          Size(719, 600),
          Size(720, 600),
          Size(1920, 1080),
        ];

        for (final size in sizes) {
          tester.view.physicalSize = size;
          await tester.pump();

          for (var i = 0; i < 40; i++) {
            final dx = (rng.nextDouble() - 0.25) * size.width * 1.5;
            final dy = (rng.nextDouble() - 0.25) * size.height * 1.5;
            final rect = menuPositionAt(
              captured,
              Offset(dx, dy),
              estimatedMenuWidth: 20 + rng.nextDouble() * 400,
            );
            expect(rect.left.isFinite, isTrue);
            expect(rect.top.isFinite, isTrue);
            expect(rect.right.isFinite, isTrue);
            expect(rect.bottom.isFinite, isTrue);
          }

          // Open and close showAdaptiveSheet (switches between BottomSheet & Dialog).
          final future = showAdaptiveSheet<void>(
            context: captured,
            builder: (_) => const SizedBox(
              height: 120,
              child: Center(child: Text('Chaos Sheet')),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Chaos Sheet'), findsOneWidget);
          Navigator.of(captured).pop();
          await tester.pumpAndSettle();
          await future;
          expect(tester.takeException(), isNull);
        }
      },
    );

    test('AppUpdater & DetNetworkController survive cross-platform ABI/release fuzzing and lifecycle storms', () {
      const seed = 20261233;
      final rng = math.Random(seed);

      // Fuzz AppUpdater across ALL 4 platforms (Android, Linux, Windows, Web).
      final releasePayload = <String, dynamic>{
        'tag_name': 'v9.9.9',
        'html_url': 'https://github.com/vaaandark/det/releases/tag/v9.9.9',
        'body': 'Multi-platform release',
        'draft': false,
        'prerelease': false,
        'assets': [
          {
            'name': 'det-android-arm64.apk',
            'browser_download_url': 'https://example.com/arm64.apk',
            'size': 50000000,
          },
          {
            'name': 'det-android-armeabi-v7a.apk',
            'browser_download_url': 'https://example.com/v7a.apk',
            'size': 45000000,
          },
          {
            'name': 'det-android-x86_64.apk',
            'browser_download_url': 'https://example.com/x86_64.apk',
            'size': 55000000,
          },
          {
            'name': 'det-android.apk',
            'browser_download_url': 'https://example.com/universal.apk',
            'size': 90000000,
          },
          {
            'name': 'det-linux-x64.tar.gz',
            'browser_download_url': 'https://example.com/linux.tar.gz',
            'size': 40000000,
          },
          {
            'name': 'det-windows-x64.zip',
            'browser_download_url': 'https://example.com/windows.zip',
            'size': 42000000,
          },
          {
            'name': 'det-web.zip',
            'browser_download_url': 'https://example.com/web.zip',
            'size': 15000000,
          },
          {
            'name': 'SHA256SUMS',
            'browser_download_url': 'https://example.com/SHA256SUMS',
            'size': 1024,
          },
        ],
      };

      // Verify deterministic multi-platform asset selection.
      expect(
        AppUpdater.parseReleaseJson(
          releasePayload,
          currentVersion: '0.4.2',
          isWebOverride: true,
        ).platformAsset?.name,
        'det-web.zip',
      );
      expect(
        AppUpdater.parseReleaseJson(
          releasePayload,
          currentVersion: '0.4.2',
          isWebOverride: false,
          platformOverride: TargetPlatform.linux,
        ).platformAsset?.name,
        'det-linux-x64.tar.gz',
      );
      expect(
        AppUpdater.parseReleaseJson(
          releasePayload,
          currentVersion: '0.4.2',
          isWebOverride: false,
          platformOverride: TargetPlatform.windows,
        ).platformAsset?.name,
        'det-windows-x64.zip',
      );
      expect(
        AppUpdater.parseReleaseJson(
          releasePayload,
          currentVersion: '0.4.2',
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          androidAbis: const ['arm64-v8a', 'armeabi-v7a'],
        ).platformAsset?.name,
        'det-android-arm64.apk',
      );
      expect(
        AppUpdater.parseReleaseJson(
          releasePayload,
          currentVersion: '0.4.2',
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          androidAbis: const ['unknown-abi', '', '   '],
        ).platformAsset?.name,
        'det-android.apk',
      );

      // Hostile non-finite size & corrupted ABI fuzzing across all platforms.
      const platforms = TargetPlatform.values;
      for (var i = 0; i < 60; i++) {
        final hostile = <String, dynamic>{
          'tag_name': i.isEven ? 'v1.2.3' : 999,
          'assets': [
            {
              'name': 'det-linux-x64.tar.gz',
              'browser_download_url': 'https://example.com/a',
              'size': i % 3 == 0
                  ? double.nan
                  : (i % 3 == 1 ? double.infinity : -42),
            },
          ],
        };
        expect(
          () => AppUpdater.parseReleaseJson(
            hostile,
            currentVersion: '0.4.2',
            isWebOverride: rng.nextBool(),
            platformOverride: platforms[rng.nextInt(platforms.length)],
            androidAbis: ['ARM64-V8A ', '', 'riscv64', 'x86_64'],
          ),
          returnsNormally,
          reason: 'hostile release fuzz case=$i',
        );
      }

      // Lifecycle storm on DetNetworkController across all AppLifecycleStates.
      final net = DetNetworkController.instance;
      const states = AppLifecycleState.values;
      for (var i = 0; i < 50; i++) {
        expect(
          () => net.onAppLifecycleChanged(states[rng.nextInt(states.length)]),
          returnsNormally,
          reason: 'lifecycle storm step=$i',
        );
      }
      net.onAppLifecycleChanged(AppLifecycleState.resumed);
    });
  });
}
