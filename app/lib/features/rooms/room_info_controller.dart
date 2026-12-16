import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:matrix/matrix.dart';

import '../../core/error_log.dart';
import '../../core/sliding_sync.dart';

/// Pure, widget-free controller owning Matrix room metadata, access settings,
/// aliases, directory visibility, and moderation actions for `RoomInfoPage`.
class RoomInfoController extends ChangeNotifier {
  RoomInfoController(this.room);

  final Room room;

  Client get client => room.client;

  bool _busy = false;
  bool get busy => _busy;

  List<String> _aliases = const [];
  List<String> get aliases => _aliases;

  Visibility? _directoryVisibility;
  Visibility? get directoryVisibility => _directoryVisibility;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Normalizes a user-typed room alias fragment (`general`, `#general`,
  /// `general:example.org`) into a full `#localpart:domain` Matrix room alias.
  static String normalizeAlias(String raw, {String? fallbackDomain}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('#')) return trimmed;
    if (trimmed.contains(':')) return '#$trimmed';
    final domain = fallbackDomain?.trim() ?? '';
    return domain.isEmpty ? '#$trimmed' : '#$trimmed:$domain';
  }

  /// Builds a shareable `https://matrix.to/#/...` link for [room], preferring
  /// the canonical alias when set and appending a `?via=` routing hint for raw
  /// room IDs.
  String buildMatrixToUrl() {
    final target = room.canonicalAlias.isValid
        ? room.canonicalAlias.toString()
        : room.id;
    final via = client.userID?.domain ?? client.homeserver?.host;
    final encoded = Uri.encodeComponent(target);
    return via != null && via.isNotEmpty && !room.canonicalAlias.isValid
        ? 'https://matrix.to/#/$encoded?via=${Uri.encodeQueryComponent(via)}'
        : 'https://matrix.to/#/$encoded';
  }

  /// Loads local room aliases and public-directory visibility in parallel.
  Future<void> loadMeta() async {
    try {
      final results = await Future.wait([
        client.getLocalAliases(room.id).catchError((_) => <String>[]),
        client.getRoomVisibilityOnDirectory(room.id).catchError((_) => null),
      ]);
      if (_disposed) return;
      _aliases = List<String>.unmodifiable(results[0] as List<String>);
      _directoryVisibility = results[1] as Visibility?;
      _notify();
    } on Object catch (e, s) {
      DetErrorLog.warn('RoomInfoController.loadMeta', e, s);
    }
  }

  /// Refreshes the room participant roster from the homeserver.
  Future<void> refreshMembers() async {
    await runBusy(() async {
      try {
        await room.requestParticipants();
      } on Object catch (e, s) {
        DetErrorLog.warn('RoomInfoController.refreshMembers', e, s);
      }
    });
  }

  /// Runs [action] while holding [busy] = `true`, notifying listeners on entry
  /// and exit. Errors propagate to the caller so the UI can display a toast.
  Future<T> runBusy<T>(Future<T> Function() action) async {
    _busy = true;
    _notify();
    try {
      return await action();
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> toggleFavourite() async {
    await runBusy(() async {
      final next = !room.isFavourite;
      await room.setFavourite(next);
      if (next) await room.setLowPriority(false);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<void> toggleMute() {
    final next = room.pushRuleState == PushRuleState.dontNotify
        ? PushRuleState.notify
        : PushRuleState.dontNotify;
    return setPushRule(next);
  }

  Future<void> setPushRule(PushRuleState state) async {
    await runBusy(() async {
      await room.setPushRuleState(state);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<void> setJoinRule(JoinRules rule) async {
    await runBusy(() async {
      await room.setJoinRules(rule);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<void> setHistoryVisibility(HistoryVisibility visibility) async {
    await runBusy(() async {
      await room.setHistoryVisibility(visibility);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<void> setDirectoryVisibility(bool published) async {
    final next = published ? Visibility.public : Visibility.private;
    await runBusy(() async {
      await client.setRoomVisibilityOnDirectory(room.id, visibility: next);
      _directoryVisibility = next;
    });
  }

  Future<void> addAlias(String rawInput) async {
    final alias = normalizeAlias(
      rawInput,
      fallbackDomain: client.userID?.domain,
    );
    if (alias.isEmpty) return;
    await runBusy(() async {
      await client.setRoomAlias(alias, room.id);
      await loadMeta();
    });
  }

  Future<void> deleteAlias(String alias) async {
    await runBusy(() async {
      await client.deleteRoomAlias(alias);
      if (room.canonicalAlias.toString() == alias &&
          room.canChangeStateEvent(EventTypes.RoomCanonicalAlias)) {
        await client.setRoomStateWithKey(
          room.id,
          EventTypes.RoomCanonicalAlias,
          '',
          {'alias': ''},
        );
      }
      await loadMeta();
    });
  }

  Future<void> setCanonicalAlias(String alias) async {
    await runBusy(() async {
      final alt = _aliases.where((a) => a != alias).toList();
      await client.setRoomStateWithKey(
        room.id,
        EventTypes.RoomCanonicalAlias,
        '',
        {'alias': alias, if (alt.isNotEmpty) 'alt_aliases': alt},
      );
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<void> setName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == room.name) return;
    await runBusy(() => room.setName(trimmed));
  }

  Future<void> setTopic(String topic) async {
    final trimmed = topic.trim();
    if (trimmed == room.topic) return;
    await runBusy(() => room.setDescription(trimmed));
  }

  Future<void> enableEncryption() async {
    await runBusy(() async {
      await room.enableEncryption();
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
  }

  Future<bool> toggleIgnoreUser(UserId userId) async {
    final wasIgnored = client.ignoredUsers.contains(userId);
    await runBusy(() async {
      if (wasIgnored) {
        await client.unignoreUser(userId);
      } else {
        await client.ignoreUser(userId);
      }
      await SlidingSyncController.syncOnce(client).catchError((_) {});
    });
    return !wasIgnored;
  }

  Future<String> startDirectChat(UserId userId) async {
    return runBusy(() async {
      final dmId = await client.startDirectChat(userId);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
      return dmId.toString();
    });
  }

  Future<String> upgradeRoom(String newVersion) async {
    return runBusy(() async {
      final newRoomId = await client.upgradeRoom(room.id, newVersion);
      await SlidingSyncController.syncOnce(client).catchError((_) {});
      return newRoomId;
    });
  }
}
