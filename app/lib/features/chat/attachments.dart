import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../ui/save_file.dart';
import '../../ui/theme.dart';

/// Thumbnails are shared across rebuilds so scrolling does not re-download.
final Map<String, Future<MatrixFile>> _thumbnails = {};
final Map<String, Future<MatrixFile>> _originals = {};

Future<MatrixFile> _load(Event event, {required bool thumbnail}) {
  final cache = thumbnail ? _thumbnails : _originals;
  return cache.putIfAbsent(
    event.eventId,
    () => event.downloadAndDecryptAttachment(getThumbnail: thumbnail),
  );
}

void _forget(Event event) {
  _thumbnails.remove(event.eventId);
  _originals.remove(event.eventId);
}

class AttachmentImage extends StatefulWidget {
  const AttachmentImage({
    super.key,
    required this.event,
    this.maxWidth = 320,
    this.maxHeight = 300,
  });

  final Event event;
  final double maxWidth;
  final double maxHeight;

  @override
  State<AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<AttachmentImage> {
  void _retry() {
    _forget(widget.event);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final width = (info['w'] as num?)?.toDouble();
    final height = (info['h'] as num?)?.toDouble();
    final ratio = width != null && height != null && height > 0
        ? width / height
        : 4 / 3;
    final boxWidth = widget.maxWidth;
    final boxHeight = (boxWidth / ratio)
        .clamp(120.0, widget.maxHeight)
        .toDouble();

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: boxWidth,
        height: boxHeight,
        child: FutureBuilder<MatrixFile>(
          future: _load(widget.event, thumbnail: true),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _AttachmentError(onRetry: _retry);
            }
            final file = snapshot.data;
            if (file == null) {
              return const ColoredBox(
                color: DetColors.surfaceHigh,
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            }
            return GestureDetector(
              onTap: () => _openViewer(context, file),
              child: Image.memory(
                file.bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (context, _, _) =>
                    _AttachmentError(onRetry: _retry),
              ),
            );
          },
        ),
      ),
    );
  }

  void _openViewer(BuildContext context, MatrixFile file) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5,
                child: Image.memory(file.bytes, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, color: Colors.white),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AttachmentFileCard extends StatefulWidget {
  const AttachmentFileCard({super.key, required this.event});

  final Event event;

  @override
  State<AttachmentFileCard> createState() => _AttachmentFileCardState();
}

class _AttachmentFileCardState extends State<AttachmentFileCard> {
  bool _busy = false;

  Future<void> _download() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await _load(widget.event, thumbnail: false);
      final name = widget.event.body.isEmpty ? 'attachment' : widget.event.body;
      final result = await saveAttachment(name, file.bytes);
      messenger.showSnackBar(
        SnackBar(content: Text(kIsWeb ? '已开始下载 $name' : '已保存到 $result')),
      );
    } catch (error) {
      _forget(widget.event);
      messenger.showSnackBar(SnackBar(content: Text('下载失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final info = event.infoMap;
    final size = (info['size'] as num?)?.toInt();
    final name = event.body.isEmpty ? '附件' : event.body;
    final mime = event.attachmentMimetype;

    return InkWell(
      onTap: _download,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: DetColors.surfaceHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: DetColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_iconFor(mime), color: DetColors.accent, size: 26),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    size == null ? _labelFor(mime) : _formatBytes(size),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: DetColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(
                    Icons.download_outlined,
                    size: 20,
                    color: DetColors.textDim,
                  ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(String mime) {
    if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime.contains('pdf')) return Icons.picture_as_pdf_outlined;
    return Icons.insert_drive_file_outlined;
  }

  String _labelFor(String mime) {
    if (mime.isEmpty) return '文件';
    return mime;
  }
}

class _AttachmentError extends StatelessWidget {
  const _AttachmentError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DetColors.surfaceHigh,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.broken_image_outlined,
              color: DetColors.textDim,
              size: 26,
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}

String _formatBytes(int size) {
  if (size < 1024) return '$size B';
  if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
  if (size < 1024 * 1024 * 1024) {
    return '${(size / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(size / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
