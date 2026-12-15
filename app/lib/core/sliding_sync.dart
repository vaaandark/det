import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, compute, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'det_client.dart';
import 'proxy_config.dart';
import 'sliding_sync_translator.dart';

import 'error_log.dart';

/// User-selectable sync transport strategy.
enum SyncTransportMode {
  /// Automatically probe `/_matrix/client/versions` for MSC4186 Simplified
  /// Sliding Sync and fall back cleanly to standard `/_matrix/client/v3/sync`
  /// when unsupported or unavailable.
  auto,

  /// Always use standard `/_matrix/client/v3/sync`.
  standardOnly,
}

/// Active runtime sync transport currently driving the attached [Client].
enum ActiveSyncTransport { standard, slidingSync }

class _CapabilityCacheEntry {
  const _CapabilityCacheEntry(this.supported, this.checkedAt);
  final bool supported;
  final DateTime checkedAt;
}

/// Threshold above which native platforms offload UTF-8 + JSON decoding of a
/// Sliding Sync response to a background isolate to avoid UI frame drops.
const int kSlidingSyncIsolateDecodeBytes = 64 * 1024;

Object? _decodeSlidingSyncJsonBytes(Uint8List bytes) {
  return jsonDecode(utf8.decode(bytes, allowMalformed: true));
}

/// Drives MSC4186 Simplified Sliding Sync on top of `package:matrix`'s
/// `Client.handleSync(...)` with automatic capability probing, sticky parameter
/// diffing, `M_UNKNOWN_POS` recovery, active-room subscriptions, progressive
/// room window expansion, and zero-friction fallback to standard `/sync`.
class SlidingSyncController extends ChangeNotifier {
  SlidingSyncController._();

  static final SlidingSyncController instance = SlidingSyncController._();

  static const String _connId = 'det-main';
  static const int _initialRoomRangeEnd = 29;
  static const int _expandedRoomRangeEnd = 99;
  static const int _maxRoomRangeEnd = 499;
  static const int _maxSubscribedRooms = 4;
  static const Duration _capabilityTtl = Duration(hours: 24);
  static const Duration _pollTimeout = Duration(seconds: 30);

  static final Map<String, _CapabilityCacheEntry> _capabilityCache = {};

  /// Injectable HTTP client factory for deterministic tests.
  @visibleForTesting
  http.Client Function() httpClientFactory = DetProxy.createHttpClient;

  /// Injectable delay helper for fast unit tests.
  @visibleForTesting
  Duration initialBackoff = const Duration(seconds: 2);

  /// Injectable long-poll timeout for tests.
  @visibleForTesting
  Duration pollTimeout = _pollTimeout;

  Client? _client;
  String _accountId = 'default';
  SyncTransportMode _mode = SyncTransportMode.auto;
  ActiveSyncTransport _activeTransport = ActiveSyncTransport.standard;
  bool? _serverSupported;
  String? _lastFallbackReason;

  StreamSubscription<LoginState>? _loginSub;
  int _generation = 0;
  bool _running = false;
  bool _offlinePaused = false;
  bool _immediateNextPoll = false;
  http.Client? _pollHttp;
  Completer<void>? _wakeCompleter;
  final List<Completer<void>> _syncOnceWaiters = <Completer<void>>[];

  String? _pos;
  String? _toDeviceSince;
  bool _didAutoExpand = false;

  int _roomRangeEnd = _initialRoomRangeEnd;
  int? _totalRoomsCount;
  int _consecutiveErrors = 0;

  // Ordered oldest → newest (LRU) of currently subscribed room IDs.
  final List<String> _subscribedRooms = <String>[];
  String? _activeTypingRoomId;

  SyncTransportMode get mode => _mode;
  ActiveSyncTransport get activeTransport => _activeTransport;
  bool get isSlidingSyncActive =>
      _activeTransport == ActiveSyncTransport.slidingSync && _running;
  bool get isOfflinePaused => _offlinePaused;
  bool? get serverSupportsSlidingSync => _serverSupported;
  String? get pos => _pos;
  int get roomRangeEnd => _roomRangeEnd;
  int? get totalRoomsCount => _totalRoomsCount;
  Set<String> get subscribedRoomIds =>
      Set<String>.unmodifiable(_subscribedRooms);
  String? get activeTypingRoomId => _activeTypingRoomId;
  String? get lastFallbackReason => _lastFallbackReason;
  int get consecutiveErrors => _consecutiveErrors;

