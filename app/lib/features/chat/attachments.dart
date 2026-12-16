import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/network_monitor.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../../ui/blurhash.dart';
import '../../ui/save_file.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';

/// Computes a bounded physical-pixel decode width for inline chat thumbnails so
/// multi-megapixel original photos don't consume tens of megabytes of GPU RAM
/// while scrolling on mobile. Returns `null` for animated GIFs so animation
/// frames remain intact.
int? imageDecodeCacheWidth({
  required double logicalWidth,
  required double devicePixelRatio,
  String? mimeType,
}) {
  final lower = mimeType?.toLowerCase() ?? '';
  if (lower == 'image/gif' || lower == 'image/webp') return null;
  if (!logicalWidth.isFinite || logicalWidth <= 0) return null;
  final dpr = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio
      : 1.0;
  return (logicalWidth * dpr).round().clamp(64, 1600);
}

/// Default upper bounds for the in-memory decrypted attachment LRU cache.
const int kDefaultAttachmentCacheMaxEntries = 120;
const int kDefaultAttachmentCacheMaxBytes = 80 * 1024 * 1024;
const int kDefaultAttachmentMaxCacheableBytes = 16 * 1024 * 1024;

int _cacheMaxEntries = kDefaultAttachmentCacheMaxEntries;
int _cacheMaxBytes = kDefaultAttachmentCacheMaxBytes;
int _cacheMaxSingleBytes = kDefaultAttachmentMaxCacheableBytes;

/// Deduplicated in-flight downloads (cleared as soon as each future settles so
/// large media never stays pinned in memory outside the LRU cache).
final Map<String, Future<MatrixFile>> _inFlight = {};
final Map<String, Future<MatrixFile>> _thumbInFlight = {};

/// LRU-ordered decrypted attachments (oldest first, newest last) bounded by
/// [_cacheMaxEntries] and [_cacheMaxBytes].
final Map<String, MatrixFile> _resolved = {};
int _resolvedBytes = 0;

/// Compact LRU cache for inline thumbnails (`getThumbnail: true`), kept
/// separate from [_resolved] so opening the lightbox still fetches full quality.
const int _kThumbCacheMaxEntries = 180;
const int _kThumbCacheMaxBytes = 24 * 1024 * 1024;
final Map<String, MatrixFile> _resolvedThumb = {};
int _resolvedThumbBytes = 0;

/// Maps local `transaction_id`s to server `eventId`s so locally primed uploads
/// don't duplicate byte accounting once echoed back by the homeserver.
final Map<String, String> _txAliases = {};

@visibleForTesting
int get attachmentCacheEntryCount => _resolved.length;

@visibleForTesting
int get attachmentCacheByteSize => _resolvedBytes;

@visibleForTesting
void configureAttachmentCacheForTest({
  int? maxEntries,
  int? maxBytes,
  int? maxSingleBytes,
}) {
  _cacheMaxEntries = maxEntries ?? kDefaultAttachmentCacheMaxEntries;
  _cacheMaxBytes = maxBytes ?? kDefaultAttachmentCacheMaxBytes;
  _cacheMaxSingleBytes = maxSingleBytes ?? kDefaultAttachmentMaxCacheableBytes;
}

/// Drops all cached attachment bytes (e.g. on account switch or logout).
void clearAttachmentCache() {
  _inFlight.clear();
  _thumbInFlight.clear();
  _resolved.clear();
  _resolvedThumb.clear();
  _txAliases.clear();
  _resolvedBytes = 0;
  _resolvedThumbBytes = 0;
  clearBlurHashCache();
}

MatrixFile? _touchResolved(String key) {
  final existing = _resolved.remove(key);
  if (existing == null) return null;
  _resolved[key] = existing;
  return existing;
}

void _removeResolved(String key) {
  final removed = _resolved.remove(key);
  if (removed != null) {
    _resolvedBytes -= removed.bytes.length;
    if (_resolvedBytes < 0) _resolvedBytes = 0;
  }
}

