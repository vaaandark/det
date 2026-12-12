import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' show Logs;
import 'package:shared_preferences/shared_preferences.dart';

import 'secure_store.dart';

/// Cross-platform PIN & Android Biometric App Lock state (matching Element X).
///
/// The PIN verifier is derived with **PBKDF2-HMAC-SHA256** (100,000 iterations,
/// 128-bit random salt, 256-bit key) and persisted inside [SecureStore]
/// (OS Keystore / Keychain / libsecret / Windows Credential Manager).
///
/// Legacy single-round SHA-256 hashes from earlier builds (`salt:hex`) stored
/// in [SharedPreferences] are transparently migrated to [SecureStore] on load
/// and upgraded to PBKDF2-HMAC-SHA256 on the next successful PIN unlock.
class AppLockService extends ChangeNotifier {
  AppLockService._();

  static final AppLockService instance = AppLockService._();

  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/app_lock',
  );

  /// OWASP-aligned PBKDF2-HMAC-SHA256 iteration count for interactive PIN unlock.
  static const int defaultPbkdf2Iterations = 100000;
  static const int _pbkdf2KeyLengthBytes = 32;
  static const String _pbkdf2Prefix = 'pbkdf2_sha256';

  static const String _pinHashKey = 'security.appLock.pinHash';
  static const String _enabledSentinelKey = 'security.appLock.enabledFlag';
  static const String _biometricsKey = 'security.appLock.biometrics';
  static const String _timeoutKey = 'security.appLock.timeoutSec';
  static const String _failedAttemptsKey = 'security.appLock.failedAttempts';
  static const String _lockedUntilKey = 'security.appLock.lockedUntilMs';

  /// Threshold of consecutive wrong PIN submissions before backoff engages.
  static const int lockoutThreshold = 5;

  /// Backoff schedule in seconds starting at [lockoutThreshold] failures.
  static const List<int> lockoutScheduleSeconds = [30, 60, 120, 300];

  @visibleForTesting
  int pbkdf2IterationsOverride = defaultPbkdf2Iterations;

  String? _pinHash;
  bool _biometricsEnabled = false;
  int _timeoutSeconds = 60;
  bool _locked = false;
  bool _loaded = false;
  bool _storageError = false;
  int _failedAttempts = 0;
  DateTime? _lockedUntil;
  DateTime? _backgroundedAt;

  bool get isLoaded => _loaded;
  bool get enabled =>
      (_pinHash != null && _pinHash!.isNotEmpty) || _storageError;
  bool get biometricsEnabled => _biometricsEnabled;
  int get timeoutSeconds => _timeoutSeconds;
  bool get locked => enabled && _locked;
  bool get hasStorageError => _storageError;
  int get failedAttempts => _failedAttempts;
  DateTime? get lockedUntil => _lockedUntil;

  /// Remaining lockout cooldown duration, or [Duration.zero] if not locked out.
  Duration remainingLockout({DateTime? now}) {
    final until = _lockedUntil;
    if (until == null) return Duration.zero;
    final current = now ?? DateTime.now();
    final diff = until.difference(current);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Whether PIN entry is currently throttled due to repeated wrong attempts.
  bool isLockedOut({DateTime? now}) =>
      remainingLockout(now: now) > Duration.zero;

  /// Loads persisted lock configuration once at app startup. If app lock is
  /// enabled, the app starts in the locked state.
  ///
  /// Fails **closed** if the non-secret enabled sentinel indicates App Lock
  /// was turned on but [SecureStore] cannot be read.
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    _storageError = false;
    bool sentinelEnabled = false;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      sentinelEnabled = prefs.getBool(_enabledSentinelKey) ?? false;
      _biometricsEnabled = prefs.getBool(_biometricsKey) ?? false;
      _timeoutSeconds = prefs.getInt(_timeoutKey) ?? 60;
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to read SharedPreferences metadata', e, s);
      _storageError = true;
      _locked = true;
      notifyListeners();
      return;
    }

    try {
      var hash = await SecureStore.read(_pinHashKey);
      // One-time migration from legacy SharedPreferences storage.
      if (hash == null || hash.isEmpty) {
        final legacyHash = prefs.getString(_pinHashKey);
        if (legacyHash != null && _isSupportedHashFormat(legacyHash)) {
          hash = legacyHash;
          try {
            await SecureStore.write(_pinHashKey, hash);
            await prefs.remove(_pinHashKey);
            await prefs.setBool(_enabledSentinelKey, true);
          } on Exception catch (e, s) {
            Logs().w(
              'AppLock: could not migrate legacy PIN hash into SecureStore',
              e,
              s,
            );
          } on Error catch (e, s) {
            Logs().w('AppLock: platform error migrating legacy PIN hash', e, s);
          }
        }
      }

      if (hash != null && _isSupportedHashFormat(hash)) {
        _pinHash = hash;
        _locked = true;
        if (!sentinelEnabled) {
          await _setEnabledSentinel(prefs, true);
        }
      } else if (sentinelEnabled) {
        // Enabled sentinel is set, yet the verifier is missing — fail closed.
        Logs().e('AppLock: enabled sentinel set but PIN verifier missing');
        _pinHash = null;
        _storageError = true;
        _locked = true;
      } else {
        _pinHash = null;
        _locked = false;
      }

      final rawAttempts = await SecureStore.read(_failedAttemptsKey);
      _failedAttempts = int.tryParse(rawAttempts ?? '') ?? 0;
      final rawUntil = await SecureStore.read(_lockedUntilKey);
      final untilMs = int.tryParse(rawUntil ?? '');
      _lockedUntil = untilMs != null && untilMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(untilMs)
          : null;
    } on Exception catch (e, s) {
      Logs().e('AppLock: failed to read PIN verifier from SecureStore', e, s);
      if (sentinelEnabled) {
        _storageError = true;
        _locked = true;
      } else {
        // Fallback check for legacy plaintext key if SecureStore is unavailable
        // on a headless platform where sentinel was never set.
        final legacyHash = prefs.getString(_pinHashKey);
        if (legacyHash != null && _isSupportedHashFormat(legacyHash)) {
          _pinHash = legacyHash;
          _locked = true;
        } else {
          _pinHash = null;
          _locked = false;
        }
      }
    } on Error catch (e, s) {
      Logs().e('AppLock: platform error reading SecureStore', e, s);
      if (sentinelEnabled) {
        _storageError = true;
        _locked = true;
      } else {
        _pinHash = null;
        _locked = false;
      }
    }
    notifyListeners();
  }

  /// Derives a key using RFC 2898 PBKDF2-HMAC-SHA256.
  static Uint8List pbkdf2HmacSha256({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    int keyLength = _pbkdf2KeyLengthBytes,
  }) {
    if (iterations <= 0) {
      throw ArgumentError.value(iterations, 'iterations', 'Must be positive');
    }
    if (keyLength <= 0) {
      throw ArgumentError.value(keyLength, 'keyLength', 'Must be positive');
    }
    final hmac = Hmac(sha256, password);
    const hashLen = 32; // SHA-256 digest size in bytes
    final blocks = (keyLength + hashLen - 1) ~/ hashLen;
    final out = Uint8List(blocks * hashLen);
    final saltBlock = Uint8List(salt.length + 4)
      ..setRange(0, salt.length, salt);

    for (var blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      saltBlock[salt.length] = (blockIndex >> 24) & 0xff;
      saltBlock[salt.length + 1] = (blockIndex >> 16) & 0xff;
      saltBlock[salt.length + 2] = (blockIndex >> 8) & 0xff;
      saltBlock[salt.length + 3] = blockIndex & 0xff;

      var u = hmac.convert(saltBlock).bytes;
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }
      out.setRange((blockIndex - 1) * hashLen, blockIndex * hashLen, t);
    }
    return Uint8List.sublistView(out, 0, keyLength);
  }

  /// Hashes [pin] with PBKDF2-HMAC-SHA256 and a random 128-bit salt.
  ///
  /// Encoded format: `pbkdf2_sha256$<iterations>$<saltHex>$<derivedKeyHex>`.
  static String hashPin(
    String pin, {
    String? salt,
    int iterations = defaultPbkdf2Iterations,
  }) {
    final s = salt ?? _randomSalt();
    final saltBytes = _hexToBytes(s) ?? utf8.encode(s);
    final derived = pbkdf2HmacSha256(
      password: utf8.encode(pin),
      salt: saltBytes,
      iterations: iterations,
    );
    return '$_pbkdf2Prefix\$$iterations\$$s\$${_bytesToHex(derived)}';
  }

  /// Legacy v1 hash helper retained strictly for verifying & migrating hashes
  /// persisted by versions prior to v0.4.0.
  @visibleForTesting
  static String legacySha256HashPin(String pin, {required String salt}) {
    final digest = sha256.convert(utf8.encode('$salt:$pin')).toString();
    return '$salt:$digest';
  }

  static bool isLegacyHash(String stored) =>
      !stored.startsWith('$_pbkdf2Prefix\$') && stored.contains(':');

  static bool _isSupportedHashFormat(String stored) {
    if (stored.startsWith('$_pbkdf2Prefix\$')) {
      final parts = stored.split(r'$');
      if (parts.length != 4) return false;
      final iterations = int.tryParse(parts[1]);
      return iterations != null &&
          iterations > 0 &&
          parts[2].isNotEmpty &&
          parts[3].length == _pbkdf2KeyLengthBytes * 2;
    }
    final sep = stored.indexOf(':');
    return sep > 0 && sep < stored.length - 1;
  }

  static String _randomSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return _bytesToHex(bytes);
  }

  static String _bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static List<int>? _hexToBytes(String hex) {
    if (hex.isEmpty || hex.length.isOdd) return null;
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final byte = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      if (byte == null) return null;
      out[i] = byte;
    }
    return out;
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Constant-time comparison against the stored PBKDF2 (or legacy SHA-256)
  /// verifier.
  bool verifyPin(String pin) {
    final stored = _pinHash;
    if (stored == null || !_isSupportedHashFormat(stored)) return false;

    if (stored.startsWith('$_pbkdf2Prefix\$')) {
      final parts = stored.split(r'$');
      final iterations = int.tryParse(parts[1]);
      if (iterations == null || iterations <= 0) return false;
      final candidate = hashPin(pin, salt: parts[2], iterations: iterations);
      return _constantTimeEquals(stored, candidate);
    }

    // Legacy v1 salted SHA-256 format (`salt:hexDigest`).
    final sep = stored.indexOf(':');
    final salt = stored.substring(0, sep);
    final candidate = legacySha256HashPin(pin, salt: salt);
    return _constantTimeEquals(stored, candidate);
  }

  Future<void> setPin(String pin) async {
    final hash = hashPin(pin, iterations: pbkdf2IterationsOverride);
    _pinHash = hash;
    _storageError = false;
    _locked = false;
    _failedAttempts = 0;
    _lockedUntil = null;
    _backgroundedAt = null;
    notifyListeners();

    try {
      await SecureStore.write(_pinHashKey, hash);
      await SecureStore.delete(_failedAttemptsKey);
      await SecureStore.delete(_lockedUntilKey);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist PIN hash to SecureStore', e, s);
    } on Error catch (e, s) {
      Logs().w('AppLock: platform error persisting PIN hash', e, s);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinHashKey); // Ensure legacy plaintext entry is gone.
      await prefs.setBool(_enabledSentinelKey, true);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to update enabled sentinel', e, s);
    }
  }

  Future<void> disable() async {
    _pinHash = null;
    _biometricsEnabled = false;
    _locked = false;
    _storageError = false;
    _failedAttempts = 0;
    _lockedUntil = null;
    _backgroundedAt = null;
    notifyListeners();

    try {
      await SecureStore.delete(_pinHashKey);
      await SecureStore.delete(_failedAttemptsKey);
      await SecureStore.delete(_lockedUntilKey);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to delete PIN hash from SecureStore', e, s);
    } on Error catch (e, s) {
      Logs().w('AppLock: platform error deleting PIN hash', e, s);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinHashKey);
      await prefs.remove(_enabledSentinelKey);
      await prefs.remove(_biometricsKey);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to clear SharedPreferences metadata', e, s);
    }
  }

  Future<void> setBiometricsEnabled(bool value) async {
    if (_biometricsEnabled == value) return;
    _biometricsEnabled = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_biometricsKey, value);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist biometrics preference', e, s);
    }
  }

  Future<void> setTimeoutSeconds(int seconds) async {
    if (_timeoutSeconds == seconds) return;
    _timeoutSeconds = seconds;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_timeoutKey, seconds);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist timeout preference', e, s);
    }
  }

  /// Attempts to unlock with [pin].
  ///
  /// When [recordFailure] is `true` (default), wrong PINs increment
  /// [failedAttempts] and engage exponential backoff once [lockoutThreshold]
  /// is reached. Set [recordFailure] to `false` only for opportunistic
  /// intermediate-length auto-checks while the user is still typing.
  bool unlockWithPin(String pin, {bool recordFailure = true, DateTime? now}) {
    final current = now ?? DateTime.now();
    if (isLockedOut(now: current)) {
      return false;
    }

    if (!verifyPin(pin)) {
      if (recordFailure) {
        _failedAttempts++;
        if (_failedAttempts >= lockoutThreshold) {
          final idx = (_failedAttempts - lockoutThreshold).clamp(
            0,
            lockoutScheduleSeconds.length - 1,
          );
          _lockedUntil = current.add(
            Duration(seconds: lockoutScheduleSeconds[idx]),
          );
        }
        unawaited(_persistLockoutState());
        notifyListeners();
      }
      return false;
    }

    // Transparently upgrade legacy SHA-256 hashes to PBKDF2-HMAC-SHA256.
    final currentHash = _pinHash;
    if (currentHash != null && isLegacyHash(currentHash)) {
      final upgraded = hashPin(pin, iterations: pbkdf2IterationsOverride);
      _pinHash = upgraded;
      unawaited(_persistUpgradedHash(upgraded));
    }

    _locked = false;
    _storageError = false;
    _failedAttempts = 0;
    _lockedUntil = null;
    _backgroundedAt = null;
    unawaited(_clearLockoutState());
    notifyListeners();
    return true;
  }

  void unlockAfterBiometrics() {
    if (!_locked) return;
    _locked = false;
    _failedAttempts = 0;
    _lockedUntil = null;
    _backgroundedAt = null;
    unawaited(_clearLockoutState());
    notifyListeners();
  }

  void lockNow() {
    if (!enabled || _locked) return;
    _locked = true;
    notifyListeners();
  }

  void onAppBackgrounded({DateTime? now}) {
    if (!enabled || _locked) return;
    _backgroundedAt ??= now ?? DateTime.now();
  }

  void onAppResumed({DateTime? now}) {
    if (!enabled || _locked) {
      _backgroundedAt = null;
      return;
    }
    final pausedAt = _backgroundedAt;
    _backgroundedAt = null;
    if (pausedAt == null) return;
    final elapsed = (now ?? DateTime.now()).difference(pausedAt).inSeconds;
    if (elapsed >= _timeoutSeconds) {
      _locked = true;
      notifyListeners();
    }
  }

  Future<bool> canAuthenticateBiometrics() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final supported = await _channel.invokeMethod<bool>('canAuthenticate');
      return supported ?? false;
    } on PlatformException catch (e, s) {
      Logs().w('AppLock: biometric availability check failed', e, s);
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> authenticateBiometrics({
    required String title,
    required String cancelLabel,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('authenticate', {
        'title': title,
        'cancel': cancelLabel,
      });
      if (ok == true) {
        unlockAfterBiometrics();
        return true;
      }
      return false;
    } on PlatformException catch (e, s) {
      Logs().w('AppLock: biometric authentication failed', e, s);
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _setEnabledSentinel(SharedPreferences prefs, bool value) async {
    try {
      await prefs.setBool(_enabledSentinelKey, value);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist enabled sentinel', e, s);
    }
  }

  Future<void> _persistUpgradedHash(String upgraded) async {
    try {
      await SecureStore.write(_pinHashKey, upgraded);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinHashKey);
      await prefs.setBool(_enabledSentinelKey, true);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist upgraded PBKDF2 PIN hash', e, s);
    } on Error catch (e, s) {
      Logs().w('AppLock: platform error persisting upgraded PIN hash', e, s);
    }
  }

  Future<void> _persistLockoutState() async {
    try {
      await SecureStore.write(_failedAttemptsKey, '$_failedAttempts');
      final until = _lockedUntil;
      if (until != null) {
        await SecureStore.write(
          _lockedUntilKey,
          '${until.millisecondsSinceEpoch}',
        );
      } else {
        await SecureStore.delete(_lockedUntilKey);
      }
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to persist lockout state', e, s);
    } on Error catch (e, s) {
      Logs().w('AppLock: platform error persisting lockout state', e, s);
    }
  }

  Future<void> _clearLockoutState() async {
    try {
      await SecureStore.delete(_failedAttemptsKey);
      await SecureStore.delete(_lockedUntilKey);
    } on Exception catch (e, s) {
      Logs().w('AppLock: failed to clear lockout state', e, s);
    } on Error catch (e, s) {
      Logs().w('AppLock: platform error clearing lockout state', e, s);
    }
  }

  @visibleForTesting
  void resetForTest({int pbkdf2Iterations = defaultPbkdf2Iterations}) {
    pbkdf2IterationsOverride = pbkdf2Iterations;
    _pinHash = null;
    _biometricsEnabled = false;
    _timeoutSeconds = 60;
    _locked = false;
    _loaded = false;
    _storageError = false;
    _failedAttempts = 0;
    _lockedUntil = null;
    _backgroundedAt = null;
  }
}
