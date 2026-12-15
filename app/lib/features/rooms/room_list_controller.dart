import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:matrix/matrix.dart';

import '../../ui/format.dart';

/// Quick filter chips above the room list.
enum RoomListFilter { unread, favorites, people, rooms }

/// Single-pass partitioned sections of visible rooms.
class RoomListSections {
  const RoomListSections({
    required this.favorites,
    required this.directMessages,
    required this.groupRooms,
    required this.lowPriority,
    required this.lowPriorityUnreadCount,
  });

  final List<Room> favorites;
  final List<Room> directMessages;
  final List<Room> groupRooms;
  final List<Room> lowPriority;
  final int lowPriorityUnreadCount;
}

/// Standalone, widget-free controller owning room-list query, filter, Space
/// selection, recursive Space membership, unread counts, and section
/// partitioning/sorting so business logic is independently unit-testable.
class RoomListController extends ChangeNotifier {
  RoomListController(this.client);

  final Client client;

  String _query = '';
  RoomListFilter? _filter;
  String? _selectedSpaceId;
  bool _lowPriorityExpanded = false;

  String get query => _query;
  RoomListFilter? get filter => _filter;
  String? get selectedSpaceId => _selectedSpaceId;
  bool get lowPriorityExpanded => _lowPriorityExpanded;

  bool get hasActiveViewModifiers =>
      _query.isNotEmpty || _filter != null || _selectedSpaceId != null;

  void setQuery(String value) {
    if (_query == value) return;
    _query = value;
    notifyListeners();
  }

  void clearQuery() => setQuery('');

  void setFilter(RoomListFilter? value) {
    if (_filter == value) return;
    _filter = value;
    notifyListeners();
  }

  void toggleFilter(RoomListFilter value) {
    _filter = _filter == value ? null : value;
    notifyListeners();
  }

  void selectSpace(String? spaceId) {
    if (_selectedSpaceId == spaceId) return;
    _selectedSpaceId = spaceId;
    notifyListeners();
  }

  void toggleLowPriorityExpanded() {
    _lowPriorityExpanded = !_lowPriorityExpanded;
    notifyListeners();
  }