void _putResolved(String key, MatrixFile file, {bool allowOversize = false}) {
  if (key.isEmpty) return;
  final size = file.bytes.length;
  if (!allowOversize && size > _cacheMaxSingleBytes) return;
  if (size > _cacheMaxBytes) return;

  _removeResolved(key);
  _resolved[key] = file;
  _resolvedBytes += size;
  _evictIfNeeded();
}

void _evictIfNeeded() {
  while (_resolved.isNotEmpty &&
      (_resolved.length > _cacheMaxEntries ||
          _resolvedBytes > _cacheMaxBytes)) {
    final oldestKey = _resolved.keys.first;
    _removeResolved(oldestKey);
    _txAliases.removeWhere(
      (tx, target) => tx == oldestKey || target == oldestKey,
    );
  }
}

/// Primes the in-memory cache with locally sent bytes (keyed by `txid` and
/// later promoted to the server `eventId`) so sent images appear immediately at
/// full quality with zero broken-image flicker.
void primeAttachmentCache(String key, MatrixFile file) {
  if (key.isEmpty) return;
  _putResolved(key, file, allowOversize: true);
}

MatrixFile? _peekOriginal(Event event) {
  final byEvent = _touchResolved(event.eventId);
  if (byEvent != null) return byEvent;

  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null && txid.isNotEmpty) {
    final aliasedEventId = _txAliases[txid];
    if (aliasedEventId != null) {
      final aliased = _touchResolved(aliasedEventId);
      if (aliased != null) return aliased;
    }
    final byTx = _resolved.remove(txid);
    if (byTx != null) {
      _resolvedBytes -= byTx.bytes.length;
      if (_resolvedBytes < 0) _resolvedBytes = 0;
      _putResolved(event.eventId, byTx, allowOversize: true);
      if (txid != event.eventId) {
        _txAliases[txid] = event.eventId;
      }
      return byTx;
    }
  }
  return null;
}

/// Whether an inline chat photo should fetch its lightweight Matrix thumbnail
/// first instead of downloading the full multi-megapixel original.
///
/// Animated GIF/WebP images, stickers, locally sending uploads, and events
/// without a thumbnail always use the original attachment.
bool shouldPreferInlineThumbnail(Event event) {
  if (event.type == EventTypes.Sticker ||
      event.messageType == MessageTypes.Sticker) {
    return false;
  }
  if (event.status == EventStatus.sending) return false;
  final mime = (event.infoMap['mimetype'] as String?)?.toLowerCase() ?? '';
  if (mime == 'image/gif' || mime == 'image/webp') return false;
  return event.hasThumbnail;
}

MatrixFile? _peekThumbnail(Event event) {
  final existing = _resolvedThumb.remove(event.eventId);
  if (existing == null) return null;
  _resolvedThumb[event.eventId] = existing;
  return existing;
}

void _putThumbnail(String key, MatrixFile file) {
  if (key.isEmpty) return;
  final size = file.bytes.length;
  if (size > _kThumbCacheMaxBytes) return;
  final prev = _resolvedThumb.remove(key);
  if (prev != null) {
    _resolvedThumbBytes -= prev.bytes.length;
    if (_resolvedThumbBytes < 0) _resolvedThumbBytes = 0;
  }
  _resolvedThumb[key] = file;
  _resolvedThumbBytes += size;
  while (_resolvedThumb.isNotEmpty &&
      (_resolvedThumb.length > _kThumbCacheMaxEntries ||
          _resolvedThumbBytes > _kThumbCacheMaxBytes)) {
    final oldest = _resolvedThumb.keys.first;
    final removed = _resolvedThumb.remove(oldest);
    if (removed != null) {
      _resolvedThumbBytes -= removed.bytes.length;
      if (_resolvedThumbBytes < 0) _resolvedThumbBytes = 0;
    }
  }
}

