import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cross-platform PIN & Android Biometric App Lock state (matching Element X).
///
/// The PIN is stored as a salted SHA-256 digest (`salt:hexDigest`) in
/// [SharedPreferences], never in plaintext.
class AppLockService extends ChangeNotifier {
  AppLockService._();

  static final AppLockService instance = AppLockService._();

  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/app_lock',
  );

  static const String _pinHashKey = 'security.appLock.pinHash';
  static const String _biometricsKey = 'security.appLock.biometrics';
  static const String _timeoutKey = 'security.appLock.timeoutSec';

  String? _pinHash;
  bool _biometricsEnabled = false;
  int _timeoutSeconds = 60;
  bool _locked = false;
  bool _loaded = false;
  DateTime? _backgroundedAt;

  bool get isLoaded => _loaded;
  bool get enabled => _pinHash != null && _pinHash!.isNotEmpty;
  bool get biometricsEnabled => _biometricsEnabled;
  int get timeoutSeconds => _timeoutSeconds;
  bool get locked => enabled && _locked;

  /// Loads persisted lock configuration once at app startup. If app lock is
  /// enabled, the app starts in the locked state.
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hash = prefs.getString(_pinHashKey);
      _pinHash = (hash != null && hash.contains(':')) ? hash : null;
      _biometricsEnabled = prefs.getBool(_biometricsKey) ?? false;
      _timeoutSeconds = prefs.getInt(_timeoutKey) ?? 60;
      _locked = enabled;
    } catch (_) {
      _pinHash = null;
      _locked = false;
    }
    notifyListeners();
  }

  /// Hashes [pin] with a random 128-bit hex salt.
  static String hashPin(String pin, {String? salt}) {
    final s = salt ?? _randomSalt();
    final digest = sha256.convert(utf8.encode('$s:$pin')).toString();
    return '$s:$digest';
  }

  static String _randomSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Constant-time comparison against the stored salted digest.
  bool verifyPin(String pin) {
    final stored = _pinHash;
    if (stored == null || !stored.contains(':')) return false;
    final sep = stored.indexOf(':');
    final salt = stored.substring(0, sep);
    final candidate = hashPin(pin, salt: salt);
    if (candidate.length != stored.length) return false;
    var diff = 0;
    for (var i = 0; i < stored.length; i++) {
      diff |= stored.codeUnitAt(i) ^ candidate.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> setPin(String pin) async {
    final hash = hashPin(pin);
    _pinHash = hash;
    _locked = false;
    _backgroundedAt = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pinHashKey, hash);
    } catch (_) {}
  }

  Future<void> disable() async {
    _pinHash = null;
    _biometricsEnabled = false;
    _locked = false;
    _backgroundedAt = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinHashKey);
      await prefs.remove(_biometricsKey);
    } catch (_) {}
  }

  Future<void> setBiometricsEnabled(bool value) async {
    if (_biometricsEnabled == value) return;
    _biometricsEnabled = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_biometricsKey, value);
    } catch (_) {}
  }

  Future<void> setTimeoutSeconds(int seconds) async {
    if (_timeoutSeconds == seconds) return;
    _timeoutSeconds = seconds;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_timeoutKey, seconds);
    } catch (_) {}
  }

  bool unlockWithPin(String pin) {
    if (!verifyPin(pin)) return false;
    _locked = false;
    _backgroundedAt = null;
    notifyListeners();
    return true;
  }

  void unlockAfterBiometrics() {
    if (!_locked) return;
    _locked = false;
    _backgroundedAt = null;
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
    } catch (_) {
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
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  void resetForTest() {
    _pinHash = null;
    _biometricsEnabled = false;
    _timeoutSeconds = 60;
    _locked = false;
    _loaded = false;
    _backgroundedAt = null;
  }
}
