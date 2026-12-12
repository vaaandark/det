import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart' show Logs;

/// Abstract key-value store backed by the platform OS keystore / keychain.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production implementation backed by [FlutterSecureStorage] (Android
/// Keystore, iOS/macOS Keychain, Linux libsecret, Windows Credential Manager,
/// Web Crypto API).
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  const FlutterSecureKeyValueStore([
    this._storage = const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
      mOptions: MacOsOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// In-memory [SecureKeyValueStore] for deterministic unit & widget tests.
class MemorySecureKeyValueStore implements SecureKeyValueStore {
  MemorySecureKeyValueStore([Map<String, String>? initial])
    : _data = Map<String, String>.from(initial ?? const {});

  final Map<String, String> _data;
  bool throwOnRead = false;
  bool throwOnWrite = false;
  bool throwOnDelete = false;

  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_data);

  @override
  Future<String?> read(String key) async {
    if (throwOnRead) {
      throw StateError('Simulated secure storage read failure');
    }
    return _data[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (throwOnWrite) {
      throw StateError('Simulated secure storage write failure');
    }
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (throwOnDelete) {
      throw StateError('Simulated secure storage delete failure');
    }
    _data.remove(key);
  }
}

/// Central vault for security-sensitive material (App Lock PIN KDF verifier,
/// lockout counters, and per-account session token backups).
class SecureStore {
  SecureStore._();

  static SecureKeyValueStore _store = const FlutterSecureKeyValueStore();

  /// Active underlying keystore implementation.
  static SecureKeyValueStore get backend => _store;

  /// Overrides the backing store in tests. Pass `null` to restore production.
  @visibleForTesting
  static void setBackendForTest(SecureKeyValueStore? store) {
    _store = store ?? const FlutterSecureKeyValueStore();
  }

  static String _sessionTokenKey(String accountId) =>
      'det.session.accessToken.$accountId';

  static String _sessionDeviceKey(String accountId) =>
      'det.session.deviceId.$accountId';

  static Future<String?> read(String key) => _store.read(key);

  static Future<void> write(String key, String value) =>
      _store.write(key, value);

  static Future<void> delete(String key) => _store.delete(key);

  /// Vaults [accessToken] (and optional [deviceId]) for [accountId] in the
  /// platform keystore so sessions can recover if the local cache is cleared.
  ///
  /// Logs a warning rather than crashing if the host OS lacks an active
  /// keyring daemon (for example, headless Linux environments).
  static Future<bool> storeSessionToken(
    String accountId,
    String accessToken, {
    String? deviceId,
  }) async {
    if (accountId.isEmpty || accessToken.isEmpty) return false;
    try {
      await _store.write(_sessionTokenKey(accountId), accessToken);
      if (deviceId != null && deviceId.isNotEmpty) {
        await _store.write(_sessionDeviceKey(accountId), deviceId);
      }
      return true;
    } on Exception catch (e, s) {
      Logs().w(
        'SecureStore: failed to store session token for $accountId',
        e,
        s,
      );
      return false;
    } on Error catch (e, s) {
      Logs().w(
        'SecureStore: platform error storing session token for $accountId',
        e,
        s,
      );
      return false;
    }
  }

  /// Reads the vaulted session access token for [accountId], if present.
  static Future<String?> readSessionToken(String accountId) async {
    if (accountId.isEmpty) return null;
    try {
      return await _store.read(_sessionTokenKey(accountId));
    } on Exception catch (e, s) {
      Logs().w(
        'SecureStore: failed to read session token for $accountId',
        e,
        s,
      );
      return null;
    } on Error catch (e, s) {
      Logs().w(
        'SecureStore: platform error reading session token for $accountId',
        e,
        s,
      );
      return null;
    }
  }

  /// Reads the vaulted device ID for [accountId], if present.
  static Future<String?> readSessionDeviceId(String accountId) async {
    if (accountId.isEmpty) return null;
    try {
      return await _store.read(_sessionDeviceKey(accountId));
    } on Exception catch (e, s) {
      Logs().w(
        'SecureStore: failed to read session deviceId for $accountId',
        e,
        s,
      );
      return null;
    } on Error catch (e, s) {
      Logs().w(
        'SecureStore: platform error reading session deviceId for $accountId',
        e,
        s,
      );
      return null;
    }
  }

  /// Removes the vaulted session credentials for [accountId] on logout.
  static Future<void> deleteSessionToken(String accountId) async {
    if (accountId.isEmpty) return;
    try {
      await _store.delete(_sessionTokenKey(accountId));
      await _store.delete(_sessionDeviceKey(accountId));
    } on Exception catch (e, s) {
      Logs().w(
        'SecureStore: failed to delete session token for $accountId',
        e,
        s,
      );
    } on Error catch (e, s) {
      Logs().w(
        'SecureStore: platform error deleting session token for $accountId',
        e,
        s,
      );
    }
  }
}