/// Returns either an already-cached full original or inline thumbnail for
/// [event] without initiating network I/O.
MatrixFile? _peekInlineImage(Event event) =>
    _peekOriginal(event) ?? _peekThumbnail(event);

/// Loads an inline image for [event], preferring the Matrix thumbnail when
/// available (falling back to the original if thumbnail download fails).
Future<MatrixFile> _loadInlineImage(Event event) {
  final cachedOriginal = _peekOriginal(event);
  if (cachedOriginal != null) return Future<MatrixFile>.value(cachedOriginal);

  if (!shouldPreferInlineThumbnail(event)) {
    return _loadOriginal(event);
  }

  final cachedThumb = _peekThumbnail(event);
  if (cachedThumb != null) return Future<MatrixFile>.value(cachedThumb);

  final pendingThumb = _thumbInFlight[event.eventId];
  if (pendingThumb != null) return pendingThumb;

  final future = event
      .downloadAndDecryptAttachment(getThumbnail: true)
      .then((file) {
        _putThumbnail(event.eventId, file);
        return file;
      })
      .catchError((Object _) => _loadOriginal(event));
  _thumbInFlight[event.eventId] = future;
  future.then<void>(
    (_) {
      if (identical(_thumbInFlight[event.eventId], future)) {
        _thumbInFlight.remove(event.eventId);
      }
    },
    onError: (Object _) {
      if (identical(_thumbInFlight[event.eventId], future)) {
        _thumbInFlight.remove(event.eventId);
      }
    },
  );
  return future;
}

/// Loads the full-resolution / original decrypted bytes for [event], checking
/// locally primed uploads first (by `transaction_id` or `eventId`) so newly
/// sent media renders and plays instantaneously without waiting on the server.
Future<MatrixFile> loadAttachmentBytes(Event event) => _loadOriginal(event);

Future<MatrixFile> _loadOriginal(Event event) {
  final cached = _peekOriginal(event);
  if (cached != null) return Future<MatrixFile>.value(cached);

  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null && txid.isNotEmpty) {
    final pendingTx = _inFlight[txid];
    if (pendingTx != null) return pendingTx;
  }

  final pending = _inFlight[event.eventId];
  if (pending != null) return pending;

  final future = event.downloadAndDecryptAttachment(getThumbnail: false).then((
    file,
  ) {
    _putResolved(event.eventId, file);
    if (txid != null && txid.isNotEmpty && txid != event.eventId) {
      _txAliases[txid] = event.eventId;
    }
    return file;
  });
  _inFlight[event.eventId] = future;
  if (txid != null && txid.isNotEmpty) {
    _inFlight[txid] = future;
  }
  // Always release the in-flight reference once settled so large files and
  // failed attempts never stay pinned outside the LRU budget.
  future.then<void>(
    (_) {
      if (identical(_inFlight[event.eventId], future)) {
        _inFlight.remove(event.eventId);
      }
      if (txid != null && identical(_inFlight[txid], future)) {
        _inFlight.remove(txid);
      }
    },
    onError: (Object _) {
      if (identical(_inFlight[event.eventId], future)) {
        _inFlight.remove(event.eventId);
      }
      if (txid != null && identical(_inFlight[txid], future)) {
        _inFlight.remove(txid);
      }
    },
  );
  return future;
}

void _forget(Event event) {
  _inFlight.remove(event.eventId);
  _thumbInFlight.remove(event.eventId);
  _removeResolved(event.eventId);
  final removedThumb = _resolvedThumb.remove(event.eventId);
  if (removedThumb != null) {
    _resolvedThumbBytes -= removedThumb.bytes.length;
    if (_resolvedThumbBytes < 0) _resolvedThumbBytes = 0;
  }
  final txid = event.unsigned?['transaction_id'] as String?;
  if (txid != null && txid.isNotEmpty) {
    _inFlight.remove(txid);
    _removeResolved(txid);
    final aliased = _txAliases.remove(txid);
    if (aliased != null) {
      _removeResolved(aliased);
    }
  }
}

