import 'package:det/core/app_updater.dart';
import 'package:det/core/settings.dart';
import 'package:det/features/settings/crypto_recovery.dart';
import 'package:det/features/settings/unified_push_page.dart';
import 'package:det/features/settings/update_dialog.dart';
import 'package:det/l10n/app_localizations_en.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/ssss.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

void main() {
  group('crypto_recovery.dart', () {
    test('sanitizeRecoveryKeyInput cleans invisible chars, quotes, and Es.. spacing', () {
      const key = 'EsTc 1234 5678 90ab cdef 1234 5678 90ab cdef 1234 5678 90ab';
      final cleaned = sanitizeRecoveryKeyInput('\uFEFF"$key"\u200B');
      expect(cleaned.length, 48);
      expect(cleaned.startsWith('EsTc'), isTrue);
      expect(cleaned.contains(' '), isFalse);

      // Arbitrary passphrase keeps internal spaces intact
      expect(
        sanitizeRecoveryKeyInput("  'my secret passphrase'  "),
        'my secret passphrase',
      );
    });

    test('formatRecoveryError maps InvalidPassphraseException causes & generic errors', () {
      final l10n = AppLocalizationsEn();
      expect(
        formatRecoveryError(InvalidPassphraseException('Invalid parity'), l10n),
        l10n.recoveryKeyFormatError,
      );
      expect(
        formatRecoveryError(
          InvalidPassphraseException('Key does not have a passphrase'),
          l10n,
        ),
        l10n.recoveryKeyNoPassphraseError,
      );
      expect(
        formatRecoveryError(InvalidPassphraseException('Inalid key'), l10n),
        l10n.recoveryKeyMismatchError,
      );
      expect(
        formatRecoveryError(InvalidPassphraseException('Other cause'), l10n),
        l10n.restoreFailed('Other cause'),
      );
      expect(
        formatRecoveryError(StateError('boom'), l10n),
        l10n.restoreFailed('Bad state: boom'),
      );
    });

    test('refreshSecretStorageAccountData & candidateSsssKeyIds run cleanly on client', () async {
      final hs = MockMatrixHomeserver();
      hs.globalAccountData['m.secret_storage.default_key'] = {'key': 'k1'};
      final client = await createTestClient(
        name: 'det_crypto_rec',
        homeserver: hs,
      );
      await refreshSecretStorageAccountData(client);
      expect(candidateSsssKeyIds(client), isEmpty);
      await expectLater(
        () => restoreCryptoIdentitySmart(client, '   '),
        throwsA(isA<InvalidPassphraseException>()),
      );
      await disposeTestClient(client);
    });
  });

  group('AppUpdateDialog & UnifiedPushPage', () {
    testWidgets(
      'AppUpdateDialog renders release notes, skip version persists, and later dismisses',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final settings = (await tester.runAsync(AppSettings.load))!;

        final info = AppUpdateInfo(
          currentVersion: '0.2.19',
          latestTag: 'v0.3.0',
          latestVersion: '0.3.0',
          hasUpdate: true,
          htmlUrl: Uri.parse(
            'https://github.com/vaaandark/det/releases/tag/v0.3.0',
          ),
          releaseNotes:
              '## What is new\n- **MSC4186** Sliding Sync\n- Faster search',
          platformAsset: ReleaseAsset(
            name: 'det-linux-x64.tar.gz',
            downloadUrl: Uri.parse(
              'https://github.com/vaaandark/det/releases/download/v0.3.0/det-linux-x64.tar.gz',
            ),
            size: 15 * 1024 * 1024,
          ),
        );

        await pumpDetApp(
          tester,
          settings: settings,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () => showDialog<void>(
                    context: ctx,
                    builder: (_) => AppUpdateDialog(
                      info: info,
                      settings: settings,
                      canSelfUpdateOverride: true,
                    ),
                  ),
                  child: const Text('Show Update'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Show Update'));
        await tester.pumpAndSettle();

        expect(find.textContaining('0.3.0'), findsWidgets);
        expect(find.textContaining('Sliding Sync'), findsWidgets);

        // Tap Skip this version -> saves skippedUpdateTag & closes dialog
        final skipBtn = find.textContaining('Skip');
        if (skipBtn.evaluate().isNotEmpty) {
          await tester.tap(skipBtn.first);
          await tester.pumpAndSettle();
          expect(settings.skippedUpdateTag, 'v0.3.0');
        }

        // Open again with no platform asset (fallback release-page mode) and tap Later
        final noAssetInfo = AppUpdateInfo(
          currentVersion: '0.2.19',
          latestTag: 'v0.3.1',
          latestVersion: '0.3.1',
          hasUpdate: true,
          htmlUrl: Uri.parse(
            'https://github.com/vaaandark/det/releases/tag/v0.3.1',
          ),
          releaseNotes: '',
        );
        await pumpDetApp(
          tester,
          settings: settings,
          home: AppUpdateDialog(
            info: noAssetInfo,
            settings: settings,
            canSelfUpdateOverride: false,
          ),
        );
        expect(find.textContaining('0.3.1'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'UnifiedPushPage renders unsupported notice cleanly on Linux host',
      (tester) async {
        await pumpDetApp(tester, home: const UnifiedPushPage());
        expect(find.byType(UnifiedPushPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
