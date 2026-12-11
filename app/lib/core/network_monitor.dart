import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        ChangeNotifier,
        TargetPlatform,
        ValueNotifier,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:matrix/matrix.dart';

import 'proxy_config.dart';

/// High-level connectivity state surfaced to the UI.
enum SyncConnectionState {
  /// First sync after launch is in flight.
  connecting,

  /// Synced and healthy (idle or long-polling normally).
  connected,

  /// Actively reconnecting after an interruption, resume, or network switch.
  reconnecting,

  /// OS reports no active internet connection.
  offline,

  /// Online according to the OS, but the latest Matrix sync failed.
  error,
}

/// Pure decision helper: should resuming the app trigger an immediate socket
/// reset + sync restart?
bool shouldReconnectOnResume({
  required Duration? pausedDuration,
  required SyncConnectionState currentState,
  required bool isOnline,
}) {
  if (!isOnline) return false;
  if (currentState != SyncConnectionState.connected) return true;
  if (pausedDuration == null) return false;
  return pausedDuration >= const Duration(seconds: 2);
}

/// Pure decision helper: did an OS network callback represent a recovery or
/// interface handoff (e.g. WiFi ↔ 5G) that warrants resetting sockets?
bool shouldReconnectOnNetworkChange({
  required bool wasOnline,
  required bool isOnline,
  required String? previousNetworkId,
  required String? nextNetworkId,
  required String? previousTransport,
  required String? nextTransport,
}) {
  if (!isOnline) return false;
  if (!wasOnline) return true;
  if (previousNetworkId != null &&
      previousNetworkId.isNotEmpty &&
      nextNetworkId != null &&
      nextNetworkId.isNotEmpty &&
      previousNetworkId != nextNetworkId) {
    return true;
  }
  if (previousTransport != null &&
      previousTransport.isNotEmpty &&
      nextTransport != null &&
      nextTransport.isNotEmpty &&
      previousTransport != nextTransport) {
    return true;
  }
  return false;
}

/// Coordinates Android native `ConnectivityManager` events, Flutter lifecycle
/// resume events, Matrix SDK sync status, and socket resets so mobile network
/// transitions (WiFi ↔ 5G, Doze wakeup, airplane mode) recover in < 1 second
/// instead of stalling on zombie 30–40s long-poll TCP sockets.
class DetNetworkController extends ChangeNotifier {
  DetNetworkController._();