String _attachmentFileNameWithExt(String rawName, String? mimeType) {
  final base = rawName.isEmpty ? 'image' : rawName;
  final dot = base.lastIndexOf('.');
  if (dot > 0 &&
      dot < base.length - 1 &&
      !base.substring(dot + 1).contains(' ')) {
    return base;
  }
  final ext = switch (mimeType?.toLowerCase().split(';').first.trim()) {
    'image/webp' => '.webp',
    'image/gif' => '.gif',
    'image/jpeg' || 'image/jpg' => '.jpg',
    'image/avif' => '.avif',
    'image/svg+xml' => '.svg',
    _ => '.png',
  };
  return '$base$ext';
}

class AttachmentImage extends StatefulWidget {
  const AttachmentImage({
    super.key,
    required this.event,
    this.maxWidth = 320,
    this.maxHeight = 360,
    this.galleryEvents,
    this.isSticker = false,
  });

  final Event event;
  final double maxWidth;
  final double maxHeight;

  /// Optional chronological list of image events in the same room so opening
  /// the lightbox allows swiping between adjacent photos.
  final List<Event>? galleryEvents;

  /// Whether this image is a Matrix `m.sticker` event. Stickers render with
  /// [BoxFit.contain] (never cropping transparent edges) and show their alt
  /// text (`body`) as a tooltip on hover.
  final bool isSticker;

  @override
  State<AttachmentImage> createState() => _AttachmentImageState();
}