  /// Steps back one level of active view state (query -> filter -> space).
  /// Returns `true` if any state was cleared.
  bool popActiveModifier() {
    if (_query.isNotEmpty) {
      _query = '';
      notifyListeners();
      return true;
    }
    if (_filter != null) {
      _filter = null;
      notifyListeners();
      return true;
    }
    if (_selectedSpaceId != null) {
      _selectedSpaceId = null;
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Joined Spaces sorted alphabetically by display name.
  List<Room> get spaces {
    final list =
        client.rooms
            .where((room) => room.isSpace && room.membership == Membership.join)
            .toList()
          ..sort(
            (a, b) =>
                roomName(a).toLowerCase().compareTo(roomName(b).toLowerCase()),
          );
    return list;
  }

  /// Currently selected joined Space, or `null` for the Home view.
  Room? get selectedSpace {
    final id = _selectedSpaceId;
    if (id == null) return null;
    final room = client.getRoomById(RoomId(id));
    if (room == null || !room.isSpace || room.membership != Membership.join) {
      return null;
    }
    return room;
  }

  /// Collects all descendant non-space room IDs reachable from [spaceId] in a
  /// single cycle-safe graph walk (`O(edges)` instead of repeating recursive
  /// lookups for every room).
  Set<String> spaceMemberIds(String spaceId) {
    final members = <String>{};
    final visitedSpaces = <String>{};
    void visit(String id) {
      if (!visitedSpaces.add(id)) return;
      final space = client.getRoomById(RoomId(id));
      if (space == null || !space.isSpace) return;
      for (final child in space.spaceChildren) {
        final childId = child.roomId;
        if (childId == null) continue;
        final childRoom = client.getRoomById(RoomId(childId));
        if (childRoom != null && childRoom.isSpace) {
          visit(childId);
        } else {
          members.add(childId);
        }
      }
    }

    visit(spaceId);
    return members;
  }

  /// Recursively checks whether [room] belongs to [spaceId] (cycle-safe).
  bool roomInSpace(Room room, String spaceId, [Set<String>? seen]) {
    final visited = seen ?? <String>{};
    if (!visited.add(spaceId)) return false;
    final space = client.getRoomById(RoomId(spaceId));
    if (space == null || !space.isSpace) return false;
    for (final child in space.spaceChildren) {
      final id = child.roomId;
      if (id == null) continue;
      if (id == room.id) return true;
      final childRoom = client.getRoomById(RoomId(id));
      if (childRoom != null && childRoom.isSpace) {
        if (roomInSpace(room, id, visited)) return true;
      }
    }
    return false;
  }

  /// Whether any non-muted room inside [space] has unread messages or is
  /// explicitly marked unread.
  bool spaceHasUnread(Room space) {
    final members = spaceMemberIds(space.id);
    if (members.isEmpty) return false;
    for (final id in members) {
      final room = client.getRoomById(RoomId(id));
      if (room == null || room.isSpace) continue;
      if (room.pushRuleState == PushRuleState.dontNotify) continue;
      if (room.notificationCount > 0 || room.markedUnread) return true;
    }
    return false;
  }

  /// Direct children advertised by [selectedSpace] that the user has not yet
  /// joined.
  List<({String roomId, List<String> via})> unjoinedChildren() {
    final space = selectedSpace;
    if (space == null) return const [];
    final result = <({String roomId, List<String> via})>[];
    for (final child in space.spaceChildren) {
      final id = child.roomId;
      if (id == null) continue;
      if (client.getRoomById(RoomId(id)) != null) continue;
      result.add((roomId: id, via: child.via));
    }
    return result;
  }

  /// Evaluates whether [room] matches the active [filter].
  bool matchesFilter(Room room) {
    return switch (_filter) {
      null => true,
      RoomListFilter.unread =>
        room.isUnread ||
            room.notificationCount > 0 ||
            room.membership == Membership.invite,
      RoomListFilter.favorites => room.isFavourite,
      RoomListFilter.people => room.isDirectChat,
      RoomListFilter.rooms => !room.isDirectChat,
    };
  }

  /// Number of unread/invited non-space rooms in [space] (or globally when
  /// [space] is `null`).
  int unreadRoomCount([Room? space]) {
    final spaceMembers = space != null ? spaceMemberIds(space.id) : null;
    var count = 0;
    for (final room in client.rooms) {
      if (room.isSpace) continue;
      if (spaceMembers != null && !spaceMembers.contains(room.id)) continue;
      if (room.isUnread ||
          room.notificationCount > 0 ||
          room.membership == Membership.invite) {
        count++;
      }
    }
    return count;
  }

  /// Computes filtered, space-scoped, query-matched, and sorted rooms
  /// (invites pinned first, then most recent activity descending).
  List<Room> visibleRooms() {
    final normalizedQuery = _query.trim().toLowerCase();
    final space = selectedSpace;
    final spaceMembers = space != null ? spaceMemberIds(space.id) : null;
    final rooms = client.rooms.where((room) {
      if (room.isSpace) return false;
      if (spaceMembers != null && !spaceMembers.contains(room.id)) {
        return false;
      }
      if (!matchesFilter(room)) return false;
      if (normalizedQuery.isEmpty) return true;
      final dmPeer = room.directChatMatrixID;
      return roomName(room).toLowerCase().contains(normalizedQuery) ||
          room.id.toLowerCase().contains(normalizedQuery) ||
          (room.canonicalAlias.isValid &&
              room.canonicalAlias.toString().toLowerCase().contains(
                normalizedQuery,
              )) ||
          (dmPeer != null && dmPeer.toLowerCase().contains(normalizedQuery));
    }).toList();

    if (rooms.length > 1) {
      final sortKeys = <String, (int, int)>{
        for (final r in rooms)
          r.id: (
            r.membership == Membership.invite ? 1 : 0,
            r.latestEventReceivedTime.millisecondsSinceEpoch,
          ),
      };
      rooms.sort((a, b) {
        final ka = sortKeys[a.id]!;
        final kb = sortKeys[b.id]!;
        if (ka.$1 != kb.$1) return kb.$1 - ka.$1;
        return kb.$2.compareTo(ka.$2);
      });
    }
    return rooms;
  }

  /// Single-pass partitioning into Favorites, Direct Messages, Group Rooms,
  /// and Low Priority sections.
  RoomListSections partitionRooms(List<Room> rooms) {
    final favorites = <Room>[];
    final lowPriority = <Room>[];
    final directMessages = <Room>[];
    final groupRooms = <Room>[];
    var lowPriorityUnread = 0;

    for (final room in rooms) {
      if (room.isFavourite) {
        favorites.add(room);
      } else if (room.isLowPriority) {
        lowPriority.add(room);
        lowPriorityUnread += room.notificationCount;
      } else if (room.isDirectChat) {
        directMessages.add(room);
      } else {
        groupRooms.add(room);
      }
    }
    return RoomListSections(
      favorites: favorites,
      directMessages: directMessages,
      groupRooms: groupRooms,
      lowPriority: lowPriority,
      lowPriorityUnreadCount: lowPriorityUnread,
    );
  }
}