  @visibleForTesting
  static void clearCapabilityCache() => _capabilityCache.clear();

  /// Attaches the controller to [client] and starts probing / syncing according
  /// to [mode].
  Future<void> attach(
    Client client, {
    required String accountId,
    SyncTransportMode mode = SyncTransportMode.auto,
  }) async {
    if (identical(_client, client) &&
        _accountId == accountId &&
        _mode == mode) {
      return;
    }
    await detach();
    _client = client;
    _accountId = accountId;
    _mode = mode;
    _serverSupported = null;
    _lastFallbackReason = null;

    _loginSub = client.onLoginStateChanged.stream.listen((state) {
      if (!identical(_client, client)) return;
      if (state == LoginState.loggedIn) {
        if (_mode == SyncTransportMode.auto) {
          _setStandardSyncSuppressed(client, true);
          client.backgroundSync = false;
          unawaited(client.abortSync());
        }
        unawaited(_evaluateAndStart(client));
      } else if (state == LoginState.loggedOut) {
        unawaited(_clearPersistedTokens(client));
        _stopLoop(enableStandardSync: false);
      }
    });

    if (client.isLogged()) {
      await _evaluateAndStart(client);
    } else {
      notifyListeners();
    }
  }

  /// Updates the user-selected [SyncTransportMode] live without restarting.
  Future<void> setMode(SyncTransportMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    final client = _client;
    if (client == null || !client.isLogged()) {
      notifyListeners();
      return;
    }
    if (mode == SyncTransportMode.standardOnly) {
      _lastFallbackReason = 'Disabled by user preference';
      _stopLoop(enableStandardSync: true);
    } else {
      _lastFallbackReason = null;
      await _evaluateAndStart(client);
    }
  }

  /// Detaches from the current [Client] and stops any active polling loop.
  Future<void> detach() async {
    await _loginSub?.cancel();
    _loginSub = null;
    _stopLoop(enableStandardSync: false);
    _client = null;
    _serverSupported = null;
    _totalRoomsCount = null;
    _pos = null;
    _toDeviceSince = null;
    _subscribedRooms.clear();
    _activeTypingRoomId = null;
    notifyListeners();
  }

  /// Subscribes an actively viewed room in `ChatPage` so its full state,
  /// recent timeline, receipts, and typing indicators stream immediately.
  void subscribeRoom(String roomId) {
    if (roomId.isEmpty) return;
    var changed = false;
    var addedSubscription = false;

    if (_activeTypingRoomId != roomId) {
      _activeTypingRoomId = roomId;
      changed = true;
    }

    if (_subscribedRooms.remove(roomId)) {
      _subscribedRooms.add(roomId);
    } else {
      _subscribedRooms.add(roomId);
      addedSubscription = true;
      changed = true;
      while (_subscribedRooms.length > _maxSubscribedRooms) {
        final evicted = _subscribedRooms.removeAt(0);
        if (evicted == roomId) break;
      }
    }

    if (changed && isSlidingSyncActive) {
      if (addedSubscription) {
        _immediateNextPoll = true;
      }
      _interruptPoll();
      notifyListeners();
    }
  }

  /// Clears active typing subscription when leaving [roomId] (keeps the room
  /// briefly in the LRU subscription list for snappy back-and-forth switches).
  void unsubscribeTyping(String roomId) {
    if (_activeTypingRoomId != roomId) return;
    _activeTypingRoomId = null;
    if (isSlidingSyncActive) {
      _interruptPoll();
      notifyListeners();
    }
  }

  /// Expands the sliding sync room list window when the user scrolls near the
  /// end of the currently loaded range.
  void ensureRoomWindow(int visibleEndIndex) {
    if (!isSlidingSyncActive) return;
    final total = _totalRoomsCount;
    if (total != null && total <= _roomRangeEnd + 1) return;
    final desired = (visibleEndIndex + 20).clamp(
      _initialRoomRangeEnd,
      _maxRoomRangeEnd,
    );
    final upperBound = total != null && total > 0
        ? (total - 1).clamp(_initialRoomRangeEnd, _maxRoomRangeEnd)
        : _maxRoomRangeEnd;
    final capped = desired > upperBound ? upperBound : desired;
    if (capped <= _roomRangeEnd) return;
    _roomRangeEnd = capped;
    _immediateNextPoll = true;
    _interruptPoll();
    notifyListeners();
  }

