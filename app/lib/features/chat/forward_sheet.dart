import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import '../../core/share_receiver.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/format.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import 'clipboard_attachments_bar.dart';

/// Forwards [event] (text, emote, location, or media attachment) into [target].
///
/// Media attachments are decrypted locally and re-uploaded via
/// [sendOriginalAttachment] so forwarding between encrypted and unencrypted
/// rooms always preserves valid keys and metadata.
Future<void> forwardEventToRoom(Event event, Room target) async {
  final msgtype = event.messageType;
  if (event.type == EventTypes.Sticker || msgtype == MessageTypes.Sticker) {
    final rawUrl = event.content['url'];
    final info = event.content['info'];
    final infoCopy = info is Map ? Map<String, Object?>.from(info) : null;
    final body = event.body.isNotEmpty ? event.body : 'sticker';
    if (rawUrl is String && rawUrl.startsWith('mxc://')) {
      await MessageOutbox.instance.sendEvent(target, {
        'body': body,
        'url': rawUrl,
        'info': ?infoCopy,
      }, type: EventTypes.Sticker);
      return;
    }
    final downloaded = await event.downloadAndDecryptAttachment();
    final rawMime = infoCopy?['mimetype'];
    final mime = (rawMime is String && rawMime.isNotEmpty)
        ? rawMime
        : downloaded.mimeType;
    final mxc = await target.client.uploadContent(
      downloaded.bytes,
      filename: body,
      contentType: mime,
    );
    await MessageOutbox.instance.sendEvent(target, {
      'body': body,
      'url': mxc.toString(),
      'info': <String, Object?>{
        ...?infoCopy,
        'mimetype': mime,
        'size': downloaded.bytes.length,
      },
    }, type: EventTypes.Sticker);
    return;
  }

  if (msgtype == MessageTypes.Image ||
      msgtype == MessageTypes.Video ||
      msgtype == MessageTypes.Audio ||
      msgtype == MessageTypes.File) {
    final downloaded = await event.downloadAndDecryptAttachment();
    final rawFilename = event.content['filename'];
    final filename =
        (rawFilename is String ? rawFilename : null) ??
        (event.body.isNotEmpty ? event.body : 'attachment');
    final info = event.content['info'];
    final rawMime = info is Map ? info['mimetype'] : null;
    final mime = rawMime is String ? rawMime : null;
    await sendOriginalAttachment(
      target,
      bytes: downloaded.bytes,
      name: filename,
      mimeType: mime ?? downloaded.mimeType,
    );
    return;
  }

  if (msgtype == MessageTypes.Location) {
    final rawGeo = event.content['geo_uri'];
    final geoUri = rawGeo is String ? rawGeo : null;
    if (geoUri != null && geoUri.isNotEmpty) {
      await MessageOutbox.instance.sendEvent(target, {
        'msgtype': MessageTypes.Location,
        'body': event.body,
        'geo_uri': geoUri,
      });
      return;
    }
  }

  final rawBody = event.inReplyToEventId() != null
      ? stripReplyFallback(event.body)
      : event.body;
  final body = rawBody.trim();
  if (body.isEmpty) return;

  if (msgtype == MessageTypes.Emote) {
    await MessageOutbox.instance.sendEvent(target, {
      'msgtype': MessageTypes.Emote,
      'body': body,
    });
    return;
  }

  await MessageOutbox.instance.sendText(target, body, parseCommands: false);
}

/// Opens a searchable room picker to forward [event] to another joined room.
Future<void> showForwardMessageSheet({
  required BuildContext context,
  required Client client,
  required Event event,
}) {
  return showForwardMessagesSheet(
    context: context,
    client: client,
    events: [event],
  );
}

/// Opens a searchable room picker to forward one or more [events] sequentially
/// to another joined room.
Future<void> showForwardMessagesSheet({
  required BuildContext context,
  required Client client,
  required List<Event> events,
}) async {
  if (events.isEmpty) return;
  final target = await showAdaptiveSheet<Room>(
    context: context,
    desktopMaxWidth: 420,
    showDragHandle: true,
    builder: (sheet) => _ForwardRoomPicker(client: client),
  );
  if (target == null || !context.mounted) return;
  try {
    for (final event in events) {
      await forwardEventToRoom(event, target);
    }
    if (!context.mounted) return;
    final label = events.length == 1
        ? context.l10n.forwardedToast(roomName(target))
        : context.l10n.forwardedManyToast(events.length, roomName(target));
    DetToast.show(context, label);
  } catch (error) {
    if (!context.mounted) return;
    DetToast.show(context, context.l10n.forwardFailed('$error'));
  }
}