class _AttachmentImageState extends State<AttachmentImage> {
  Future<MatrixFile>? _future;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _startLoad();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
  }

  @override
  void didUpdateWidget(covariant AttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId ||
        oldWidget.event.status != widget.event.status) {
      _startLoad();
    }
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    super.dispose();
  }

  void _startLoad() {
    _failed = false;
    final future = _loadInlineImage(widget.event);
    future.then(
      (_) {},
      onError: (_) {
        _failed = true;
      },
    );
    _future = future;
  }

  void _onReconnected() {
    if (!mounted || !_failed) return;
    _retry();
  }

  void _retry() {
    _forget(widget.event);
    setState(_startLoad);
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.event.infoMap;
    final width = (info['w'] as num?)?.toDouble();
    final height = (info['h'] as num?)?.toDouble();
    final hasDimensions =
        width != null && height != null && width > 0 && height > 0;
    final sending = widget.event.status == EventStatus.sending;
    final initial = _peekInlineImage(widget.event);
    final rawBlurHash = info['xyz.amorgan.blurhash'];
    final blurHash = rawBlurHash is String && rawBlurHash.trim().isNotEmpty
        ? rawBlurHash.trim()
        : null;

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
          final minWidth = math.min(72.0, effectiveMaxWidth);
          final minHeight = math.min(72.0, effectiveMaxHeight);
          boxWidth = scaledW.clamp(minWidth, effectiveMaxWidth).toDouble();
          boxHeight = scaledH.clamp(minHeight, effectiveMaxHeight).toDouble();
          cropped =
              (boxWidth - scaledW).abs() > 1 || (boxHeight - scaledH).abs() > 1;
        }

        final isSticker =
            widget.isSticker ||
            widget.event.type == EventTypes.Sticker ||
            widget.event.messageType == MessageTypes.Sticker;
        final fallbackW = math.min(
          effectiveMaxWidth,
          isSticker ? 140.0 : 240.0,
        );
        final fallbackH = math.min(
          effectiveMaxHeight,
          isSticker ? 140.0 : 200.0,
        );

        return ClipRRect(
          borderRadius: BorderRadius.circular(isSticker ? 8 : 14),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: boxWidth ?? effectiveMaxWidth,
              maxHeight: boxHeight ?? effectiveMaxHeight,
              minWidth: isSticker
                  ? (boxWidth ?? 0.0)
                  : (boxWidth ?? math.min(120.0, effectiveMaxWidth)),
              minHeight: isSticker
                  ? (boxHeight ?? 0.0)
                  : (boxHeight ?? math.min(96.0, effectiveMaxHeight)),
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
                  return BlurHashPlaceholder(
                    hash: blurHash,
                    width: boxWidth ?? fallbackW,
                    height: boxHeight ?? fallbackH,
                    child: const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final mime = (info['mimetype'] as String?) ?? file.mimeType;
                final cacheW = imageDecodeCacheWidth(
                  logicalWidth: boxWidth ?? effectiveMaxWidth,
                  devicePixelRatio: dpr,
                  mimeType: mime,
                );
                Widget imageWidget = Image.memory(
                  file.bytes,
                  width: boxWidth,
                  height: boxHeight,
                  cacheWidth: cacheW,
                  fit: (!isSticker && hasDimensions && !cropped)
                      ? BoxFit.cover
                      : BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  errorBuilder: (context, _, _) => SizedBox(
                    width: boxWidth ?? fallbackW,
                    height: boxHeight ?? fallbackH,
                    child: _AttachmentError(onRetry: _retry),
                  ),
                );
                final altText = widget.event.body.trim();
                if (isSticker && altText.isNotEmpty) {
                  imageWidget = Tooltip(message: altText, child: imageWidget);
                }
                return Stack(
                  children: [
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => _openViewer(context, file),
                        child: imageWidget,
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
    final gallery = widget.galleryEvents;
    final galleryIndex = gallery == null
        ? -1
        : gallery.indexWhere((e) => e.eventId == widget.event.eventId);

    final Widget page;
    if (gallery != null && gallery.length > 1 && galleryIndex >= 0) {
      page = ImageLightboxPage.gallery(
        events: gallery,
        initialIndex: galleryIndex,
      );
    } else if (_peekOriginal(widget.event) == null) {
      // Inline view used a lightweight thumbnail — open event-backed lightbox
      // so the viewer displays the thumbnail immediately while upgrading to
      // full original resolution and saving full original bytes.
      page = ImageLightboxPage.gallery(events: [widget.event], initialIndex: 0);
    } else {
      final info = widget.event.infoMap;
      final rawW = info['w'];
      final rawH = info['h'];
      final w = rawW is num && rawW.isFinite ? rawW.toInt() : null;
      final h = rawH is num && rawH.isFinite ? rawH.toInt() : null;
      final rawName = widget.event.body.trim();
      final mime = (info['mimetype'] as String?) ?? file.mimeType;
      final name = _attachmentFileNameWithExt(rawName, mime);
      final dimensions = (w != null && h != null && w > 0 && h > 0)
          ? '$w × $h'
          : null;
      page = ImageLightboxPage(
        bytes: file.bytes,
        fileName: name,
        dimensions: dimensions,
      );
    }

    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, _, _) => page,
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }
}

/// Full-screen black image viewer with pinch-to-zoom, double-tap zoom,
/// tap-to-toggle chrome, swipe-down dismiss, one-tap save, and optional
/// horizontal gallery swiping across multiple photos in the room.
class ImageLightboxPage extends StatefulWidget {
  const ImageLightboxPage({
    super.key,
    required Uint8List this.bytes,
    required String this.fileName,
    this.dimensions,
  }) : galleryEvents = null,
       initialIndex = 0;

  const ImageLightboxPage.gallery({
    super.key,
    required List<Event> events,
    required this.initialIndex,
  }) : galleryEvents = events,
       bytes = null,
       fileName = null,
       dimensions = null;

  final Uint8List? bytes;
  final String? fileName;
  final String? dimensions;
  final List<Event>? galleryEvents;
  final int initialIndex;

  @override
  State<ImageLightboxPage> createState() => _ImageLightboxPageState();
}

class _ImageLightboxPageState extends State<ImageLightboxPage> {
  PageController? _pageController;
  late int _currentIndex;
  bool _showChrome = true;
  bool _pageZoomed = false;
  bool _saving = false;
  double _dragDy = 0;

  bool get _isGallery =>
      widget.galleryEvents != null && widget.galleryEvents!.isNotEmpty;

  int get _pageCount => _isGallery ? widget.galleryEvents!.length : 1;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, math.max(0, _pageCount - 1));
    if (_isGallery) {
      _pageController = PageController(initialPage: _currentIndex);
    }
  }

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  String _activeFileName() {
    if (_isGallery) {
      final event = widget.galleryEvents![_currentIndex];
      final raw = event.body.trim();
      final mime = event.infoMap['mimetype'] as String?;
      return _attachmentFileNameWithExt(raw, mime);
    }
    return widget.fileName ?? 'image.png';
  }

  String? _activeSubtitle() {
    String? dims;
    if (_isGallery) {
      final info = widget.galleryEvents![_currentIndex].infoMap;
      final rawW = info['w'];
      final rawH = info['h'];
      final w = rawW is num && rawW.isFinite ? rawW.toInt() : null;
      final h = rawH is num && rawH.isFinite ? rawH.toInt() : null;
      if (w != null && h != null && w > 0 && h > 0) {
        dims = '$w × $h';
      }
    } else {
      dims = widget.dimensions;
    }
    if (_pageCount > 1) {
      final counter = '${_currentIndex + 1} / $_pageCount';
      return dims == null ? counter : '$counter · $dims';
    }
    return dims;
  }

  Future<Uint8List?> _activeBytes() async {
    if (!_isGallery) return widget.bytes;
    final event = widget.galleryEvents![_currentIndex];
    final cached = _peekOriginal(event);
    if (cached != null) return cached.bytes;
    final loaded = await _loadOriginal(event);
    return loaded.bytes;
  }

  void _stepPage(int delta) {
    final controller = _pageController;
    if (controller == null || _pageZoomed) return;
    final target = (_currentIndex + delta).clamp(0, _pageCount - 1);
    if (target == _currentIndex) return;
    controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    HapticFeedback.selectionClick();
    setState(() => _saving = true);
    final l10n = context.l10n;
    final name = _activeFileName();
    try {
      final bytes = await _activeBytes();
      if (bytes == null || bytes.isEmpty) return;
      final result = await saveAttachment(name, bytes);
      if (!mounted) return;
      DetToast.show(
        context,
        kIsWeb ? l10n.downloadStarted(name) : l10n.savedTo(result),
      );
    } catch (error) {
      if (mounted) {
        DetToast.show(context, l10n.downloadFailed('$error'), isError: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final opacity = (1.0 - (_dragDy.abs() / 320.0)).clamp(0.0, 1.0);
    final dragScale = (1.0 - (_dragDy.abs() / 1400.0)).clamp(0.84, 1.0);
    const lightboxBars = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    );
    final activeName = _activeFileName();
    final subtitle = _activeSubtitle();

    final Widget viewerContent = _isGallery
        ? PageView.builder(
            controller: _pageController,
            physics: _pageZoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: _pageCount,
            onPageChanged: (index) {
              setState(() {
                _currentIndex = index;
                _pageZoomed = false;
              });
            },
            itemBuilder: (context, index) => _LightboxEventSlide(
              event: widget.galleryEvents![index],
              onTap: () => setState(() => _showChrome = !_showChrome),
              onZoomChanged: (zoomed) {
                if (index == _currentIndex && zoomed != _pageZoomed) {
                  setState(() => _pageZoomed = zoomed);
                }
              },
            ),
          )
        : _ZoomableLightboxImage(
            bytes: widget.bytes!,
            onTap: () => setState(() => _showChrome = !_showChrome),
            onZoomChanged: (zoomed) {
              if (zoomed != _pageZoomed) {
                setState(() => _pageZoomed = zoomed);
              }
            },
          );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: lightboxBars,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).pop(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _stepPage(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _stepPage(1),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.black.withValues(alpha: opacity),
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onVerticalDragUpdate: _pageZoomed
                      ? null
                      : (details) {
                          setState(() => _dragDy += details.delta.dy);
                        },
                  onVerticalDragEnd: _pageZoomed
                      ? null
                      : (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          if (_dragDy.abs() > 110 || velocity.abs() > 750) {
                            Navigator.of(context).pop();
                          } else {
                            setState(() => _dragDy = 0);
                          }
                        },
                  child: Transform.translate(
                    offset: Offset(0, _dragDy),
                    child: Transform.scale(
                      scale: dragScale,
                      child: viewerContent,
                    ),
                  ),
                ),
                IgnorePointer(
                  ignoring: !_showChrome,
                  child: AnimatedOpacity(
                    opacity: _showChrome ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.72),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 6, 8, 14),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: context.l10n.close,
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(
                                    Icons.arrow_back,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        activeName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      if (subtitle != null)
                                        Text(
                                          subtitle,
                                          style: TextStyle(
                                            color: Colors.white.withValues(
                                              alpha: 0.72,
                                            ),
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: context.l10n.download,
                                  onPressed: _saving ? null : _save,
                                  icon: _saving
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.download_rounded,
                                          color: Colors.white,
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_isGallery &&
                    !_pageZoomed &&
                    _showChrome &&
                    MediaQuery.sizeOf(context).width >= 600) ...[
                  if (_currentIndex > 0)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14),
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.45),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: IconButton(
                            onPressed: () => _stepPage(-1),
                            icon: const Icon(
                              Icons.chevron_left_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_currentIndex < _pageCount - 1)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.45),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: IconButton(
                            onPressed: () => _stepPage(1),
                            icon: const Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LightboxEventSlide extends StatefulWidget {
  const _LightboxEventSlide({
    required this.event,
    required this.onTap,
    required this.onZoomChanged,
  });

  final Event event;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_LightboxEventSlide> createState() => _LightboxEventSlideState();
}

class _LightboxEventSlideState extends State<_LightboxEventSlide> {
  Future<MatrixFile>? _future;

  @override
  void initState() {
    super.initState();
    _future = _loadOriginal(widget.event);
  }

  @override
  void didUpdateWidget(covariant _LightboxEventSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId) {
      _future = _loadOriginal(widget.event);
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _peekInlineImage(widget.event);
    return FutureBuilder<MatrixFile>(
      future: _future,
      initialData: initial,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          if (snapshot.hasError) {
            return Center(
              child: IconButton(
                onPressed: () {
                  _forget(widget.event);
                  setState(() => _future = _loadOriginal(widget.event));
                },
                icon: const Icon(
                  Icons.refresh,
                  color: Colors.white70,
                  size: 32,
                ),
              ),
            );
          }
          return const Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white70,
            ),
          );
        }
        return _ZoomableLightboxImage(
          bytes: file.bytes,
          onTap: widget.onTap,
          onZoomChanged: widget.onZoomChanged,
        );
      },
    );
  }
}

class _ZoomableLightboxImage extends StatefulWidget {
  const _ZoomableLightboxImage({
    required this.bytes,
    required this.onTap,
    required this.onZoomChanged,
  });

  final Uint8List bytes;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableLightboxImage> createState() => _ZoomableLightboxImageState();
}

class _ZoomableLightboxImageState extends State<_ZoomableLightboxImage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoomAnim;
  Animation<Matrix4>? _matrixTween;
  Offset? _doubleTapPos;
  bool _lastZoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_notifyZoom);
    _zoomAnim =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final value = _matrixTween?.value;
          if (value != null) _transform.value = value;
        });
  }

  @override
  void dispose() {
    _transform.removeListener(_notifyZoom);
    _zoomAnim.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.05;

  void _notifyZoom() {
    final zoomed = _isZoomed;
    if (zoomed != _lastZoomed) {
      _lastZoomed = zoomed;
      widget.onZoomChanged(zoomed);
    }
  }

  void _handleDoubleTap() {
    final target = Matrix4.identity();
    if (!_isZoomed) {
      final pos = _doubleTapPos;
      const scale = 2.6;
      if (pos != null) {
        final dx = -pos.dx * (scale - 1);
        final dy = -pos.dy * (scale - 1);
        target.translateByDouble(dx, dy, 0, 1);
      }
      target.scaleByDouble(scale, scale, 1, 1);
    }
    _matrixTween = Matrix4Tween(
      begin: _transform.value,
      end: target,
    ).animate(CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic));
    _zoomAnim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (details) => _doubleTapPos = details.localPosition,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1.0,
        maxScale: 6.0,
        child: Center(
          child: Image.memory(
            widget.bytes,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            gaplessPlayback: true,
          ),
        ),
      ),
    );
  }
}

