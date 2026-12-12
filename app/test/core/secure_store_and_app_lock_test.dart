import 'dart:convert';

import 'package:det/core/app_lock.dart';
import 'package:det/core/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('PBKDF2-HMAC-SHA256 RFC 6070 / NIST test vectors', () {
    test('matches standard test vectors (c=1, c=2, c=4096)', () {
      // Test Vector 1: password="password", salt="salt", c=1, dkLen=32
      final dk1 = AppLockService.pbkdf2HmacSha256(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 1,
        keyLength: 32,
      );
      expect(
        _hex(dk1),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );

      // Test Vector 2: password="password", salt="salt", c=2, dkLen=32
      final dk2 = AppLockService.pbkdf2HmacSha256(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 2,
        keyLength: 32,
      );
      expect(
        _hex(dk2),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );

      // Test Vector 3: password="password", salt="salt", c=4096, dkLen=32
      final dk4096 = AppLockService.pbkdf2HmacSha256(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 4096,
        keyLength: 32,
      );
      expect(
        _hex(dk4096),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
      );
    });

    test(
      'default 100,000-iteration hashPin produces valid PBKDF2 verifier',
      () {
        final hash = AppLockService.hashPin('2580');
        expect(hash, startsWith('pbkdf2_sha256\$100000\$'));
        final parts = hash.split(r'$');
        expect(parts, hasLength(4));
        expect(parts[2], hasLength(32)); // 128-bit random salt hex
        expect(parts[3], hasLength(64)); // 256-bit derived key hex
        expect(AppLockService.isLegacyHash(hash), isFalse);
      },
    );
  });

  group('SecureStore vault', () {
    late MemorySecureKeyValueStore store;

    setUp(() {
      store = MemorySecureKeyValueStore();
      SecureStore.setBackendForTest(store);
    });

    tearDown(() {
      SecureStore.setBackendForTest(null);
    });

    test(
      'stores, reads, and deletes per-account session tokens and deviceIds',
      () async {
        expect(await SecureStore.readSessionToken('default'), isNull);
        expect(await SecureStore.readSessionDeviceId('default'), isNull);
        expect(
          await SecureStore.storeSessionToken(
            'default',
            'syt_secret_token_123',
            deviceId: 'DEV_TEST_01',
          ),
          isTrue,
        );
        expect(
          await SecureStore.readSessionToken('default'),
          'syt_secret_token_123',
        );
        expect(await SecureStore.readSessionDeviceId('default'), 'DEV_TEST_01');
        await SecureStore.deleteSessionToken('default');
        expect(await SecureStore.readSessionToken('default'), isNull);
        expect(await SecureStore.readSessionDeviceId('default'), isNull);
      },
    );

    test('handles keystore failures gracefully without crashing', () async {
      store.throwOnWrite = true;
      expect(await SecureStore.storeSessionToken('acc1', 'tok'), isFalse);

      store.throwOnRead = true;
      expect(await SecureStore.readSessionToken('acc1'), isNull);

      store.throwOnDelete = true;
      await expectLater(SecureStore.deleteSessionToken('acc1'), completes);
    });
  });

  group('AppLockService hardening (SecureStore + KDF + backoff + fail-closed)', () {
    late MemorySecureKeyValueStore store;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      store = MemorySecureKeyValueStore();
      SecureStore.setBackendForTest(store);
      AppLockService.instance.resetForTest(pbkdf2Iterations: 1000);
    });

    tearDown(() {
      AppLockService.instance.resetForTest();
      SecureStore.setBackendForTest(null);
    });

    test(
      'persists PBKDF2 PIN hash in SecureStore and never in SharedPreferences',
      () async {
        final service = AppLockService.instance;
        await service.setPin('4829');

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('security.appLock.pinHash'), isNull);
        expect(prefs.getBool('security.appLock.enabledFlag'), isTrue);

        final stored = store.snapshot['security.appLock.pinHash'];
        expect(stored, isNotNull);
        expect(stored, startsWith('pbkdf2_sha256\$1000\$'));

        // Reload from disk -> starts locked and verifies PIN
        service.resetForTest(pbkdf2Iterations: 1000);
        await service.ensureLoaded();
        expect(service.enabled, isTrue);
        expect(service.locked, isTrue);
        expect(service.unlockWithPin('0000'), isFalse);
        expect(service.unlockWithPin('4829'), isTrue);
        expect(service.locked, isFalse);
      },
    );

    test('migrates legacy SharedPreferences SHA-256 hash into SecureStore and upgrades to PBKDF2 on unlock', () async {
      final legacy = AppLockService.legacySha256HashPin(
        '1357',
        salt: '00112233445566778899aabbccddeeff',
      );
      SharedPreferences.setMockInitialValues({
        'security.appLock.pinHash': legacy,
      });

      final service = AppLockService.instance;
      await service.ensureLoaded();
      expect(service.enabled, isTrue);
      expect(service.locked, isTrue);

      // Legacy entry migrated out of SharedPreferences into SecureStore.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('security.appLock.pinHash'), isNull);
      expect(store.snapshot['security.appLock.pinHash'], legacy);

      // Unlocking with the legacy PIN transparently upgrades to PBKDF2.
      expect(service.unlockWithPin('1357'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final upgraded = store.snapshot['security.appLock.pinHash'];
      expect(upgraded, startsWith('pbkdf2_sha256\$1000\$'));
      expect(AppLockService.isLegacyHash(upgraded!), isFalse);
      expect(service.verifyPin('1357'), isTrue);
    });

    test('enforces exponential lockout backoff after 5 failed attempts and persists across restart', () async {
      final service = AppLockService.instance;
      await service.setPin('7777');
      service.lockNow();

      final t0 = DateTime(2026, 12, 12, 12, 0, 0);
      // Attempts 1-4: no lockout yet.
      for (var i = 1; i <= 4; i++) {
        expect(service.unlockWithPin('0000', now: t0), isFalse);
        expect(service.failedAttempts, i);
        expect(service.isLockedOut(now: t0), isFalse);
      }

      // Attempt 5 -> 30s lockout.
      expect(service.unlockWithPin('0000', now: t0), isFalse);
      expect(service.failedAttempts, 5);
      expect(service.isLockedOut(now: t0), isTrue);
      expect(service.remainingLockout(now: t0), const Duration(seconds: 30));

      // Correct PIN rejected during active lockout.
      expect(
        service.unlockWithPin('7777', now: t0.add(const Duration(seconds: 10))),
        isFalse,
      );
      expect(service.locked, isTrue);

      // Attempt 6 after 30s -> 60s lockout.
      final t1 = t0.add(const Duration(seconds: 31));
      expect(service.unlockWithPin('0000', now: t1), isFalse);
      expect(service.failedAttempts, 6);
      expect(service.remainingLockout(now: t1), const Duration(seconds: 60));

      // Persists across cold restart.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      service.resetForTest(pbkdf2Iterations: 1000);
      await service.ensureLoaded();
      expect(service.failedAttempts, 6);
      expect(
        service.isLockedOut(now: t1.add(const Duration(seconds: 5))),
        isTrue,
      );

      // Once cooldown expires, valid PIN unlocks and resets counter.
      final t2 = t1.add(const Duration(seconds: 61));
      expect(service.unlockWithPin('7777', now: t2), isTrue);
      expect(service.locked, isFalse);
      expect(service.failedAttempts, 0);
      expect(service.isLockedOut(now: t2), isFalse);
    });

    test(
      'fails CLOSED if SecureStore fails to read while enabled sentinel is set',
      () async {
        SharedPreferences.setMockInitialValues({
          'security.appLock.enabledFlag': true,
        });
        store.throwOnRead = true;

        final service = AppLockService.instance;
        await service.ensureLoaded();

        expect(service.enabled, isTrue);
        expect(service.locked, isTrue);
        expect(service.hasStorageError, isTrue);
        expect(service.unlockWithPin('1234'), isFalse);
      },
    );

    test(
      'disable clears SecureStore verifier and SharedPreferences sentinel',
      () async {
        final service = AppLockService.instance;
        await service.setPin('9012');
        await service.disable();

        expect(service.enabled, isFalse);
        expect(service.locked, isFalse);
        expect(store.snapshot['security.appLock.pinHash'], isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('security.appLock.enabledFlag'), isNull);
      },
    );
  });
}