/// Opens a searchable room picker to send an external [share] (text and/or
/// files received from Android's system share sheet) into a joined room.
Future<void> showShareTargetSheet({
  required BuildContext context,
  required Client client,
  required IncomingShare share,
  required void Function(Room room) onOpenRoom,
}) async {
  if (share.isEmpty) return;
  Room? target;
  final directRoomId = share.targetRoomId;
  if (directRoomId != null && directRoomId.isNotEmpty) {
    final direct = client.getRoomById(RoomId(directRoomId));
    if (direct != null &&
        !direct.isSpace &&
        direct.membership == Membership.join) {
      target = direct;
    }
  }
  if (target == null) {
    final subtitle = share.attachments.isNotEmpty
        ? context.l10n.shareItemsSummary(share.attachments.length)
        : share.text;
    target = await showAdaptiveSheet<Room>(
      context: context,
      desktopMaxWidth: 420,
      showDragHandle: true,
      builder: (sheet) => _ForwardRoomPicker(
        client: client,
        title: sheet.l10n.shareToRoom,
        subtitle: subtitle,
      ),
    );
  }
  if (target == null || !context.mounted) return;
  try {
    for (final file in share.attachments) {
      await sendOriginalAttachment(
        target,
        bytes: file.bytes,
        name: file.name,
        mimeType: file.mimeType,
      );
    }
    final text = share.text?.trim();
    if (text != null && text.isNotEmpty) {
      await MessageOutbox.instance.sendText(target, text, parseCommands: false);
    }
    if (!context.mounted) return;
    DetToast.show(context, context.l10n.sharedToast(roomName(target)));
    onOpenRoom(target);
  } catch (error) {
    if (!context.mounted) return;
    DetToast.show(context, context.l10n.forwardFailed('$error'));
  }
}

class _ForwardRoomPicker extends StatefulWidget {
  const _ForwardRoomPicker({required this.client, this.title, this.subtitle});

  final Client client;
  final String? title;
  final String? subtitle;

  @override
  State<_ForwardRoomPicker> createState() => _ForwardRoomPickerState();
}

class _ForwardRoomPickerState extends State<_ForwardRoomPicker> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Room> _rooms() {
    final needle = _query.trim().toLowerCase();
    final list = widget.client.rooms.where((room) {
      if (room.isSpace || room.membership != Membership.join) return false;
      if (needle.isEmpty) return true;
      return roomName(room).toLowerCase().contains(needle) ||
          room.id.toLowerCase().contains(needle) ||
          (room.canonicalAlias.isValid &&
              room.canonicalAlias.toString().toLowerCase().contains(needle));
    }).toList();
    list.sort(
      (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
    );
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final rooms = _rooms();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.68,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                isDesktopUi(context) ? 16 : 2,
                18,
                10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title ?? context.l10n.forwardToRoom,
                    style: textTheme.titleMedium,
                  ),
                  if (widget.subtitle != null &&
                      widget.subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle!.replaceAll('\n', ' ').trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall,
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                controller: _search,
                autofocus: isDesktopUi(context),
                onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: context.l10n.searchRooms,
                  prefixIcon: const Icon(Icons.search, size: 19),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: context.l10n.clearSearch,
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close, size: 17),
                        )
                      : null,
                ),
              ),
            ),
            Divider(height: 1, color: palette.line),
            Flexible(
              child: rooms.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          context.l10n.noMatchingRooms,
                          style: textTheme.bodySmall,
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: rooms.length,
                      itemBuilder: (context, index) {
                        final room = rooms[index];
                        return ListTile(
                          leading: RoomAvatar(room: room, size: 36, radius: 11),
                          title: Row(
                            children: [
                              if (room.encrypted) ...[
                                Icon(
                                  Icons.lock_outline,
                                  size: 13,
                                  color: palette.textDim,
                                ),
                                const SizedBox(width: 5),
                              ],
                              Expanded(
                                child: Text(
                                  roomName(room),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          subtitle: room.topic.trim().isNotEmpty
                              ? Text(
                                  room.topic.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelSmall,
                                )
                              : null,
                          trailing: Icon(
                            Icons.send_outlined,
                            size: 17,
                            color: palette.accent,
                          ),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.pop(context, room);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