/// Compact square image thumbnail used inside reply quote bars.
class ReplyImageThumb extends StatefulWidget {
  const ReplyImageThumb({super.key, required this.event, this.size = 36});

  final Event event;
  final double size;

  @override
  State<ReplyImageThumb> createState() => _ReplyImageThumbState();
}

class _ReplyImageThumbState extends State<ReplyImageThumb> {
  Future<MatrixFile>? _future;

  @override
  void initState() {
    super.initState();
    _future = _loadInlineImage(widget.event);
  }

  @override
  void didUpdateWidget(covariant ReplyImageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.eventId != widget.event.eventId) {
      _future = _loadInlineImage(widget.event);
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _peekInlineImage(widget.event);
    final rawBlurHash = widget.event.infoMap['xyz.amorgan.blurhash'];
    final blurHash = rawBlurHash is String && rawBlurHash.trim().isNotEmpty
        ? rawBlurHash.trim()
        : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: FutureBuilder<MatrixFile>(
          future: _future,
          initialData: initial,
          builder: (context, snapshot) {
            final file = snapshot.data;
            if (file == null) {
              return BlurHashPlaceholder(
                hash: blurHash,
                width: widget.size,
                height: widget.size,
                child: Icon(
                  Icons.image_outlined,
                  size: 18,
                  color: context.det.textDim,
                ),
              );
            }
            final cacheW = imageDecodeCacheWidth(
              logicalWidth: widget.size,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
              mimeType: file.mimeType,
            );
            final isSticker =
                widget.event.type == EventTypes.Sticker ||
                widget.event.messageType == MessageTypes.Sticker;
            return Image.memory(
              file.bytes,
              width: widget.size,
              height: widget.size,
              cacheWidth: cacheW,
              fit: isSticker ? BoxFit.contain : BoxFit.cover,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => ColoredBox(
                color: context.det.surfaceHigh,
                child: Icon(
                  Icons.image_outlined,
                  size: 18,
                  color: context.det.textDim,
                ),
              ),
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
    final l10n = context.l10n;
    try {
      final file = await _loadOriginal(widget.event);
      final rawFn = widget.event.content['filename'];
      final rawFilename = rawFn is String ? rawFn.trim() : null;
      final name = (rawFilename != null && rawFilename.isNotEmpty)
          ? rawFilename
          : (widget.event.body.isEmpty ? l10n.attachment : widget.event.body);
      final result = await saveAttachment(name, file.bytes);
      if (!mounted) return;
      DetToast.show(
        context,
        kIsWeb ? l10n.downloadStarted(name) : l10n.savedTo(result),
      );
    } catch (error) {
      _forget(widget.event);
      if (mounted) {
        DetToast.show(context, l10n.downloadFailed('$error'), isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final info = event.infoMap;
    final rawSize = info['size'];
    final size = rawSize is num && rawSize.isFinite ? rawSize.toInt() : null;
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
