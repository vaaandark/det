import 'dart:math' as math;

import 'package:det/core/app_updater.dart';
import 'package:det/core/matrix_rtc_livekit.dart';
import 'package:det/core/network_monitor.dart';
import 'package:det/core/qr_scanner.dart';
import 'package:det/core/sliding_sync_translator.dart';
import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/slash_commands.dart';
import 'package:det/ui/adaptive_overlay.dart';
import 'package:det/ui/format.dart';
import 'package:det/ui/markdown_text.dart';
import 'package:det/ui/theme.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Pure Web-compatible chaos suite (zero `dart:io` and zero `sqflite_common_ffi`
/// imports) that executes identically on Dart VM (Linux/Windows) AND in real
/// headless Chrome (`flutter test --platform chrome`, where `kIsWeb == true`).
void main() {
  group('Chaos / Web Browser Runtime (dart2js / kIsWeb)', () {
    test(
      'Protocol & text parsers survive hostile fuzzing on Web JS runtime',
      () {
        const seed = 20261240;
        final rng = math.Random(seed);
        const hostileStrings = <String>[
          '',
          ' ',
          'https://matrix.to/#/%E0%A4%A',
          'https://matrix.to/#/%ZZ@alice:example.org',
          'matrix:u/alice:hs.test',
          '🔥👨‍👩‍👧‍👦🎉',
          '> fallback\n\nreply body',
          '||nested ||spoiler|| text||',
          '/me waves',
          '//escaped',
          '@alice :smile: #room',
          '\uD800broken-surrogate',
        ];

        for (var i = 0; i < 120; i++) {
          final s = hostileStrings[rng.nextInt(hostileStrings.length)];
          expect(() => parseMatrixToQrTarget(s), returnsNormally);
          expect(() => parseSlashCommand(s), returnsNormally);
          expect(() => unescapeSlash(s), returnsNormally);
          expect(
            () => detectAutocompleteTrigger(s, rng.nextInt(s.length + 5)),
            returnsNormally,
          );
          expect(() => countEmojiOnly(s), returnsNormally);
          expect(() => jumboEmojiFontSize(s), returnsNormally);
          expect(() => stripReplyFallback(s), returnsNormally);
          expect(() => maskSpoilersForPreview(s), returnsNormally);
          expect(() => AppUpdater.compareVersions(s, '0.4.2'), returnsNormally);
          expect(
            () => AppUpdater.parseSha256Sums('$s  det-web.zip\n'),
            returnsNormally,
          );

          final hostileSync = <String, Object?>{
            'pos': i.isEven ? 'p$i' : i,
            'lists': i % 3 == 0
                ? {
                    'all': {'count': double.nan},
                  }
                : {
                    'all': {'count': i},
                  },
            'rooms': {
              '!r$i:hs.test': {
                'name': i.isEven ? 'Web $i' : 123,
                'notification_count': i % 4 == 0 ? 'bad' : i,
                'highlight_count': i % 5 == 0 ? double.infinity : 0,
                'prev_batch': i % 2 == 0 ? 'b$i' : false,
              },
            },
          };
          expect(
            () => translateSlidingSyncResponse(hostileSync),
            returnsNormally,
          );
          expect(
            () => supportsSimplifiedSlidingSync({
              'versions': [s, 42, null],
            }),
            returnsNormally,
          );
          expect(
            () => parseRtcFociFromWellKnown({
              'org.matrix.msc4143.rtc_foci': [
                {'type': s, 'livekit_service_url': i.isEven ? s : 99},
                null,
              ],
            }),
            returnsNormally,
          );
          expect(
            () => AppUpdater.parseReleaseJson(
              {
                'tag_name': i.isEven ? 'v9.0.$i' : null,
                'assets': [
                  {
                    'name': 'det-web.zip',
                    'browser_download_url': 'https://example.com/det-web.zip',
                    'size': i % 3 == 0 ? double.nan : 1024,
                  },
                ],
              },
              currentVersion: '0.4.2',
              isWebOverride: true,
            ),
            returnsNormally,
          );
        }
      },
    );

    testWidgets(
      'Web responsive overlays & lifecycle storms survive across mobile, tablet & desktop widths',
      (tester) async {
        const seed = 20261241;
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
                  return const Center(child: Text('Web Chaos Root'));
                },
              ),
            ),
          ),
        );

        const viewports = <Size>[
          Size(360, 640),
          Size(719, 700),
          Size(720, 700),
          Size(1280, 800),
          Size(1920, 1080),
        ];

        for (final size in viewports) {
          tester.view.physicalSize = size;
          await tester.pump();

          if (kIsWeb) {
            expect(isDesktopUi(captured), size.width >= 720);
          }

          for (var i = 0; i < 15; i++) {
            final rect = menuPositionAt(
              captured,
              Offset(
                (rng.nextDouble() - 0.2) * size.width * 1.4,
                (rng.nextDouble() - 0.2) * size.height * 1.4,
              ),
            );
            expect(rect.left.isFinite && rect.top.isFinite, isTrue);
          }

          final sheetFuture = showAdaptiveSheet<void>(
            context: captured,
            builder: (_) => const SizedBox(
              height: 100,
              child: Center(child: Text('Web Overlay')),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Web Overlay'), findsOneWidget);
          Navigator.of(captured).pop();
          await tester.pumpAndSettle();
          await sheetFuture;
          expect(tester.takeException(), isNull);
        }

        // Lifecycle transitions under Web runtime.
        final net = DetNetworkController.instance;
        for (final state in AppLifecycleState.values) {
          expect(() => net.onAppLifecycleChanged(state), returnsNormally);
        }
        net.onAppLifecycleChanged(AppLifecycleState.resumed);
      },
    );
  });
}
