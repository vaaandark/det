import 'web_title_stub.dart'
    if (dart.library.js_interop) 'web_title_web.dart'
    as impl;

/// Formats the browser tab title with a live unread badge and optional active
/// room name (e.g. `(3) det`, `(99+) det`, or `General · det`).
String formatBrowserTabTitle({
  required int totalUnread,
  bool hasHighlight = false,
  String? activeRoomName,
}) {
  final cleanRoom = activeRoomName?.trim();
  final base = (cleanRoom != null && cleanRoom.isNotEmpty)
      ? '$cleanRoom · det'
      : 'det';
  if (totalUnread <= 0) return base;
  final badge = totalUnread > 99 ? '99+' : '$totalUnread';
  return hasHighlight ? '($badge!) $base' : '($badge) $base';
}

/// Updates the browser tab `document.title` on Web (no-op on native platforms).
void setBrowserTabTitle(String title) => impl.setBrowserTabTitleImpl(title);
