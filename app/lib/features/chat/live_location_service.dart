import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:matrix/matrix.dart';

import '../../core/error_log.dart';

/// Matrix MSC3489 / MSC3672 Live Location Beacon event types.
const String kBeaconInfoEventType = 'org.matrix.msc3672.beacon_info';
const String kBeaconEventType = 'org.matrix.msc3672.beacon';

/// Builds a Matrix MSC3672 `beacon_info` state event payload.
Map<String, Object?> buildBeaconInfoContent({
  required int timeoutMs,
  required bool live,
  String? description,
  int? tsMs,
}) => {
  'live': live,
  'timeout': timeoutMs,
  'org.matrix.msc3488.ts': tsMs ?? DateTime.now().millisecondsSinceEpoch,
  'org.matrix.msc3488.asset': const {'type': 'm.self'},
  if (description != null && description.trim().isNotEmpty)
    'description': description.trim(),
};

/// Builds a Matrix MSC3672 `beacon` location update event payload referencing
/// [beaconInfoEventId].
Map<String, Object?> buildBeaconLocationContent({
  required String beaconInfoEventId,
  required double latitude,
  required double longitude,
  int? tsMs,
}) => {
  'm.relates_to': {'rel_type': 'm.reference', 'event_id': beaconInfoEventId},
  'org.matrix.msc3488.location': {'uri': 'geo:$latitude,$longitude'},
  'org.matrix.msc3488.ts': tsMs ?? DateTime.now().millisecondsSinceEpoch,
};

/// Collapses consecutive MSC3672 live location beacon updates that belong to
/// the same `beacon_info` session (`m.relates_to.event_id`), keeping only the
/// newest update in a newest-first timeline list so 30s GPS refreshes never
/// spam the chat timeline.
List<Event> collapseLiveBeacons(List<Event> newestFirstEvents) {
  final seenBeaconSessions = <String>{};
  final result = <Event>[];
  for (final event in newestFirstEvents) {
    if (event.type == kBeaconEventType) {
      final relates = event.content['m.relates_to'];
      final infoId = relates is Map ? relates['event_id'] as String? : null;
      if (infoId != null && infoId.isNotEmpty) {
        if (!seenBeaconSessions.add(infoId)) {
          continue;
        }
      }
    }
    result.add(event);
  }
  return result;
}

class _ActiveBeaconSession {
  _ActiveBeaconSession({
    required this.room,
    required this.beaconInfoEventId,
    required this.expiresAt,
    required this.timeoutMs,
    this.description,
  });

  final Room room;
  final String beaconInfoEventId;
  final DateTime expiresAt;
  final int timeoutMs;
  final String? description;
  Timer? updateTimer;
  Timer? expiryTimer;
}

/// Manages active outgoing MSC3489 / MSC3672 live location sharing sessions.
class LiveLocationController extends ChangeNotifier {
  LiveLocationController._();

  static final LiveLocationController instance = LiveLocationController._();

  final Map<String, _ActiveBeaconSession> _sessions = {};

  bool isSharingIn(String roomId) => _sessions.containsKey(roomId);

  int remainingMinutes(String roomId) {
    final session = _sessions[roomId];
    if (session == null) return 0;
    final rem = session.expiresAt.difference(DateTime.now()).inMinutes;
    return rem < 1 ? 1 : rem;
  }

  /// Starts sharing live location in [room] for [duration], sending an initial
  /// `beacon_info` state event + initial `beacon` coordinate and refreshing
  /// every 30 seconds until expiry or [stopSharing].
  Future<void> startSharing(
    Room room, {
    required Duration duration,
    required double initialLatitude,
    required double initialLongitude,
    String? description,
  }) async {
    await stopSharing(room);
    final ownId = room.client.userID;
    if (ownId == null || ownId.isEmpty) return;

    final timeoutMs = duration.inMilliseconds;
    final infoContent = buildBeaconInfoContent(
      timeoutMs: timeoutMs,
      live: true,
      description: description,
    );
    final infoEventId = await room.client.setRoomStateWithKey(
      room.id,
      kBeaconInfoEventType,
      ownId,
      infoContent,
    );

    await room.sendEvent(
      buildBeaconLocationContent(
        beaconInfoEventId: infoEventId,
        latitude: initialLatitude,
        longitude: initialLongitude,
      ),
      type: kBeaconEventType,
    );

    final session = _ActiveBeaconSession(
      room: room,
      beaconInfoEventId: infoEventId,
      expiresAt: DateTime.now().add(duration),
      timeoutMs: timeoutMs,
      description: description,
    );
    session.updateTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_publishUpdate(session)),
    );
    session.expiryTimer = Timer(duration, () {
      unawaited(stopSharing(room));
    });
    _sessions[room.id] = session;
    notifyListeners();
  }

  Future<void> _publishUpdate(_ActiveBeaconSession session) async {
    if (_sessions[session.room.id] != session) return;
    if (DateTime.now().isAfter(session.expiresAt)) {
      await stopSharing(session.room);
      return;
    }
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (_sessions[session.room.id] != session) return;
      await session.room.sendEvent(
        buildBeaconLocationContent(
          beaconInfoEventId: session.beaconInfoEventId,
          latitude: pos.latitude,
          longitude: pos.longitude,
        ),
        type: kBeaconEventType,
      );
      notifyListeners();
    } on Object catch (e, s) {
      DetErrorLog.warn('live_location_service:173', e, s);
      // Keep the session alive and try again on the next interval.
      notifyListeners();
    }
  }

  Future<void> stopSharing(Room room) async {
    final session = _sessions.remove(room.id);
    if (session == null) return;
    session.updateTimer?.cancel();
    session.expiryTimer?.cancel();
    notifyListeners();
    final ownId = room.client.userID;
    if (ownId == null || ownId.isEmpty) return;
    try {
      await room.client.setRoomStateWithKey(
        room.id,
        kBeaconInfoEventType,
        ownId,
        buildBeaconInfoContent(
          timeoutMs: session.timeoutMs,
          live: false,
          description: session.description,
        ),
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('live_location_service:198', e, s);
      // Best effort stop state event.
    }
  }

  /// Stops every active live location sharing session (e.g. on logout or
  /// account switch) so no background GPS timers outlive the active client.
  Future<void> stopAll({bool sendStopEvents = true}) async {
    if (_sessions.isEmpty) return;
    final sessions = _sessions.values.toList(growable: false);
    _sessions.clear();
    for (final session in sessions) {
      session.updateTimer?.cancel();
      session.expiryTimer?.cancel();
    }
    notifyListeners();
    if (!sendStopEvents) return;
    for (final session in sessions) {
      final ownId = session.room.client.userID;
      if (ownId == null || ownId.isEmpty) continue;
      try {
        await session.room.client.setRoomStateWithKey(
          session.room.id,
          kBeaconInfoEventType,
          ownId,
          buildBeaconInfoContent(
            timeoutMs: session.timeoutMs,
            live: false,
            description: session.description,
          ),
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('live_location_service:229', e, s);
      }
    }
  }

  @visibleForTesting
  void resetForTest() {
    for (final session in _sessions.values) {
      session.updateTimer?.cancel();
      session.expiryTimer?.cancel();
    }
    _sessions.clear();
  }
}
