import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/matrix.dart';

typedef CryptoIdentityState = ({
  bool keyBackupEnabled,
  bool crossSigningEnabled,
  bool initialized,
  bool connected,
});

/// Widget-free controller owning crypto identity state, homeserver device
/// sessions, and busy/error lifecycle for `SecurityPage`.
class SecurityController extends ChangeNotifier {
  SecurityController(this.client);

  final Client client;

  CryptoIdentityState? _identityState;
  CryptoIdentityState? get identityState => _identityState;

  List<Device> _serverDevices = const [];
  List<Device> get serverDevices => _serverDevices;

  Object? _error;
  Object? get error => _error;

  bool _loading = true;
  bool get loading => _loading;

  bool _working = false;
  bool get working => _working;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool get hasEncryption => client.encryption != null;

  /// Loads crypto identity state and the account's active device roster from
  /// the homeserver in parallel.
  Future<void> load() async {
    _loading = true;
    _error = null;
    _notify();
    try {
      final results = await Future.wait([
        if (hasEncryption)
          client.getCryptoIdentityState().timeout(const Duration(seconds: 30))
        else
          Future<CryptoIdentityState?>.value(null),
        client
            .getDevices()
            .timeout(const Duration(seconds: 20))
            .catchError((_) => null),
      ]);
      if (_disposed) return;
      _identityState = results[0] as CryptoIdentityState?;
      _serverDevices = List<Device>.unmodifiable(
        (results[1] as List<Device>?) ?? const [],
      );
      _loading = false;
      _notify();
    } catch (error) {
      if (_disposed) return;
      _error = error;
      _loading = false;
      _notify();
    }
  }

  /// Runs a long-running crypto or device operation while holding [working].
  Future<T> runWorking<T>(Future<T> Function() action) async {
    _working = true;
    _notify();
    try {
      return await action();
    } finally {
      _working = false;
      _notify();
    }
  }

  /// Renames [deviceId] on the homeserver and refreshes the device list.
  Future<void> renameDevice(String deviceId, String displayName) async {
    await runWorking(() async {
      await client.updateDevice(deviceId, displayName: displayName);
    });
    await load();
  }

  /// Deletes [deviceId] on the homeserver (passing optional UIA [auth]) and
  /// refreshes the device list.
  Future<void> deleteDevice(String deviceId, {AuthenticationData? auth}) async {
    await runWorking(() async {
      await client.deleteDevice(deviceId, auth: auth);
    });
    await load();
  }

  /// Sorts devices with the current device pinned first, followed by
  /// most-recently-seen devices descending.
  List<Device> sortedServerDevices() {
    final ownId = client.deviceID;
    final list = List<Device>.of(_serverDevices);
    list.sort((a, b) {
      if (a.deviceId == ownId && b.deviceId != ownId) return -1;
      if (b.deviceId == ownId && a.deviceId != ownId) return 1;
      return (b.lastSeenTs ?? 0).compareTo(a.lastSeenTs ?? 0);
    });
    return list;
  }
}
