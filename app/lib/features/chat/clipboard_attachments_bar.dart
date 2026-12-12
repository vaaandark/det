import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';
import 'attachments.dart';
import 'clipboard_paste.dart';

import '../../core/error_log.dart';

/// Uploads an image or generic file to [room] **without re-encoding or
/// downscaling** the original bytes, while decoding exact `width` and `height`
/// metadata for images and priming the in-memory preview cache so the sent
/// image renders immediately at 0ms.
Future<void> sendOriginalAttachment(
  Room room, {
  required Uint8List bytes,
  required String name,
  String? mimeType,
  Event? inReplyTo,
}) async {
  final mime = (mimeType != null && mimeType.isNotEmpty)
      ? mimeType
      : inferMimeType(name);
  final MatrixFile file;
  if (mime.startsWith('image/')) {
    int? width;
    int? height;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      width = frame.image.width;
      height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
    } on Object catch (e, s) {
      DetErrorLog.debug('clipboard_attachments_bar:38', e, s);
      // Proceed with original bytes even if dimension decoding fails.
    }
    file = MatrixImageFile(
      bytes: bytes,
      name: name,
      mimeType: mime,
      width: width,
      height: height,
    );
  } else {
    file = MatrixFile.fromMimeType(bytes: bytes, name: name, mimeType: mime);
  }

  final fp = MessageOutbox.fingerprintFor('file', [
    file.name,
    '${file.bytes.length}',
    file.mimeType,
    inReplyTo?.eventId,
  ]);
  final txid = await MessageOutbox.instance.acquireTxid(
    roomId: room.id,
    fingerprint: fp,
  );
  primeAttachmentCache(txid, file);
  final eventId = await MessageOutbox.instance.sendFile(
    room,
    file,
    txid: txid,
    inReplyTo: inReplyTo,
  );
  if (eventId != null) {
    primeAttachmentCache(eventId, file);
  }
}

/// Uploads a single [PastedAttachment] to [room] at full original quality.
Future<void> sendPastedAttachment(
  Room room,
  PastedAttachment item, {
  Event? inReplyTo,
}) {
  return sendOriginalAttachment(
    room,
    bytes: item.bytes,
    name: item.name,
    mimeType: item.mimeType,
    inReplyTo: inReplyTo,
  );
}

/// Horizontal preview strip shown above the composer when images or files
/// have been pasted from the clipboard and are waiting to be sent.
class PendingAttachmentsBar extends StatelessWidget {
  const PendingAttachmentsBar({
    super.key,
    required this.attachments,
    required this.onRemove,
    required this.onClearAll,
  });

  final List<PastedAttachment> attachments;
  final void Function(int index) onRemove;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.attach_file, size: 14, color: palette.accent),
              const SizedBox(width: 6),
              Text(
                context.l10n.pendingAttachments(attachments.length),
                style: textTheme.labelSmall?.copyWith(color: palette.text),
              ),
              const Spacer(),
              InkWell(
                onTap: onClearAll,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 15, color: palette.textDim),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: attachments.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) => _AttachmentChip(
                item: attachments[index],
                onRemove: () => onRemove(index),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({required this.item, required this.onRemove});

  final PastedAttachment item;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: item.isImage ? 76 : 168,
          height: 76,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.surfaceHigh,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: palette.line),
          ),
          child: item.isImage
              ? Image.memory(
                  item.bytes,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Icon(Icons.broken_image_outlined, color: palette.textDim),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 24, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.insert_drive_file_outlined,
                        size: 22,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: palette.text,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatSize(item.bytes.length),
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: Tooltip(
            message: context.l10n.removeAttachment,
            child: InkWell(
              onTap: onRemove,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 13, color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