  static final DetNetworkController instance = DetNetworkController._();

  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/network',
  );

  /// Incremented whenever the client recovers from an offline/error state or
  /// completes an explicit reconnect, so open timelines & failed image widgets
  /// can automatically retry without manual user intervention.
  final ValueNotifier<int> reconnectEpoch = ValueNotifier<int>(0);

  Client? _client;
  StreamSubscription<SyncStatusUpdate>? _syncSub;
  Timer? _retryTimer;
  Future<void>? _reconnectingFuture;
  bool _channelReady = false;

  bool _isOnline = true;
  String? _networkId;
  String? _transport;
  DateTime? _pausedAt;
  DateTime? _lastSyncedAt;
  int _consecutiveErrors = 0;
  bool _hadSyncInterruption = false;
  SyncConnectionState _state = SyncConnectionState.connecting;
  String? _lastError;

  bool get isOnline => _isOnline;
  SyncConnectionState get state => _state;
  String? get lastError => _lastError;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Attaches monitoring to the active Matrix [client].
  void attach(Client client) {
    if (identical(_client, client)) return;
    _syncSub?.cancel();
    _retryTimer?.cancel();
    _client = client;
    _consecutiveErrors = 0;
    _hadSyncInterruption = false;
    _lastError = null;
    _state = client.prevBatch != null
        ? SyncConnectionState.connected
        : SyncConnectionState.connecting;

    _syncSub = client.onSyncStatus.stream.listen(_handleSyncStatus);
    _initNativeChannel();
    notifyListeners();
  }

  /// Detaches from the current client (e.g. during account switch / dispose).
  void detach(Client client) {
    if (!identical(_client, client)) return;
    _syncSub?.cancel();
    _syncSub = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _client = null;
  }

  void _initNativeChannel() {
    if (_channelReady || !_isAndroid) return;
    _channelReady = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNetworkChanged' && call.arguments is Map) {
        _handleNativeNetworkPayload(
          Map<String, dynamic>.from(call.arguments as Map),
        );
      }
    });
    unawaited(_pollAndroidStatus());
  }

  Future<void> _pollAndroidStatus() async {
    if (!_isAndroid) return;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'checkStatus',
      );
      if (raw != null) {
        _handleNativeNetworkPayload(raw);
      }
    } catch (_) {
      // Safe fallback in headless tests or unsupported hosts.
    }
  }

  void _handleNativeNetworkPayload(Map<String, dynamic> payload) {
    final nextOnline = payload['online'] != false;
    final nextTransport = (payload['transport'] as String?) ?? '';
    final nextNetworkId = (payload['networkId'] as String?) ?? '';

    final wasOnline = _isOnline;
    final prevId = _networkId;
    final prevTransport = _transport;

    _isOnline = nextOnline;
    if (nextTransport.isNotEmpty) _transport = nextTransport;
    if (nextNetworkId.isNotEmpty) _networkId = nextNetworkId;

    if (!nextOnline) {
      _retryTimer?.cancel();
      _hadSyncInterruption = true;
      _setState(SyncConnectionState.offline);
      DetProxy.resetConnections();
      return;
    }

    final shouldBounce = shouldReconnectOnNetworkChange(
      wasOnline: wasOnline,
      isOnline: nextOnline,
      previousNetworkId: prevId,
      nextNetworkId: nextNetworkId,
      previousTransport: prevTransport,
      nextTransport: nextTransport,
    );
    if (shouldBounce && _client != null) {
      unawaited(reconnectNow(_client));
    } else if (_state == SyncConnectionState.offline) {
      _setState(SyncConnectionState.reconnecting);
      if (_client != null) unawaited(reconnectNow(_client));
    }
  }

  /// Called by [DetRoot]'s `WidgetsBindingObserver`.
  void onAppLifecycleChanged(AppLifecycleState lifecycleState) {
    switch (lifecycleState) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _pausedAt ??= DateTime.now();
      case AppLifecycleState.resumed:
        final pausedFor = _pausedAt == null
            ? null
            : DateTime.now().difference(_pausedAt!);
        _pausedAt = null;
        unawaited(_handleResume(pausedFor));
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _handleResume(Duration? pausedFor) async {
    await _pollAndroidStatus();
    final client = _client;
    if (client == null || !client.isLogged()) return;
    if (shouldReconnectOnResume(
      pausedDuration: pausedFor,
      currentState: _state,
      isOnline: _isOnline,
    )) {
      await reconnectNow(client);
    }
  }

  void _handleSyncStatus(SyncStatusUpdate update) {
    switch (update.status) {
      case SyncStatus.finished:
        _retryTimer?.cancel();
        _consecutiveErrors = 0;
        _lastError = null;
        _lastSyncedAt = DateTime.now();
        final recovered =
            _hadSyncInterruption || _state != SyncConnectionState.connected;
        _hadSyncInterruption = false;
        _setState(SyncConnectionState.connected);
        if (recovered) {
          reconnectEpoch.value++;
        }
      case SyncStatus.waitingForResponse:
      case SyncStatus.processing:
      case SyncStatus.cleaningUp:
        if (!_isOnline) {
          _setState(SyncConnectionState.offline);
        } else if (_state == SyncConnectionState.error ||
            _state == SyncConnectionState.offline) {
          _setState(SyncConnectionState.reconnecting);
        }
      case SyncStatus.error:
        _hadSyncInterruption = true;
        _consecutiveErrors++;
        _lastError = update.error?.exception.toString();
        if (!_isOnline) {
          _setState(SyncConnectionState.offline);
        } else {
          _setState(SyncConnectionState.error);
          _scheduleFastRetry();
        }
    }
  }

  void _scheduleFastRetry() {
    _retryTimer?.cancel();
    final client = _client;
    if (client == null || !client.isLogged() || !_isOnline) return;
    // Fast exponential backoff: 2s, 4s, 8s, capped at 15s, flushing dead
    // keep-alive sockets before each reconnect attempt.
    final seconds = switch (_consecutiveErrors) {
      <= 1 => 2,
      2 => 4,
      3 => 8,
      _ => 15,
    };
    _retryTimer = Timer(Duration(seconds: seconds), () {
      if (_isOnline &&
          _client != null &&
          (_state == SyncConnectionState.error ||
              _state == SyncConnectionState.reconnecting)) {
        unawaited(reconnectNow(_client));
      }
    });
  }

  /// Tears down stale sockets and restarts the Matrix sync loop immediately.
  ///
  /// Single-flight: concurrent calls await the same reconnect attempt.
  Future<void> reconnectNow([Client? target]) {
    final client = target ?? _client;
    if (client == null || !client.isLogged()) return Future.value();
    if (!_isOnline) {
      _setState(SyncConnectionState.offline);
      return Future.value();
    }
    final existing = _reconnectingFuture;
    if (existing != null) return existing;

    final future = _doReconnect(client).whenComplete(() {
      _reconnectingFuture = null;
    });
    _reconnectingFuture = future;
    return future;
  }

  Future<void> _doReconnect(Client client) async {
    _retryTimer?.cancel();
    _hadSyncInterruption = true;
    _setState(SyncConnectionState.reconnecting);
    try {
      // 1. Drop dead keep-alive / half-open TCP sockets immediately so any
      //    hung long-poll fails right away instead of stalling for 40s.
      DetProxy.resetConnections();
      // 2. Abort the old sync loop and start a fresh one on a clean socket.
      await client.abortSync();
      if (!client.isLogged()) return;
      client.backgroundSync = true;
      await client
          .oneShotSync(timeout: const Duration(seconds: 8))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      // SyncStatus.error handler already transitions state and schedules retry.
    }
  }

  void _setState(SyncConnectionState next) {
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }

  @visibleForTesting
  void setTestState({
    bool? isOnline,
    SyncConnectionState? state,
    String? lastError,
  }) {
    if (isOnline != null) _isOnline = isOnline;
    if (state != null) _state = state;
    _lastError = lastError;
    notifyListeners();
  }
}