  /// Pauses or resumes the Sliding Sync poll loop when the host OS reports
  /// offline / online connectivity changes, avoiding wasted battery retries in
  /// airplane mode while waking immediately when connectivity returns.
  void setOfflinePaused(bool paused) {
    if (_offlinePaused == paused) return;
    _offlinePaused = paused;
    if (paused) {
      _completeSyncOnceWaiters();
      _closePollHttp();
      _wake();
    } else if (isSlidingSyncActive) {
      _consecutiveErrors = 0;
      _immediateNextPoll = true;
      _interruptPoll();
    }
    notifyListeners();
  }

  /// Aborts any stalled long-poll socket and immediately initiates a fresh
  /// poll (called by `DetNetworkController` on resume, Wi-Fi↔5G handoff, or
  /// proxy updates).
  void reconnectNow() {
    if (!isSlidingSyncActive) return;
    _offlinePaused = false;
    _consecutiveErrors = 0;
    _immediateNextPoll = true;
    _interruptPoll();
  }

  /// Triggers an immediate single sync cycle on whichever transport currently
  /// drives [client]:
  /// - When MSC4186 Sliding Sync is active for [client], interrupts the current
  ///   long-poll and awaits the next completed Sliding Sync tick without ever
  ///   firing a full `/_matrix/client/v3/sync`.
  /// - Otherwise delegates to `client.oneShotSync(timeout: timeout)`.
  static Future<void> syncOnce(
    Client client, {
    Duration timeout = Duration.zero,
  }) async {
    final ctrl = instance;
    if (!identical(ctrl._client, client) || !ctrl.isSlidingSyncActive) {
      // `Client.oneShotSync()` returns any already-in-flight background
      // `/v3/sync?timeout=30000` Future without overriding its timeout. When
      // the caller requests an immediate sync (`timeout == Duration.zero`)
      // while backgroundSync is active, abort the idle long-poll first so we
      // never block up to 30 seconds waiting on an empty poll.
      final wasBackgroundSync = client is DetMatrixClient
          ? client.isBackgroundSyncEnabled
          : (identical(ctrl._client, client) && client.isLogged());
      if (timeout == Duration.zero && wasBackgroundSync) {
        await client.abortSync();
        try {
          await client.oneShotSync(timeout: Duration.zero);
        } finally {
          final shouldResumeStandard =
              client.isLogged() &&
              (!identical(ctrl._client, client) || !ctrl.isSlidingSyncActive);
          if (shouldResumeStandard) {
            client.backgroundSync = true;
          }
        }
        return;
      }
      await client.oneShotSync(timeout: timeout);
      return;
    }
    if (ctrl._offlinePaused || !client.isLogged()) return;
    final waiter = Completer<void>();
    ctrl._syncOnceWaiters.add(waiter);
    ctrl._interruptPoll();
    try {
      await waiter.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      // Best-effort sync flush; keep UI responsive on slow connections.
    } finally {
      ctrl._syncOnceWaiters.remove(waiter);
    }
  }

  void _completeSyncOnceWaiters([List<Completer<void>>? subset]) {
    if (_syncOnceWaiters.isEmpty) return;
    final pending = subset ?? List<Completer<void>>.of(_syncOnceWaiters);
    for (final completer in pending) {
      _syncOnceWaiters.remove(completer);
      if (!completer.isCompleted) completer.complete();
    }
  }

  static void _setStandardSyncSuppressed(Client? client, bool suppressed) {
    if (client is DetMatrixClient) {
      client.suppressStandardSync = suppressed;
    }
  }

