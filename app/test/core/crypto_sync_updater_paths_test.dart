import 'dart:convert';
import 'dart:typed_data';

import 'package:det/core/app_updater.dart';
import 'package:det/core/sliding_sync.dart';
import 'package:det/features/settings/crypto_recovery.dart';
import 'package:det/features/settings/megolm_key_file.dart';
import 'package:det/l10n/app_localizations_en.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption/encryption.dart';
import 'package:matrix/encryption/key_manager.dart';
import 'package:matrix/encryption/ssss.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mock_homeserver.dart';
import '../helpers/test_app.dart';

/// Deterministic reversible XOR cipher for unit testing Megolm key-file armor,
/// PBKDF2-HMAC-SHA512 derivation, HMAC-SHA256 authentication, and error paths
/// without requiring native FFI `vodozemac`.
Uint8List _testXorAesCtr({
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

class _FakeKeyManager extends Fake implements KeyManager {
  final List<String> importedSessionIds = [];
  bool throwOnBadSession = false;

  @override
  Future<void> setInboundGroupSession(
    RoomId roomId,
    String sessionId,
    String senderKey,
    Map<String, dynamic> content, {
    bool forwarded = false,
    Map<String, String>? senderClaimedKeys,
    bool uploaded = false,
    Map<String, Map<String, int>>? allowedAtIndex,
  }) async {
    if (throwOnBadSession && sessionId == 'bad_sess') {
      throw Exception('corrupt session');
    }
    importedSessionIds.add(sessionId);
  }

  @override
  Future<void> loadAllKeys({bool force = false}) async {}
}

class _FakeSsss extends Fake implements SSSS {
  _FakeSsss(this.defaultKeyId, this.validKeys);

  @override
  final String? defaultKeyId;

  final Set<String> validKeys;

  @override
  bool isKeyValid(String keyId) => validKeys.contains(keyId);
}

class _FakeEncryption extends Fake implements Encryption {
  _FakeEncryption(this.keyManager, this.ssss);

  @override
  final _FakeKeyManager keyManager;

  @override
  final _FakeSsss ssss;
}

class _FakeCryptoClient extends Fake implements Client {
  _FakeCryptoClient({
    required this.encryption,
    Map<String, BasicEvent>? accountData,
  }) : accountData = accountData ?? <String, BasicEvent>{};

  @override
  final _FakeEncryption? encryption;

  @override
  final Map<String, BasicEvent> accountData;

  @override
  UserId? get userID => UserId('@alice:hs.test');

  @override
  Future<Map<String, Object?>> getAccountData(
    String userId,
    String type,
  ) async {
    final existing = accountData[type];
    if (existing != null) return Map<String, Object?>.from(existing.content);
    throw MatrixException.fromJson({
      'errcode': 'M_NOT_FOUND',
      'error': 'not found',
    });
  }
}

void main() {
  group('Megolm key file error & roundtrip paths', () {
    test('encrypts and decrypts valid session bundles and rejects wrong passphrase', () async {
      final sessions = [
        {
          'algorithm': 'm.megolm.v1.aes-sha2',
          'room_id': '!enc:hs.test',
          'session_id': 'sess_123',
          'session_key': 'AgAAAA...',
          'sender_key': 'curve25519_key',
          'sender_claimed_keys': {'ed25519': 'ed_key'},
          'forwarding_curve25519_key_chain': <Object?>[],
        },
      ];
      final armored = await encryptMegolmKeyFile(
        sessions,
        'correct-horse-battery',
        iterations: 100,
        aesCtr: _testXorAesCtr,
      );
      expect(armored, contains('-----BEGIN MEGOLM SESSION DATA-----'));
      expect(armored, contains('-----END MEGOLM SESSION DATA-----'));

      final decoded = await decryptMegolmKeyFile(
        armored,
        'correct-horse-battery',
        aesCtr: _testXorAesCtr,
      );
      expect(decoded, hasLength(1));
      expect(decoded.first['session_id'], 'sess_123');

      await expectLater(
        decryptMegolmKeyFile(
          armored,
          'wrong-passphrase',
          aesCtr: _testXorAesCtr,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects missing armor, short payload, bad version, and invalid iteration counts', () async {
      await expectLater(
        decryptMegolmKeyFile('not armored', 'pw', aesCtr: _testXorAesCtr),
        throwsA(isA<FormatException>()),
      );

      String armorBytes(List<int> raw) =>
          '-----BEGIN MEGOLM SESSION DATA-----\n'
          '${base64.encode(raw)}\n'
          '-----END MEGOLM SESSION DATA-----\n';

      // Payload < 69 bytes
      await expectLater(
        decryptMegolmKeyFile(
          armorBytes(List<int>.filled(40, 1)),
          'pw',
          aesCtr: _testXorAesCtr,
        ),
        throwsA(isA<FormatException>()),
      );

      // Unsupported version byte (2 != 1)
      final badVer = List<int>.filled(80, 0)..[0] = 2;
      await expectLater(
        decryptMegolmKeyFile(armorBytes(badVer), 'pw', aesCtr: _testXorAesCtr),
        throwsA(isA<FormatException>()),
      );

      // Zero iterations
      final zeroIter = List<int>.filled(80, 0)..[0] = 1;
      await expectLater(
        decryptMegolmKeyFile(
          armorBytes(zeroIter),
          'pw',
          aesCtr: _testXorAesCtr,
        ),
        throwsA(isA<FormatException>()),
      );

      // Excessive iterations (> 5,000,000)
      final hugeIter = List<int>.filled(80, 0)
        ..[0] = 1
        ..[33] = 0x01; // 16,777,216
      await expectLater(
        decryptMegolmKeyFile(
          armorBytes(hugeIter),
          'pw',
          aesCtr: _testXorAesCtr,
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('exportClientRoomKeys and importClientRoomKeys enforce encryption guard and import valid sessions while skipping invalid ones', () async {
      final noCryptoClient = _FakeCryptoClient(encryption: null);
      await expectLater(
        exportClientRoomKeys(noCryptoClient, 'pw', aesCtr: _testXorAesCtr),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        importClientRoomKeys(
          noCryptoClient,
          Uint8List(0),
          'pw',
          aesCtr: _testXorAesCtr,
        ),
        throwsA(isA<StateError>()),
      );

      final km = _FakeKeyManager()..throwOnBadSession = true;
      final cryptoClient = _FakeCryptoClient(
        encryption: _FakeEncryption(km, _FakeSsss(null, const {})),
      );
      final armored = await encryptMegolmKeyFile(
        [
          {
            'algorithm': AlgorithmTypes.megolmV1AesSha2,
            'room_id': '!r1:hs.test',
            'session_id': 'good_sess',
            'session_key': 'key1',
            'sender_key': 'sk1',
            'sender_claimed_keys': {'ed25519': 'ed1'},
            'forwarding_curve25519_key_chain': ['hop1'],
          },
          {
            'algorithm': 'm.unknown.v0',
            'room_id': '!r1:hs.test',
            'session_id': 'ignored_algo',
          },
          {
            'algorithm': AlgorithmTypes.megolmV1AesSha2,
            'room_id': '!r1:hs.test',
            'session_id': 'bad_sess',
            'session_key': 'key2',
            'sender_key': 'sk2',
          },
        ],
        'batch-pass',
        iterations: 50,
        aesCtr: _testXorAesCtr,
      );
      final count = await importClientRoomKeys(
        cryptoClient,
        Uint8List.fromList(utf8.encode(armored)),
        'batch-pass',
        aesCtr: _testXorAesCtr,
      );
      expect(count, 1);
      expect(km.importedSessionIds, ['good_sess']);
    });
  });

  group(
    'Crypto recovery sanitization, account-data refresh, and error formatting',
    () {
      test('sanitizeRecoveryKeyInput cleans BOM, quotes, and hyphens in 48-char Es keys without corrupting passphrases', () {
        const cleanKey = 'EsTr1234abcd5678efgh9012ijkl3456mnop7890qrst1234';
        expect(cleanKey.length, 48);
        expect(
          sanitizeRecoveryKeyInput(
            ' "\uFEFFEsTr 1234-abcd\n5678 efgh-9012 ijkl-3456 mnop-7890 qrst-1234"\u200B ',
          ),
          cleanKey,
        );
        expect(
          sanitizeRecoveryKeyInput("  'my secret passphrase with spaces'  "),
          'my secret passphrase with spaces',
        );
      });

      test('formatRecoveryError maps parity, missing passphrase, invalid key, and generic errors', () {
        final l10n = AppLocalizationsEn();
        expect(
          formatRecoveryError(
            InvalidPassphraseException('Invalid key parity'),
            l10n,
          ),
          l10n.recoveryKeyFormatError,
        );
        expect(
          formatRecoveryError(InvalidPassphraseException('Wrong prefix'), l10n),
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
          formatRecoveryError(
            InvalidPassphraseException('Invalid key for backup'),
            l10n,
          ),
          l10n.recoveryKeyMismatchError,
        );
        expect(
          formatRecoveryError(
            InvalidPassphraseException('Other crypto issue'),
            l10n,
          ),
          contains('Other crypto issue'),
        );
        expect(
          formatRecoveryError(StateError('network down'), l10n),
          contains('network down'),
        );
      });

      test('restoreCryptoIdentitySmart rejects empty input and refreshSecretStorageAccountData tolerates 404s', () async {
        final hs = MockMatrixHomeserver();
        final client = await createTestClient(
          name: 'crypto_rec_test',
          homeserver: hs,
        );
        addTearDown(() => disposeTestClient(client));

        await expectLater(
          restoreCryptoIdentitySmart(client, '  \u200B  '),
          throwsA(isA<InvalidPassphraseException>()),
        );
        await expectLater(refreshSecretStorageAccountData(client), completes);
        expect(candidateSsssKeyIds(client), isEmpty);
      });

      test('candidateSsssKeyIds prioritizes defaultKeyId, deduplicates, and filters invalid SSSS keys', () async {
        final km = _FakeKeyManager();
        final ssss = _FakeSsss('key_default', {'key_default', 'key_backup'});
        final fakeClient = _FakeCryptoClient(
          encryption: _FakeEncryption(km, ssss),
          accountData: {
            'm.secret_storage.default_key': BasicEvent(
              type: 'm.secret_storage.default_key',
              content: {'key': 'key_default'},
            ),
            'm.secret_storage.key.key_default': BasicEvent(
              type: 'm.secret_storage.key.key_default',
              content: {'algorithm': 'm.secret_storage.v1.aes-hmac-sha2'},
            ),
            'm.secret_storage.key.key_backup': BasicEvent(
              type: 'm.secret_storage.key.key_backup',
              content: {'algorithm': 'm.secret_storage.v1.aes-hmac-sha2'},
            ),
            'm.secret_storage.key.key_invalid': BasicEvent(
              type: 'm.secret_storage.key.key_invalid',
              content: {},
            ),
          },
        );
        await refreshSecretStorageAccountData(fakeClient);
        expect(candidateSsssKeyIds(fakeClient), ['key_default', 'key_backup']);
      });
    },
  );

  group('AppUpdater version comparison, ABI selection, checksum parsing, and exceptions', () {
    test(
      'compareVersions handles core semver, leading v, and prerelease ordering',
      () {
        expect(AppUpdater.compareVersions('v0.4.0', '0.3.9'), greaterThan(0));
        expect(
          AppUpdater.compareVersions('0.4.0', '0.4.0-rc.1'),
          greaterThan(0),
        );
        expect(
          AppUpdater.compareVersions('0.4.0-rc.2', '0.4.0-rc.1'),
          greaterThan(0),
        );
        expect(AppUpdater.compareVersions('0.3.0', '0.4.0'), lessThan(0));
        expect(AppUpdater.compareVersions('v0.4.0', '0.4.0'), 0);
      },
    );

    test('expectedAssetNames resolves Android ABI candidates, desktop, and web assets', () {
      expect(
        AppUpdater.expectedAssetNames(
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          androidAbis: ['arm64-v8a', 'armeabi-v7a'],
        ),
        [
          'det-android-arm64.apk',
          'det-android-armeabi-v7a.apk',
          'det-android.apk',
        ],
      );
      expect(
        AppUpdater.expectedAssetName(
          isWebOverride: false,
          platformOverride: TargetPlatform.windows,
        ),
        'det-windows-x64.zip',
      );
      expect(
        AppUpdater.expectedAssetName(
          isWebOverride: false,
          platformOverride: TargetPlatform.linux,
        ),
        'det-linux-x64.tar.gz',
      );
      expect(AppUpdater.expectedAssetName(isWebOverride: true), 'det-web.zip');
    });

    test('parseSha256Sums parses binary and text checksum formats', () {
      final hashA = 'A' * 64;
      final hashB = 'b' * 64;
      final map = AppUpdater.parseSha256Sums(
        '$hashA  det-android-arm64.apk\n\n$hashB *det-linux-x64.tar.gz\ninvalid line\n',
      );
      expect(map['det-android-arm64.apk'], 'a' * 64);
      expect(map['det-linux-x64.tar.gz'], 'b' * 64);
      expect(map.length, 2);

      final ex = const UpdateChecksumMismatchException(
        expected: 'aaa',
        actual: 'bbb',
      );
      expect(ex.toString(), contains('expected=aaa'));
      expect(ex.toString(), contains('actual=bbb'));
    });

    test(
      'parseReleaseJson selects preferred Android ABI asset and SHA256SUMS',
      () {
        final info = AppUpdater.parseReleaseJson(
          {
            'tag_name': 'v0.5.0',
            'prerelease': false,
            'draft': false,
            'html_url': 'https://github.com/vaaandark/det/releases/tag/v0.5.0',
            'body': 'Release notes',
            'assets': [
              {
                'name': 'det-android.apk',
                'browser_download_url': 'https://example.test/det-android.apk',
                'size': 80000000,
              },
              {
                'name': 'det-android-arm64.apk',
                'browser_download_url':
                    'https://example.test/det-android-arm64.apk',
                'size': 60000000,
              },
              {
                'name': 'SHA256SUMS',
                'browser_download_url': 'https://example.test/SHA256SUMS',
                'size': 512,
              },
            ],
          },
          currentVersion: '0.4.0',
          isWebOverride: false,
          platformOverride: TargetPlatform.android,
          androidAbis: ['arm64-v8a'],
        );
        expect(info.hasUpdate, isTrue);
        expect(info.platformAsset?.name, 'det-android-arm64.apk');
        expect(info.checksumsAsset?.name, 'SHA256SUMS');
      },
    );
  });

  group(
    'DetMatrixClient backgroundSync tracking & immediate syncOnce abort',
    () {
      test('SlidingSyncController.syncOnce aborts standard backgroundSync without blocking', () async {
        SharedPreferences.setMockInitialValues({});
        SlidingSyncController.clearCapabilityCache();
        final hs = MockMatrixHomeserver(supportsSlidingSync: false);
        hs.seedRoom(roomId: '!sync1:hs.test', name: 'Fallback Room');

        final client = await createTestClient(
          name: 'sync_abort_test',
          homeserver: hs,
          suppressStandardSync: false,
        );
        addTearDown(() => disposeTestClient(client));

        SlidingSyncController.instance.httpClientFactory = hs.createHttpClient;
        await SlidingSyncController.instance.attach(
          client,
          accountId: 'sync-abort',
          mode: SyncTransportMode.standardOnly,
        );
        expect(client.isBackgroundSyncEnabled, isTrue);

        final before = hs.standardSyncCount;
        await SlidingSyncController.syncOnce(client, timeout: Duration.zero);
        expect(hs.standardSyncCount, greaterThan(before));
        expect(client.isBackgroundSyncEnabled, isTrue);
      });
    },
  );
}
