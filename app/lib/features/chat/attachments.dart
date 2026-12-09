import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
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
              return ColoredBox(
                color: context.det.surfaceHigh,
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

  void _openViewer(BuildContext context, MatrixFile thumbnail) {
    final originalFuture = _load(widget.event, thumbnail: false);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: FutureBuilder<MatrixFile>(
          future: originalFuture,
          builder: (context, snapshot) {
            final shown = snapshot.data ?? thumbnail;
            return Stack(
              children: [
                Positioned.fill(
                  child: InteractiveViewer(
                    minScale: 0.8,
                    maxScale: 5,
                    child: Image.memory(
                      shown.bytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: dialogContext.l10n.download,
                        onPressed: () async {
                          try {
                            final full = await originalFuture;
                            final rawName = widget.event.body.trim();
                            final name = rawName.isEmpty
                                ? 'image.png'
                                : rawName;
                            final result = await saveAttachment(
                              name,
                              full.bytes,
                            );
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  kIsWeb
                                      ? l10n.downloadStarted(name)
                                      : l10n.savedTo(result),
                                ),
                              ),
                            );
                          } catch (error) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(l10n.downloadFailed('$error')),
                              ),
                            );
                          }
                        },
                        icon: const Icon(
                          Icons.download_outlined,
                          color: Colors.white,
                        ),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close, color: Colors.white),
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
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
    final l10n = context.l10n;
    try {
      final file = await _load(widget.event, thumbnail: false);
      final name = widget.event.body.isEmpty
          ? l10n.attachment
          : widget.event.body;
      final result = await saveAttachment(name, file.bytes);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            kIsWeb ? l10n.downloadStarted(name) : l10n.savedTo(result),
          ),
        ),
      );
    } catch (error) {
      _forget(widget.event);
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.downloadFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final info = event.infoMap;
    final size = (info['size'] as num?)?.toInt();
    final name = event.body.isEmpty ? context.l10n.attachment : event.body;
    final mime = event.attachmentMimetype;

    return InkWell(
      onTap: _download,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.det.surfaceHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.det.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_iconFor(mime), color: context.det.accent, size: 26),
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
                    size == null
                        ? _labelFor(mime, context.l10n)
                        : _formatBytes(size),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.det.textDim,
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
                : Icon(
                    Icons.download_outlined,
                    size: 20,
                    color: context.det.textDim,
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

  String _labelFor(String mime, AppLocalizations l10n) {
    if (mime.isEmpty) return l10n.file;
    return mime;
  }
}

class _AttachmentError extends StatelessWidget {
  const _AttachmentError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.det.surfaceHigh,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.broken_image_outlined,
              color: context.det.textDim,
              size: 26,
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: onRetry, child: Text(context.l10n.retry)),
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