  Future<void> _evaluateAndStart(Client client) async {
    final myGen = ++_generation;
    if (_mode == SyncTransportMode.standardOnly) {
      _activateStandardSync(client, reason: 'Disabled by user preference');
      return;
    }

    // Pause standard /v3/sync while probing /_matrix/client/versions so large
    // accounts on MSC4186 servers never trigger a wasteful full initial /sync.
    _setStandardSyncSuppressed(client, true);
    client.backgroundSync = false;
    unawaited(client.abortSync());

    final supported = await _probeServerCapability(client);
    if (myGen != _generation ||
        !identical(_client, client) ||
        !client.isLogged()) {
      return;
    }

    _serverSupported = supported;
    if (!supported) {
      _activateStandardSync(
        client,
        reason: 'Server does not advertise $kSimplifiedSlidingSyncFeature',
      );
      return;
    }

    await _loadPersistedTokens(client);
    if (myGen != _generation ||
        !identical(_client, client) ||
        !client.isLogged()) {
      return;
    }

    _setStandardSyncSuppressed(client, true);
    client.backgroundSync = false;
    _activeTransport = ActiveSyncTransport.slidingSync;
    _lastFallbackReason = null;
    _running = true;
    _immediateNextPoll = true;
    _didAutoExpand = false;
    _roomRangeEnd = _initialRoomRangeEnd;
    _consecutiveErrors = 0;
    notifyListeners();

    unawaited(_runLoop(client, myGen));
  }

  void _activateStandardSync(Client client, {required String reason}) {
    _stopLoop(enableStandardSync: false);
    _activeTransport = ActiveSyncTransport.standard;
    _lastFallbackReason = reason;
    _setStandardSyncSuppressed(client, false);
    if (client.isLogged()) {
      client.backgroundSync = true;
    }
    notifyListeners();
  }

  void _stopLoop({required bool enableStandardSync}) {
    _generation++;
    _running = false;
    _offlinePaused = false;
    _immediateNextPoll = false;
    _completeSyncOnceWaiters();
    _closePollHttp();
    _wake();
    _activeTransport = ActiveSyncTransport.standard;
    final client = _client;
    if (enableStandardSync && client != null) {
      _setStandardSyncSuppressed(client, false);
      if (client.isLogged()) {
        client.backgroundSync = true;
      }
    }
    notifyListeners();
  }

  void _interruptPoll() {
    _closePollHttp();
    _wake();
  }

  void _closePollHttp() {
    final existing = _pollHttp;
    _pollHttp = null;
    if (existing != null) {
      try {
        existing.close();
      } on Object catch (e, s) {
        DetErrorLog.debug('sliding_sync:410', e, s);
      }
    }
  }

  void _wake() {
    final completer = _wakeCompleter;
    _wakeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _sleepInterruptible(Duration duration) async {
    final completer = Completer<void>();
    _wakeCompleter = completer;
    final timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    timer.cancel();
    if (identical(_wakeCompleter, completer)) {
      _wakeCompleter = null;
    }
  }

  Future<bool> _probeServerCapability(Client client) async {
    final hs = client.homeserver;
    if (hs == null) return false;
    final key = hs.toString();
    final cached = _capabilityCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.checkedAt) < _capabilityTtl) {
      return cached.supported;
    }

