import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../l10n/app_localizations.dart';

import '../core/error_log.dart';

/// Deterministic, readable avatar for a room or user id, tuned for both dark
/// and light surfaces.
class InitialAvatar extends StatelessWidget {
  const InitialAvatar({
    super.key,
    required this.id,
    required this.label,
    this.size = 44,
    this.radius = 13,
    this.icon,
  });

  final String id;
  final String label;
  final double size;
  final double radius;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = _colorFor(id, dark: dark);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.16 : 0.13),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: color.withValues(alpha: dark ? 0.34 : 0.28)),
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

  static Color _colorFor(String id, {required bool dark}) {
    const darkPalette = <Color>[
      Color(0xFFB7EC51),
      Color(0xFFA799FF),
      Color(0xFF5AD8C0),
      Color(0xFFF6AE69),
      Color(0xFF7FB2FF),
      Color(0xFFF58CA4),
    ];
    const lightPalette = <Color>[
      Color(0xFF426A14),
      Color(0xFF5A3ED6),
      Color(0xFF0D766A),
      Color(0xFFB85412),
      Color(0xFF2855B8),
      Color(0xFFB52B5C),
    ];
    final palette = dark ? darkPalette : lightPalette;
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

/// Deterministic sender name color that stays legible in both dark and light
/// themes.
Color senderAccentColor(String userId, Brightness brightness) =>
    InitialAvatar._colorFor(userId, dark: brightness == Brightness.dark);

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
  } on Object catch (e, s) {
    DetErrorLog.warn('format:107', e, s);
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

/// Time-only label (HH:mm) used inside a day section of the chat timeline.
String formatTimeOnly(DateTime time, String locale) {
  final local = time.toLocal();
  try {
    return DateFormat.Hm(locale).format(local);
  } on Object catch (e, s) {
    DetErrorLog.warn('format:124', e, s);
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

/// Human-friendly day label for timeline date dividers.
String formatDayDivider(DateTime time, String locale, AppLocalizations l10n) {
  final now = DateTime.now();
  final local = time.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return l10n.today;
  if (diff == 1) return l10n.yesterday;
  try {
    if (now.year == local.year) return DateFormat.MMMd(locale).format(local);
    return DateFormat.yMMMd(locale).format(local);
  } on Object catch (e, s) {
    DetErrorLog.warn('format:143', e, s);
    final month = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    if (now.year == local.year) return '$month-$d';
    return '${local.year}-$month-$d';
  }
}

/// Clean sender-free notification body for [room]'s latest event, suitable for
/// Android `MessagingStyleInformation` where the sender name is shown natively.
String notificationBodyFor(Room room, AppLocalizations l10n) {
  final event = room.lastEvent;
  if (event == null) return l10n.noMessages;
  if (event.redacted) return l10n.messageDeleted;
  if (event.type == EventTypes.Reaction) return l10n.sentReaction;
  if (event.type == EventTypes.Sticker) return l10n.sticker;
  if (event.type == 'org.matrix.msc3381.poll.start') return l10n.poll;
  if (event.type == 'org.matrix.msc3672.beacon') return l10n.location;
  if (event.type == 'org.matrix.msc4075.call.notify' ||
      event.type == 'm.call.notify') {
    return l10n.callInvite;
  }
  if (event.type != EventTypes.Message) {
    if (_isBoilerplateRoomEvent(event.type)) return l10n.noMessages;
    return systemEventLabel(event, l10n) ?? l10n.noMessages;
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
  if (media != null) return media;

  var raw = event.inReplyToEventId() != null
      ? stripReplyFallback(event.body)
      : event.body;
  if (event.relationshipType == RelationshipTypes.edit) {
    raw = raw.replaceFirst(RegExp(r'^\* '), '');
  }
  final rawFormatted = event.content['formatted_body'];
  final formattedBody = rawFormatted is String ? rawFormatted : null;
  final masked = maskSpoilersForPreview(
    raw,
    formattedBody: formattedBody,
    label: l10n.formatSpoiler,
  );
  final body = masked.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (body.isEmpty) {
    return systemEventLabel(event, l10n) ?? l10n.unsupportedMessage;
  }
  return body;
}

/// Replaces inline `||spoiler||` spans (and Matrix `<span data-mx-spoiler>`
/// messages) with a safe placeholder so spoilers never leak in room list
/// previews or system notifications.
String maskSpoilersForPreview(
  String text, {
  String? formattedBody,
  String label = 'Spoiler',
}) {
  final placeholder = '[$label]';
  var out = text.replaceAll(RegExp(r'\|\|.+?\|\|', dotAll: true), placeholder);
  if (out == text &&
      formattedBody != null &&
      formattedBody.contains('data-mx-spoiler')) {
    return placeholder;
  }
  return out;
}

/// Sender display name for [room]'s latest event (or the room name as fallback).
String notificationSenderFor(Room room) {
  final event = room.lastEvent;
  if (event == null) return roomName(room);
  return eventSenderName(event);
}

/// One-line preview for the room list.
String previewFor(Room room, AppLocalizations l10n) {
  final event = room.lastEvent;
  if (event == null) return l10n.noMessages;
  final body = notificationBodyFor(room, l10n);
  if (room.isDirectChat) return body;
  if (event.type != EventTypes.Message &&
      event.type != EventTypes.Reaction &&
      event.type != EventTypes.Sticker &&
      event.type != 'org.matrix.msc3381.poll.start' &&
      event.type != 'org.matrix.msc3672.beacon' &&
      !event.redacted) {
    return body;
  }
  return '${eventSenderName(event)}: $body';
}

bool _isBoilerplateRoomEvent(String type) {
  return type == EventTypes.RoomCreate ||
      type == EventTypes.RoomPowerLevels ||
      type == EventTypes.RoomJoinRules ||
      type == EventTypes.HistoryVisibility ||
      type == EventTypes.GuestAccess ||
      type == EventTypes.RoomCanonicalAlias ||
      type == EventTypes.RoomPinnedEvents ||
      type == EventTypes.SpaceChild ||
      type == EventTypes.SpaceParent ||
      type == EventTypes.Redaction ||
      type == 'im.ponies.room_emotes' ||
      type == 'im.vector.modular.widgets' ||
      type == 'm.widget' ||
      type == EventTypes.GroupCallMember ||
      type == 'org.matrix.msc3401.call.member' ||
      type == 'm.call.member' ||
      type == 'org.matrix.msc3672.beacon_info';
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
    'org.matrix.msc3672.beacon' => l10n.location,
    EventTypes.CallInvite ||
    'org.matrix.msc4075.call.notify' ||
    'm.call.notify' => l10n.callInvite,
    EventTypes.CallHangup || EventTypes.CallReject => l10n.callEnded,
    EventTypes.CallAnswer ||
    EventTypes.CallCandidates ||
    EventTypes.CallSelectAnswer ||
    EventTypes.CallNegotiate ||
    EventTypes.CallSDPStreamMetadataChanged ||
    EventTypes.CallAssertedIdentity => l10n.callInvite,
    EventTypes.RoomPowerLevels ||
    EventTypes.RoomJoinRules ||
    EventTypes.HistoryVisibility ||
    EventTypes.GuestAccess ||
    EventTypes.RoomCanonicalAlias ||
    EventTypes.RoomPinnedEvents ||
    EventTypes.SpaceChild ||
    EventTypes.SpaceParent ||
    'im.ponies.room_emotes' ||
    'im.vector.modular.widgets' ||
    'm.widget' => l10n.roomSettingsChanged,
    'm.room.encrypted' =>
      event.room.client.encryptionEnabled
          ? l10n.unableToDecryptMessage
          : l10n.encryptedMessage,
    _ when event.type.startsWith('m.key.verification.') =>
      l10n.verificationTitle,
    _ when event.type.startsWith('m.room.') => l10n.roomSettingsChanged,
    _ => null,
  };
}
