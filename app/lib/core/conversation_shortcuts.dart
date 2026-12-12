import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

import '../ui/format.dart';

import 'error_log.dart';

/// Pure room selection helper for Android Dynamic / Conversation Shortcuts.
///
/// Picks up to [limit] joined, non-space rooms ordered by favourite status
/// first and most recent activity second.
List<Room> selectTopConversationRooms(Iterable<Room> rooms, {int limit = 4}) {
  final candidates = rooms
      .where((r) => !r.isSpace && r.membership == Membership.join)
      .toList();
  candidates.sort((a, b) {
    if (a.isFavourite != b.isFavourite) {
      return a.isFavourite ? -1 : 1;
    }
    final tsCompare = b.latestEventReceivedTime.compareTo(
      a.latestEventReceivedTime,
    );
    if (tsCompare != 0) return tsCompare;
    return a.id.compareTo(b.id);
  });
  if (candidates.length <= limit) return candidates;
  return candidates.sublist(0, limit);
}

/// Manages Android Dynamic Shortcuts (long-press launcher icon), Direct Share
/// targets, and long-lived Conversation Shortcuts linked with Android 11+
/// Conversation Notifications.
class ConversationShortcuts {
  ConversationShortcuts._();

  static final ConversationShortcuts instance = ConversationShortcuts._();

  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/shortcuts',
  );

  static const int _maxAvatarCacheEntries = 64;

  final Map<String, Uint8List?> _avatarCache = {};
  bool _initialized = false;
  String? _pendingRoomId;
  String? _lastPublishedFingerprint;
  bool _syncInFlight = false;

  /// Invoked when the user launches the app from a launcher conversation
  /// shortcut (dynamic or pinned).
  void Function(String roomId)? onOpenRoom;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    if (!_isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onOpenRoom') {
        final roomId = (call.arguments as String?)?.trim();
        if (roomId != null && roomId.isNotEmpty) {
          _pendingRoomId = roomId;
          onOpenRoom?.call(roomId);
        }
      }
    });
    _channel
        .invokeMethod<String?>('takePendingRoom')
        .then((roomId) {
          final clean = roomId?.trim();
          if (clean != null && clean.isNotEmpty) {
            _pendingRoomId = clean;
            onOpenRoom?.call(clean);
          }
        })
        .catchError((_) {});
  }

  /// Consumes a shortcut room launch that arrived before [RoomListPage] mounted.
  String? takePendingRoom() {
    final id = _pendingRoomId;
    _pendingRoomId = null;
    return id;
  }

  /// Fetches and caches a small authenticated thumbnail for [mxc] (or returns
  /// `null` if unavailable). Used for both Android launcher shortcuts and
  /// Android notification avatars.
  Future<Uint8List?> fetchAvatarBytes(Client client, Uri? mxc) async {
    if (mxc == null) return null;
    final key = mxc.toString();
    if (_avatarCache.containsKey(key)) {
      return _avatarCache[key];
    }
    try {
      final uri = await mxc.getThumbnailUri(
        client,
        width: 128,
        height: 128,
        method: ThumbnailMethod.crop,
      );
      final token = client.accessToken;
      final response = await client.httpClient
          .get(
            uri,
            headers: token == null ? null : {'authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 4));
      final bytes =
          response.statusCode >= 200 &&
              response.statusCode < 300 &&
              response.bodyBytes.isNotEmpty
          ? response.bodyBytes
          : null;
      if (_avatarCache.length >= _maxAvatarCacheEntries) {
        _avatarCache.remove(_avatarCache.keys.first);
      }
      _avatarCache[key] = bytes;
      return bytes;
    } on Object catch (e, s) {
      DetErrorLog.warn('conversation_shortcuts:124', e, s);
      return null;
    }
  }

  /// Publishes the top 4 recent/favourite conversations as Android Dynamic
  /// Shortcuts + Direct Share targets whenever the top-4 ordering or names
  /// change.
  Future<void> syncFromClient(Client client) async {
    if (!_isAndroid || _syncInFlight) return;
    final topRooms = selectTopConversationRooms(client.rooms, limit: 4);
    final fingerprint = topRooms
        .map((r) => '${r.id}|${roomName(r)}|${r.avatar ?? ""}')
        .join(';');
    if (fingerprint == _lastPublishedFingerprint) return;

    _syncInFlight = true;
    try {
      final payload = <Map<String, Object?>>[];
      for (final room in topRooms) {
        final avatarBytes = await fetchAvatarBytes(client, room.avatar);
        payload.add({
          'roomId': room.id,
          'name': roomName(room),
          'isDirectChat': room.isDirectChat,
          'avatarBytes': avatarBytes,
        });
      }
      await _channel.invokeMethod<bool>('publishConversations', payload);
      _lastPublishedFingerprint = fingerprint;
    } on Object catch (e, s) {
      DetErrorLog.debug('conversation_shortcuts:154', e, s);
      // Best effort launcher shortcuts.
    } finally {
      _syncInFlight = false;
    }
  }

  /// Ensures [room] has a long-lived Android Conversation Shortcut registered
  /// so Android 11+ can group its notification under the Conversations section.
  Future<Uint8List?> ensureConversationShortcut(Room room) async {
    final avatarBytes = await fetchAvatarBytes(room.client, room.avatar);
    if (!_isAndroid) return avatarBytes;
    try {
      await _channel.invokeMethod<bool>('pushConversation', {
        'roomId': room.id,
        'name': roomName(room),
        'isDirectChat': room.isDirectChat,
        'avatarBytes': avatarBytes,
      });
    } on Object catch (e, s) {
      DetErrorLog.warn('conversation_shortcuts:173', e, s);
      // Best effort.
    }
    return avatarBytes;
  }

  /// Clears published shortcuts on account switch / logout.
  Future<void> clear() async {
    _lastPublishedFingerprint = null;
    _avatarCache.clear();
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('clearConversations');
    } on Object catch (e, s) {
      DetErrorLog.debug('conversation_shortcuts:186', e, s);
    }
  }
}
