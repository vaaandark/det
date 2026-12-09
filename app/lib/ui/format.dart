import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../l10n/app_localizations.dart';

/// Deterministic, readable avatar for a room or user id.
class InitialAvatar extends StatelessWidget {
  const InitialAvatar({
    super.key,
    required this.id,
    required this.label,
    this.size = 46,
    this.radius = 15,
    this.icon,
  });

  final String id;
  final String label;
  final double size;
  final double radius;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(id);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: color.withValues(alpha: 0.36)),
      ),
      alignment: Alignment.center,
      child: icon != null
          ? Icon(icon, size: size * 0.44, color: color)
          : Text(
              _initial(label),
              style: TextStyle(
                color: color,
                fontSize: size * 0.4,
                fontWeight: FontWeight.w600,
                height: 1,
              ),
            ),
    );
  }

  static String _initial(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return '?';
    final rune = trimmed.runes.first;
    return String.fromCharCode(rune).toUpperCase();
  }

  static Color _colorFor(String id) {
    const palette = <Color>[
      Color(0xFFC9F65A),
      Color(0xFF9A8CFF),
      Color(0xFF5AD8C0),
      Color(0xFFFFB86B),
      Color(0xFF7FB2FF),
      Color(0xFFFF8FA3),
    ];
    if (id.isEmpty) return palette.first;
    var hash = 0;
    for (final unit in id.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }
}

String roomName(Room room) => room.getLocalizedDisplayname();

String eventSenderName(Event event) =>
    event.senderFromMemoryOrFallback.calcDisplayname();

String formatStamp(DateTime time, String locale) {
  final now = DateTime.now();
  final local = time.toLocal();
  final sameDay =
      now.year == local.year &&
      now.month == local.month &&
      now.day == local.day;
  try {
    if (sameDay) return DateFormat.Hm(locale).format(local);
    if (now.year == local.year) return DateFormat.Md(locale).format(local);
    return DateFormat.yMd(locale).format(local);
  } catch (_) {
    // Date symbols may not be loaded yet; a fixed format is still readable.
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    if (sameDay) return '$hh:$mm';
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    if (now.year == local.year) return '$month-$day';
    return '${local.year}-$month-$day';
  }
}

/// One-line preview for the room list.
String previewFor(Room room, AppLocalizations l10n) {
  final event = room.lastEvent;
  if (event == null) return l10n.noMessages;
  if (event.type == EventTypes.Reaction) {
    return room.isDirectChat
        ? l10n.sentReaction
        : '${eventSenderName(event)}: ${l10n.sentReaction}';
  }
  if (event.type == EventTypes.Sticker) {
    return room.isDirectChat
        ? l10n.sticker
        : '${eventSenderName(event)}: ${l10n.sticker}';
  }
  if (event.type == 'org.matrix.msc3381.poll.start') {
    return room.isDirectChat
        ? l10n.poll
        : '${eventSenderName(event)}: ${l10n.poll}';
  }
  if (event.type != EventTypes.Message) {
    return systemEventLabel(event, l10n) ?? l10n.unsupportedMessage;
  }

  final media = switch (event.messageType) {
    MessageTypes.Image => l10n.image,
    MessageTypes.Sticker => l10n.sticker,
    MessageTypes.Location => l10n.location,
    MessageTypes.Video => l10n.video,
    MessageTypes.Audio => l10n.audio,
    MessageTypes.File => l10n.file,
    _ => null,
  };
  if (media != null) {
    return room.isDirectChat ? media : '${eventSenderName(event)}: $media';
  }

  var raw = event.inReplyToEventId() != null
      ? stripReplyFallback(event.body)
      : event.body;
  if (event.relationshipType == RelationshipTypes.edit) {
    raw = raw.replaceFirst(RegExp(r'^\* '), '');
  }
  final body = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (body.isEmpty) {
    return systemEventLabel(event, l10n) ?? l10n.unsupportedMessage;
  }
  if (room.isDirectChat) return body;
  return '${eventSenderName(event)}: $body';
}

/// Removes the `> <@user> ...` fallback that Matrix puts in front of replies.
String stripReplyFallback(String body) {
  final lines = body.split('\n');
  var index = 0;
  while (index < lines.length && lines[index].startsWith('>')) {
    index++;
  }
  if (index == 0) return body;
  while (index < lines.length && lines[index].trim().isEmpty) {
    index++;
  }
  return lines.skip(index).join('\n').trim();
}

String? systemEventLabel(Event event, AppLocalizations l10n) {
  return switch (event.type) {
    EventTypes.RoomMember => l10n.memberChanged,
    EventTypes.RoomCreate => l10n.roomCreated,
    EventTypes.RoomName => l10n.roomNameChanged,
    EventTypes.RoomTopic => l10n.roomTopicChanged,
    EventTypes.RoomAvatar => l10n.roomAvatarChanged,
    EventTypes.Encryption => l10n.eventEncryptionEnabled,
    EventTypes.RoomTombstone => l10n.roomUpgraded,
    EventTypes.CallInvite => l10n.callInvite,
    EventTypes.RoomPowerLevels ||
    EventTypes.RoomJoinRules ||
    EventTypes.HistoryVisibility ||
    EventTypes.GuestAccess ||
    EventTypes.RoomCanonicalAlias ||
    EventTypes.RoomPinnedEvents => l10n.roomSettingsChanged,
    'm.room.encrypted' => l10n.encryptedMessage,
    _ when event.type.startsWith('m.room.') => l10n.roomSettingsChanged,
    _ => null,
  };
}
