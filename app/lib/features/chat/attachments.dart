import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../../ui/save_file.dart';
import '../../ui/theme.dart';

/// Full-resolution attachments cached in memory across rebuilds so scrolling
/// does not re-download, and newly sent images render instantaneously without
/// waiting for the server round-trip.
final Map<String, Future<MatrixFile>> _originals = {};

/// Synchronously available copies of already-loaded or locally sent files so
/// `FutureBuilder` renders on frame 1 with zero loading-spinner flicker.
final Map<String, MatrixFile> _resolved = {};

/// Primes the in-memory cache with locally sent bytes (keyed by `txid` and
/// later by the server `eventId`) so sent images appear immediately at full
/// quality with zero broken-image flicker.
void primeAttachmentCache(String key, MatrixFile file) {
  if (key.isEmpty) return;
  _resolved[key] = file;
  _originals[key] = Future<MatrixFile>.value(file);
}

MatrixFile? _peekOriginal(Event event) {
  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null) {
    final byTx = _resolved[txid];
    if (byTx != null) {
      _resolved.putIfAbsent(event.eventId, () => byTx);
      return byTx;
    }
  }
  return _resolved[event.eventId];
}

/// Loads the full-resolution / original decrypted bytes for [event], checking
/// locally primed uploads first (by `transaction_id` or `eventId`) so newly
/// sent media renders and plays instantaneously without waiting on the server.
Future<MatrixFile> loadAttachmentBytes(Event event) => _loadOriginal(event);

Future<MatrixFile> _loadOriginal(Event event) {
  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null && _originals.containsKey(txid)) {
    final existing = _originals[txid]!;
    _originals.putIfAbsent(event.eventId, () => existing);
    final resolved = _resolved[txid];
    if (resolved != null) {
      _resolved.putIfAbsent(event.eventId, () => resolved);
    }
    return existing;
  }

  final cached = _originals[event.eventId];
  if (cached != null) return cached;

  final future = event.downloadAndDecryptAttachment(getThumbnail: false).then((
    file,
  ) {
    _resolved[event.eventId] = file;
    if (txid != null) _resolved[txid] = file;
    return file;
  });
  _originals[event.eventId] = future;
  // Never leave a failed future stuck in cache, without spawning an unhandled
  // error future into the root zone.
  future.then<void>(
    (_) {},
    onError: (Object _) {
      if (identical(_originals[event.eventId], future)) {
        _originals.remove(event.eventId);
      }
    },
  );
  return future;
}

void _forget(Event event) {
  _originals.remove(event.eventId);
  _resolved.remove(event.eventId);
  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null) {
    _originals.remove(txid);
    _resolved.remove(txid);
  }
}

class AttachmentImage extends StatefulWidget {
  const AttachmentImage({
    super.key,
    required this.event,
    this.maxWidth = 320,
    this.maxHeight = 360,
  });

  final Event event;
  final double maxWidth;
  final double maxHeight;

  @override
  State<AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<AttachmentImage> {
  Future<MatrixFile>? _future;

  @override
  void initState() {
    super.initState();
    _future = _loadOriginal(widget.event);
  }

  @override
  void didUpdateWidget(covariant AttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        oldWidget.event.status != widget.event.status) {
      _future = _loadOriginal(widget.event);
    }
  }

  void _retry() {
    _forget(widget.event);
    setState(() {
      _future = _loadOriginal(widget.event);
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final width = (info['w'] as num?)?.toDouble();
    final height = (info['h'] as num?)?.toDouble();
    final hasDimensions =
        width != null && height != null && width > 0 && height > 0;
    final sending = widget.event.status == EventStatus.sending;
    final initial = _peekOriginal(widget.event);

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveMaxWidth = constraints.maxWidth.isFinite
            ? math.min(widget.maxWidth, constraints.maxWidth)
            : widget.maxWidth;
        final effectiveMaxHeight = widget.maxHeight;

        double? boxWidth;
        double? boxHeight;
        var cropped = false;
        if (hasDimensions) {
          final scale = math.min(
            1.0,
            math.min(effectiveMaxWidth / width, effectiveMaxHeight / height),
          );
          final scaledW = width * scale;
          final scaledH = height * scale;
          final minSide = math.min(72.0, effectiveMaxWidth);
          boxWidth = scaledW.clamp(minSide, effectiveMaxWidth).toDouble();
          boxHeight = scaledH.clamp(minSide, effectiveMaxHeight).toDouble();
          cropped =
              (boxWidth - scaledW).abs() > 1 || (boxHeight - scaledH).abs() > 1;
        }

        final fallbackW = math.min(effectiveMaxWidth, 240.0);
        final fallbackH = math.min(effectiveMaxHeight, 200.0);

        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: boxWidth ?? effectiveMaxWidth,
              maxHeight: boxHeight ?? effectiveMaxHeight,
              minWidth: boxWidth ?? math.min(120.0, effectiveMaxWidth),
              minHeight: boxHeight ?? math.min(96.0, effectiveMaxHeight),
            ),
            child: FutureBuilder<MatrixFile>(
              future: _future,
              initialData: initial,
              builder: (context, snapshot) {
                if (snapshot.hasError && snapshot.data == null) {
                  return SizedBox(
                    width: boxWidth ?? fallbackW,
                    height: boxHeight ?? fallbackH,
                    child: _AttachmentError(onRetry: _retry),
                  );
                }
                final file = snapshot.data;
                if (file == null) {
                  return SizedBox(
                    width: boxWidth ?? fallbackW,
                    height: boxHeight ?? fallbackH,
                    child: ColoredBox(
                      color: context.det.surfaceHigh,
                      child: const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                  );
                }
                return Stack(
                  children: [
                    GestureDetector(
                      onTap: () => _openViewer(context, file),
                      child: Image.memory(
                        file.bytes,
                        width: boxWidth,
                        height: boxHeight,
                        fit: (hasDimensions && !cropped)
                            ? BoxFit.cover
                            : BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                        errorBuilder: (context, _, _) => SizedBox(
                          width: boxWidth ?? fallbackW,
                          height: boxHeight ?? fallbackH,
                          child: _AttachmentError(onRetry: _retry),
                        ),
                      ),
                    ),
                    if (sending)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            shape: BoxShape.circle,
                          ),
                          child: const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _openViewer(BuildContext context, MatrixFile file) {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 6,
                child: Image.memory(
                  file.bytes,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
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
                        final rawName = widget.event.body.trim();
                        final name = rawName.isEmpty ? 'image.png' : rawName;
                        final result = await saveAttachment(name, file.bytes);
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
      final file = await _loadOriginal(widget.event);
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
