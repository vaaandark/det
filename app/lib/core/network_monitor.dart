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

import 'network_bridge.dart';
import 'proxy_config.dart';
import 'sliding_sync.dart';

import 'det_client.dart';
import 'error_log.dart';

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
///
/// Mobile OSes (Android/iOS) suspend sockets quickly in the background, whereas
/// desktop windows and browser tabs routinely fire `hidden` → `resumed` on
/// ordinary focus/tab switches while their HTTP/2 connections remain healthy.
bool shouldReconnectOnResume({
  required Duration? pausedDuration,
  required SyncConnectionState currentState,
  required bool isOnline,
  bool isMobile = true,
  Duration? lastSyncedAge,
}) {
  if (!isOnline) return false;
  if (currentState != SyncConnectionState.connected) return true;
  if (isMobile &&
      lastSyncedAge != null &&
      lastSyncedAge >= const Duration(seconds: 40)) {
    return true;
  }
  if (pausedDuration == null) return false;
  final threshold = isMobile
      ? const Duration(seconds: 5)
      : const Duration(seconds: 60);
  return pausedDuration >= threshold;
}

/// Pure decision helper: did an OS network callback represent a recovery,
/// validation completion (DNS/route ready), or interface handoff (WiFi ↔ 5G)
/// that warrants resetting sockets?
bool shouldReconnectOnNetworkChange({
  required bool wasOnline,
  required bool isOnline,
  required String? previousNetworkId,
  required String? nextNetworkId,
  required String? previousTransport,
  required String? nextTransport,
  bool wasValidated = true,
  bool isValidated = true,
}) {
  if (!isOnline) return false;
  if (!wasOnline) return true;
  if (!wasValidated && isValidated) return true;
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
  bool _webBridgeReady = false;

  bool _isOnline = true;
  bool _isValidated = true;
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

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Attaches monitoring to the active Matrix [client].
  void attach(Client client) {
    if (identical(_client, client)) return;
    _syncSub?.cancel();
    _retryTimer?.cancel();
    _client = client;
    _consecutiveErrors = 0;
    _hadSyncInterruption = false;
    _lastError = null;
    _state = (client.prevBatch != null || client.rooms.isNotEmpty)
        ? SyncConnectionState.connected
        : SyncConnectionState.connecting;

    _syncSub = client.onSyncStatus.stream.listen(_handleSyncStatus);
    _initNativeChannel();
    _initWebBridge();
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

  void _initWebBridge() {
    if (_webBridgeReady || !kIsWeb) return;
    _webBridgeReady = true;
    final initialOnline = currentWebOnlineStatus();
    if (initialOnline == false) {
      _handleWebOnlineChanged(false);
    }
    listenWebOnlineStatus(_handleWebOnlineChanged);
  }

  void _handleWebOnlineChanged(bool online) {
    _handleNativeNetworkPayload({
      'online': online,
      'validated': online,
      'transport': online ? 'web' : 'none',
      'networkId': online ? 'web' : '',
    });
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
    } on Object catch (e, s) {
      DetErrorLog.warn('network_monitor:216', e, s);
      // Safe fallback in headless tests or unsupported hosts.
    }
  }

  void _handleNativeNetworkPayload(Map<String, dynamic> payload) {
    final nextOnline = payload['online'] != false;
    final nextValidated = payload['validated'] != false;
    final nextTransport = (payload['transport'] as String?) ?? '';
    final nextNetworkId = (payload['networkId'] as String?) ?? '';

    final wasOnline = _isOnline;
    final wasValidated = _isValidated;
    final prevId = _networkId;
    final prevTransport = _transport;

    _isOnline = nextOnline;
    _isValidated = nextValidated;
    if (nextTransport.isNotEmpty) _transport = nextTransport;
    if (nextNetworkId.isNotEmpty) _networkId = nextNetworkId;

    if (!nextOnline) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _hadSyncInterruption = true;
      _setState(SyncConnectionState.offline);
      final client = _client;
      if (client != null) {
        client.backgroundSync = false;
      }
      SlidingSyncController.instance.setOfflinePaused(true);
      DetProxy.resetConnections();
      return;
    }

    final shouldBounce = shouldReconnectOnNetworkChange(
      wasOnline: wasOnline,
      isOnline: nextOnline,
      wasValidated: wasValidated,
      isValidated: nextValidated,
      previousNetworkId: prevId,
      nextNetworkId: nextNetworkId,
      previousTransport: prevTransport,
      nextTransport: nextTransport,
    );
    if ((shouldBounce ||
            _state == SyncConnectionState.offline ||
            _state == SyncConnectionState.error) &&
        _client != null) {
      unawaited(reconnectNow(_client));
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
    final lastSyncedAge = _lastSyncedAt == null
        ? null
        : DateTime.now().difference(_lastSyncedAt!);
    if (shouldReconnectOnResume(
      pausedDuration: pausedFor,
      currentState: _state,
      isOnline: _isOnline,
      isMobile: _isMobile,
      lastSyncedAge: lastSyncedAge,
    )) {
      final silent = _state == SyncConnectionState.connected;
      await reconnectNow(client, silent);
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
        } else if (_reconnectingFuture == null &&
            _state == SyncConnectionState.offline) {
          _setState(SyncConnectionState.reconnecting);
        }
      case SyncStatus.error:
        // Ignore SyncConnectionException emitted by an old long-poll socket
        // that we intentionally aborted during reconnectNow(), or a stale error
        // arriving right after a fresh sync already succeeded.
        if (_reconnectingFuture != null) return;
        final syncedAt = _lastSyncedAt;
        if (syncedAt != null &&
            DateTime.now().difference(syncedAt) <
                const Duration(milliseconds: 800)) {
          return;
        }
        _hadSyncInterruption = true;
        _consecutiveErrors++;
        _lastError = update.error?.exception.toString();
        if (!_isOnline) {
          _setState(SyncConnectionState.offline);
        } else if (_consecutiveErrors == 1 &&
            _state == SyncConnectionState.connected &&
            _client != null) {
          // A single idle long-poll drop (e.g. proxy/NAT timeout) recovers
          // silently on a clean socket without flashing an error banner.
          unawaited(reconnectNow(_client, true));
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
      _retryTimer = null;
      if (_isOnline &&
          _client != null &&
          _reconnectingFuture == null &&
          (_state == SyncConnectionState.error ||
              _state == SyncConnectionState.reconnecting)) {
        unawaited(reconnectNow(_client));
      }
    });
  }

  /// Tears down stale sockets and restarts the Matrix sync loop immediately.
  ///
  /// When [silent] is `true` (routine foreground resume or first transient
  /// long-poll drop), the UI stays calm unless the fast `timeout=0` probe takes
  /// longer than 700 ms or fails.
  ///
  /// Single-flight: concurrent calls await the same reconnect attempt.
  Future<void> reconnectNow([Client? target, bool silent = false]) {
    final client = target ?? _client;
    if (client == null || !client.isLogged()) return Future.value();
    if (!_isOnline) {
      _setState(SyncConnectionState.offline);
      return Future.value();
    }
    final existing = _reconnectingFuture;
    if (existing != null) return existing;

    final future = _doReconnect(client, silent: silent).whenComplete(() {
      _reconnectingFuture = null;
    });
    _reconnectingFuture = future;
    return future;
  }

  Future<void> _doReconnect(Client client, {required bool silent}) async {
    _retryTimer?.cancel();
    Timer? revealTimer;
    if (!silent) {
      _setState(SyncConnectionState.reconnecting);
    } else {
      revealTimer = Timer(const Duration(milliseconds: 700), () {
        if (_reconnectingFuture != null &&
            _isOnline &&
            _state == SyncConnectionState.connected) {
          _setState(SyncConnectionState.reconnecting);
        }
      });
    }
    var succeeded = false;
    final useSlidingSync = SlidingSyncController.instance.isSlidingSyncActive;
    try {
      if (useSlidingSync) {
        // Sliding Sync owns its own long-poll socket; reset connections and
        // wake its poll loop with an immediate timeout=0 probe without
        // re-enabling the built-in standard /sync. SyncStatus.finished will
        // transition state back to connected and bump reconnectEpoch once the
        // homeserver actually responds.
        DetProxy.resetConnections();
        if (!client.isLogged()) return;
        SlidingSyncController.instance.setOfflinePaused(false);
        SlidingSyncController.instance.reconnectNow();
        succeeded = true;
        return;
      }
      // 1. Stop the old sync loop first, then force-close dead keep-alive sockets.
      await client.abortSync();
      DetProxy.resetConnections();
      if (!client.isLogged()) return;
      // 2. Probe with timeout=0 BEFORE re-enabling backgroundSync so the
      //    homeserver answers immediately (~50-200 ms) instead of holding a
      //    30-second long-poll open while the UI is stuck on "Reconnecting…".
      await client
          .oneShotSync(timeout: Duration.zero)
          .timeout(const Duration(seconds: 12));
      succeeded = true;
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
    } catch (error) {
      _hadSyncInterruption = true;
      _consecutiveErrors++;
      _lastError = error.toString();
      if (!_isOnline) {
        _setState(SyncConnectionState.offline);
      } else {
        _setState(SyncConnectionState.error);
        _scheduleFastRetry();
      }
    } finally {
      revealTimer?.cancel();
      // Only resume the 30s background long-poll loop once the fast probe
      // succeeded; on failure keep backgroundSync paused so our fast retry
      // timer and Android NetworkCallback drive clean retries without fighting
      // a hung 30s SDK sync loop. Also never re-enable standard backgroundSync
      // while Sliding Sync is suppressing it.
      final suppressed =
          client is DetMatrixClient && client.suppressStandardSync;
      if (!useSlidingSync &&
          !suppressed &&
          succeeded &&
          client.isLogged() &&
          _isOnline) {
        client.backgroundSync = true;
      }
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