    final probeClient = httpClientFactory();
    try {
      final uri = hs.resolve('/_matrix/client/versions');
      final response = await probeClient
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      final supported = decoded is Map
          ? supportsSimplifiedSlidingSync(
              decoded.map((k, v) => MapEntry('$k', v)),
            )
          : false;
      _capabilityCache[key] = _CapabilityCacheEntry(supported, DateTime.now());
      return supported;
    } on Object catch (e, s) {
      DetErrorLog.warn('sliding_sync:464', e, s);
      return false;
    } finally {
      try {
        probeClient.close();
      } on Object catch (e, s) {
        DetErrorLog.debug('sliding_sync:469', e, s);
      }
    }
  }

  String _prefPrefix(Client client) =>
      'sliding_sync.${_accountId}_${client.userID ?? ''}_${client.deviceID ?? ''}';

  Future<void> _loadPersistedTokens(Client client) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final prefix = _prefPrefix(client);
      _pos = prefs.getString('$prefix.pos');
      _toDeviceSince = prefs.getString('$prefix.to_device_since');
    } on Object catch (e, s) {
      DetErrorLog.warn('sliding_sync:482', e, s);
      _pos = null;
      _toDeviceSince = null;
    }
  }

  Future<void> _persistTokens(
    Client client, {
    String? pos,
    String? toDeviceSince,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final prefix = _prefPrefix(client);
      if (pos != null && pos.isNotEmpty) {
        await prefs.setString('$prefix.pos', pos);
      } else if (pos == '') {
        await prefs.remove('$prefix.pos');
      }
      if (toDeviceSince != null && toDeviceSince.isNotEmpty) {
        await prefs.setString('$prefix.to_device_since', toDeviceSince);
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('sliding_sync:504', e, s);
    }
  }

  Future<void> _clearPersistedTokens(Client client) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final prefix = _prefPrefix(client);
      await prefs.remove('$prefix.pos');
      await prefs.remove('$prefix.to_device_since');
    } on Object catch (e, s) {
      DetErrorLog.warn('sliding_sync:513', e, s);
    }
  }

  Future<void> _runLoop(Client client, int gen) async {
    while (_running && gen == _generation && client.isLogged()) {
      if (_offlinePaused) {
        await _sleepInterruptible(const Duration(seconds: 30));
        continue;
      }
      final homeserver = client.homeserver;
      final token = client.accessToken;
      if (homeserver == null || token == null || token.isEmpty) {
        await _sleepInterruptible(const Duration(seconds: 1));
        continue;
      }

      final body = buildSlidingSyncRequestBody(
        connId: _connId,
        roomRangeEnd: _roomRangeEnd,
        activeSubscriptions: _subscribedRooms.toSet(),
        activeTypingRoomId: _activeTypingRoomId,
        toDeviceSince: _toDeviceSince,
      );

      final isInitial = _pos == null || _pos!.isEmpty;
      final waitersAtStart = List<Completer<void>>.of(_syncOnceWaiters);
      final forceImmediate =
          isInitial || _immediateNextPoll || waitersAtStart.isNotEmpty;
      _immediateNextPoll = false;
      final queryParams = <String, String>{
        if (!isInitial) 'pos': _pos!,
        'timeout': forceImmediate ? '0' : '${pollTimeout.inMilliseconds}',
      };
      final uri = homeserver
          .resolve(kSimplifiedSlidingSyncPath)
          .replace(queryParameters: queryParams);

      final httpClient = httpClientFactory();
      _pollHttp = httpClient;
      try {
        client.onSyncStatus.add(
          SyncStatusUpdate(SyncStatus.waitingForResponse),
        );
        final response = await httpClient
            .post(
              uri,
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(pollTimeout + const Duration(seconds: 12));

        if (!_running || gen != _generation || !client.isLogged()) break;

        if (response.statusCode >= 200 && response.statusCode < 300) {
          client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.processing));
          final bodyBytes = response.bodyBytes;
          final Object? decoded =
              (!kIsWeb && bodyBytes.length >= kSlidingSyncIsolateDecodeBytes)
              ? await compute(_decodeSlidingSyncJsonBytes, bodyBytes)
              : _decodeSlidingSyncJsonBytes(bodyBytes);
          if (decoded is! Map) {
            throw const FormatException('Unexpected Sliding Sync payload');
          }
          final knownLastEventIds = <String, String>{
            for (final room in client.rooms)
              if (room.lastEvent != null && room.lastEvent!.eventId.isNotEmpty)
                room.id: room.lastEvent!.eventId,
          };
          final Map<String, Object?> payloadMap =
              decoded is Map<String, Object?>
              ? decoded
              : decoded.map((k, v) => MapEntry('$k', v));
          final translated = translateSlidingSyncResponse(
            payloadMap,
            currentUserId: client.userID,
            knownRoomLastEventIds: knownLastEventIds,
          );

          if (translated.pos.isNotEmpty) {
            _pos = translated.pos;
          }
          if (translated.toDeviceNextBatch != null &&
              translated.toDeviceNextBatch != _toDeviceSince) {
            _toDeviceSince = translated.toDeviceNextBatch;
          }
          final reportedTotal = translated.listCounts['rooms'];
          if (reportedTotal != null) {
            _totalRoomsCount = reportedTotal;
          }

          await _applySyncUpdate(client, translated);
          await _persistTokens(
            client,
            pos: _pos,
            toDeviceSince: translated.toDeviceNextBatch,
          );

          _consecutiveErrors = 0;

          // After the fast initial window (0..29) lands, gently expand to the
          // top 100 rooms on the next poll (with timeout=0 per MSC4186) so
          // search & Spaces populate quickly without blocking 30s.
          if (!_didAutoExpand &&
              _roomRangeEnd < _expandedRoomRangeEnd &&
              (_totalRoomsCount == null ||
                  _totalRoomsCount! > _initialRoomRangeEnd + 1)) {
            _didAutoExpand = true;
            final target = _totalRoomsCount != null
                ? (_totalRoomsCount! - 1).clamp(
                    _initialRoomRangeEnd,
                    _expandedRoomRangeEnd,
                  )
                : _expandedRoomRangeEnd;
            if (target > _roomRangeEnd) {
              _roomRangeEnd = target;
              _immediateNextPoll = true;
            }
          }

          client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.finished));
          _completeSyncOnceWaiters(waitersAtStart);
          notifyListeners();
          continue;
        }

        // Parse Matrix error code when available.
        String? errcode;
        String? errorMsg;
        try {
          final errJson = jsonDecode(
            utf8.decode(response.bodyBytes, allowMalformed: true),
          );
          if (errJson is Map) {
            errcode = errJson['errcode'] as String?;
            errorMsg = errJson['error'] as String?;
          }
        } on Object catch (e, s) {
          DetErrorLog.warn('sliding_sync:647', e, s);
        }

        if (isUnknownSlidingSyncPosError(
          statusCode: response.statusCode,
          errcode: errcode,
        )) {
          // Server expired the sliding sync connection/pos: cleanly reset pos,
          // keep to_device_since so keys/verifications aren't replayed or lost,
          // and immediately re-establish sync without surfacing an error.
          _pos = null;
          _immediateNextPoll = true;
          await _persistTokens(client, pos: '');
          notifyListeners();
          continue;
        }

        if (isUnsupportedSlidingSyncError(
          statusCode: response.statusCode,
          errcode: errcode,
        )) {
          final key = homeserver.toString();
          _capabilityCache[key] = _CapabilityCacheEntry(false, DateTime.now());
          _serverSupported = false;
          _activateStandardSync(
            client,
            reason:
                'HTTP ${response.statusCode} ${errcode ?? 'unsupported'} — fell back to /sync',
          );
          return;
        }

        if (response.statusCode == 401 || errcode == 'M_UNKNOWN_TOKEN') {
          // Hand off to standard sync loop so the SDK's built-in soft-logout /
          // OIDC token refresh path handles session recovery cleanly.
          _activateStandardSync(
            client,
            reason: 'Token refresh / auth handoff (${errcode ?? 401})',
          );
          return;
        }

        throw Exception(
          'Sliding Sync HTTP ${response.statusCode}: ${errcode ?? errorMsg ?? 'error'}',
        );
      } catch (error, stackTrace) {
        if (!_running || gen != _generation || !client.isLogged()) break;
        // If our own _interruptPoll() closed the poll client to immediately
        // apply a new room subscription or reconnect, loop straight away.
        if (!identical(_pollHttp, httpClient)) {
          continue;
        }
        _consecutiveErrors++;
        client.onSyncStatus.add(
          SyncStatusUpdate(
            SyncStatus.error,
            error: SdkError(
              exception: error is Exception ? error : Exception('$error'),
              stackTrace: stackTrace,
            ),
          ),
        );
        notifyListeners();
        final shift = (_consecutiveErrors - 1).clamp(0, 3);
        final delay = Duration(
          milliseconds: (initialBackoff.inMilliseconds * (1 << shift)).clamp(
            200,
            15000,
          ),
        );
        await _sleepInterruptible(delay);
      } finally {
        if (identical(_pollHttp, httpClient)) {
          _pollHttp = null;
        }
        try {
          httpClient.close();
        } on Object catch (e, s) {
          DetErrorLog.debug('sliding_sync:723', e, s);
        }
      }
    }
  }

  Future<void> _applySyncUpdate(
    Client client,
    TranslatedSlidingSync translated,
  ) async {
    await client.userDeviceKeysLoading;
    await client.roomsLoading;
    await client.database.transaction(() async {
      await client.handleSync(translated.syncUpdate, direction: Direction.f);
    });
    if (!client.isLogged()) return;
    await client.updateUserDeviceKeys();
    if (client.encryptionEnabled) {
      client.encryption?.onSync();
    }
    try {
      await client.processToDeviceQueue();
    } on Object catch (e, s) {
      DetErrorLog.warn('sliding_sync:744', e, s);
    }
  }
}
