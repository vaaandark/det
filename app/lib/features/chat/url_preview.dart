import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/network_monitor.dart';
import '../../ui/theme.dart';
import 'url_preview_fetch_stub.dart'
    if (dart.library.io) 'url_preview_fetch_io.dart';

import '../../core/error_log.dart';

/// Parsed metadata used to render a Telegram-style link preview card.
class UrlPreviewData {
  const UrlPreviewData({
    required this.url,
    this.siteName,
    this.title,
    this.description,
    this.imageUrl,
    this.imageRequiresMatrixAuth = false,
    this.imageWidth,
    this.imageHeight,
  });

  final Uri url;
  final String? siteName;
  final String? title;
  final String? description;
  final Uri? imageUrl;
  final bool imageRequiresMatrixAuth;
  final int? imageWidth;
  final int? imageHeight;

  bool get hasContent =>
      (title != null && title!.isNotEmpty) ||
      (description != null && description!.isNotEmpty) ||
      imageUrl != null;

  /// Mirrors Telegram's layout heuristic: small or square icons sit as a
  /// compact right-hand thumbnail, while wider photos/banners span full width.
  bool get useCompactThumbnail {
    final w = imageWidth;
    final h = imageHeight;
    if (w == null || h == null || w <= 0 || h <= 0) return false;
    if (w < 280) return true;
    final ratio = w / h;
    return ratio >= 0.75 && ratio <= 1.18 && w <= 512;
  }

  String get displaySiteName {
    final explicit = siteName?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    var host = url.host;
    if (host.startsWith('www.')) host = host.substring(4);
    return host;
  }
}

final RegExp _fencedCodeRe = RegExp(r'```[\s\S]*?```', multiLine: true);
final RegExp _inlineCodeRe = RegExp(r'`[^`\n]+`');
final RegExp _markdownLinkRe = RegExp(r'\[[^\]]+\]\((https?://[^\s)]+)\)');
final RegExp _bareUrlRe = RegExp(
  r'''https?://[A-Za-z0-9\-._~:/?#@!$&'()*+,;=%]+''',
);

/// Extracts the first previewable `http(s)` URL from [text], ignoring code
/// blocks and trimming trailing punctuation.
Uri? extractPreviewUrl(String text) {
  if (!text.contains('http://') && !text.contains('https://')) return null;
  final stripped = text
      .replaceAll(_fencedCodeRe, ' ')
      .replaceAll(_inlineCodeRe, ' ');

  final mdMatch = _markdownLinkRe.firstMatch(stripped);
  final bareMatch = _bareUrlRe.firstMatch(stripped);

  String? candidate;
  if (mdMatch != null && bareMatch != null) {
    candidate = mdMatch.start <= bareMatch.start
        ? mdMatch.group(1)
        : bareMatch.group(0);
  } else {
    candidate = mdMatch?.group(1) ?? bareMatch?.group(0);
  }
  if (candidate == null) return null;

  var cleaned = candidate.trim();
  while (cleaned.isNotEmpty) {
    final last = cleaned[cleaned.length - 1];
    if (last == ')') {
      final opens = '('.allMatches(cleaned).length;
      final closes = ')'.allMatches(cleaned).length;
      if (closes > opens) {
        cleaned = cleaned.substring(0, cleaned.length - 1);
        continue;
      }
      break;
    }
    if (_isTrailingPunctuation(last)) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
      continue;
    }
    break;
  }
  final uri = Uri.tryParse(cleaned);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
}

bool _isTrailingPunctuation(String ch) {
  const trailing = '.,;:!?)]}>。，；：！？）】」』、\'"';
  return trailing.contains(ch);
}

final RegExp _metaTagRe = RegExp(
  r'<meta\b[^>]*>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _attrRe = RegExp(
  r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
  dotAll: true,
);
final RegExp _titleTagRe = RegExp(
  r'<title\b[^>]*>(.*?)</title>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _headEndRe = RegExp(r'</head>', caseSensitive: false);

/// Parses OpenGraph, Twitter Card, and standard `<title>` / `<meta>` tags from
/// raw HTML into a [UrlPreviewData], returning `null` if no useful metadata
/// was found.
UrlPreviewData? parseHtmlLinkPreview(Uri pageUri, String html) {
  final headEnd = _headEndRe.firstMatch(html);
  final head = headEnd != null ? html.substring(0, headEnd.end) : html;

  final meta = <String, String>{};
  for (final tagMatch in _metaTagRe.allMatches(head)) {
    final tag = tagMatch.group(0)!;
    String? key;
    String? content;
    for (final attr in _attrRe.allMatches(tag)) {
      final name = attr.group(1)!.toLowerCase();
      final value = attr.group(2) ?? attr.group(3) ?? attr.group(4) ?? '';
      if (name == 'property' || name == 'name') {
        key ??= value.trim().toLowerCase();
      } else if (name == 'content') {
        content = value;
      }
    }
    if (key != null &&
        key.isNotEmpty &&
        content != null &&
        content.trim().isNotEmpty) {
      meta.putIfAbsent(key, () => decodeHtmlEntities(content!).trim());
    }
  }

  String? firstNonEmpty(List<String> keys) {
    for (final k in keys) {
      final v = meta[k];
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  var title = firstNonEmpty(['og:title', 'twitter:title']);
  if (title == null) {
    final titleMatch = _titleTagRe.firstMatch(head);
    if (titleMatch != null) {
      final raw = decodeHtmlEntities(titleMatch.group(1)!)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (raw.isNotEmpty) title = raw;
    }
  }

  final description = firstNonEmpty([
    'og:description',
    'twitter:description',
    'description',
  ]);
  final siteName = firstNonEmpty(['og:site_name', 'application-name']);

  Uri? imageUrl;
  final rawImage = firstNonEmpty([
    'og:image:secure_url',
    'og:image',
    'twitter:image',
    'twitter:image:src',
  ]);
  if (rawImage != null) {
    final resolved = Uri.tryParse(rawImage);
    if (resolved != null) {
      final full = resolved.hasScheme ? resolved : pageUri.resolveUri(resolved);
      if (full.scheme == 'http' || full.scheme == 'https') {
        imageUrl = full;
      }
    }
  }

  final width = int.tryParse(meta['og:image:width'] ?? '');
  final height = int.tryParse(meta['og:image:height'] ?? '');

  final result = UrlPreviewData(
    url: pageUri,
    siteName: siteName,
    title: title,
    description: description,
    imageUrl: imageUrl,
    imageWidth: width,
    imageHeight: height,
  );
  return result.hasContent ? result : null;
}

/// Decodes common named and numeric HTML entities.
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'),
    (match) {
      final token = match.group(1)!;
      if (token.startsWith('#x') || token.startsWith('#X')) {
        final code = int.tryParse(token.substring(2), radix: 16);
        return code != null ? String.fromCharCode(code) : match.group(0)!;
      }
      if (token.startsWith('#')) {
        final code = int.tryParse(token.substring(1));
        return code != null ? String.fromCharCode(code) : match.group(0)!;
      }
      return switch (token) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        'nbsp' => ' ',
        'mdash' => '—',
        'ndash' => '–',
        'hellip' => '…',
        'copy' => '©',
        _ => match.group(0)!,
      };
    },
  );
}

class _CacheEntry {
  _CacheEntry(this.data, this.cachedAt);
  final UrlPreviewData? data;
  final DateTime cachedAt;
}

/// Shared in-memory LRU cache and deduplicated loader for URL previews.
class UrlPreviewService {
  UrlPreviewService._();

  static const int _maxEntries = 200;
  static const Duration _negativeTtl = Duration(minutes: 10);

  static final Map<String, _CacheEntry> _cache = {};
  static final Map<String, Future<UrlPreviewData?>> _inFlight = {};

  static String _keyFor(Uri url) => url.toString();

  static bool hasCached(Uri url) {
    final entry = _cache[_keyFor(url)];
    if (entry == null) return false;
    if (entry.data == null &&
        DateTime.now().difference(entry.cachedAt) > _negativeTtl) {
      _cache.remove(_keyFor(url));
      return false;
    }
    return true;
  }

  static UrlPreviewData? peek(Uri url) {
    final key = _keyFor(url);
    final entry = _cache[key];
    if (entry == null) return null;
    if (entry.data == null &&
        DateTime.now().difference(entry.cachedAt) > _negativeTtl) {
      _cache.remove(key);
      return null;
    }
    // Touch LRU order.
    _cache.remove(key);
    _cache[key] = entry;
    return entry.data;
  }

  @visibleForTesting
  static void prime(Uri url, UrlPreviewData? data) {
    _put(_keyFor(url), data);
  }

  /// Drops cached negative (`null`) preview lookups so links encountered while
  /// offline can immediately reload once network connectivity returns.
  static void clearNegativeCache() {
    _cache.removeWhere((_, entry) => entry.data == null);
  }

  /// Clears cached URL previews (e.g. on account switch or logout so
  /// homeserver-authenticated preview metadata never leaks across sessions).
  static void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  static void _put(String key, UrlPreviewData? data) {
    _cache.remove(key);
    _cache[key] = _CacheEntry(data, DateTime.now());
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Resolves preview metadata for [url]:
  /// 1. Tries the Matrix homeserver preview endpoint (`client.getUrlPreview`).
  /// 2. On native platforms, falls back to a safe direct HTML `<head>` fetch
  ///    when the homeserver has URL previews disabled or returns empty data.
  static Future<UrlPreviewData?> load(
    Client client,
    Uri url, {
    int? timestampMs,
  }) {
    final key = _keyFor(url);
    if (hasCached(url)) {
      return Future<UrlPreviewData?>.value(peek(url));
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _fetch(client, url, timestampMs: timestampMs)
        .then((data) {
          _put(key, data);
          return data;
        })
        .catchError((_) {
          _put(key, null);
          return null;
        })
        .whenComplete(() {
          _inFlight.remove(key);
        });
    _inFlight[key] = future;
    return future;
  }

  static Future<UrlPreviewData?> _fetch(
    Client client,
    Uri url, {
    int? timestampMs,
  }) async {
    // Tier 1: Matrix homeserver URL preview API.
    if (client.isLogged()) {
      try {
        final preview = await client
            .getUrlPreview(url, ts: timestampMs)
            .timeout(const Duration(seconds: 5));
        final parsed = await _fromMatrixPreview(client, url, preview);
        if (parsed != null) return parsed;
      } on Object catch (e, s) {
        DetErrorLog.warn('url_preview:369', e, s);
        // Homeserver may have url_preview_enabled=false; fall through.
      }
    }

    // Tier 2: Safe direct HTML OpenGraph fetch on native platforms.
    final direct = await fetchHtmlHeadDirect(url);
    if (direct == null) return null;
    return parseHtmlLinkPreview(direct.finalUri, direct.html);
  }

  static Future<UrlPreviewData?> _fromMatrixPreview(
    Client client,
    Uri url,
    PreviewForUrl preview,
  ) async {
    final props = preview.additionalProperties;
    String? str(String key) {
      final v = props[key];
      if (v is String) {
        final trimmed = decodeHtmlEntities(v).trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
      return null;
    }

    int? numProp(String key) {
      final v = props[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    Uri? imageUrl;
    var needsAuth = false;
    final ogMxc = preview.ogImage;
    if (ogMxc != null) {
      if (ogMxc.scheme == 'mxc') {
        try {
          imageUrl = await ogMxc.getThumbnailUri(
            client,
            width: 800,
            height: 480,
          );
          needsAuth = true;
        } on Object catch (e, s) {
          DetErrorLog.warn('url_preview:415', e, s);
        }
      } else if (ogMxc.scheme == 'http' || ogMxc.scheme == 'https') {
        imageUrl = ogMxc;
      }
    }

    final data = UrlPreviewData(
      url: url,
      siteName: str('og:site_name'),
      title: str('og:title'),
      description: str('og:description'),
      imageUrl: imageUrl,
      imageRequiresMatrixAuth: needsAuth,
      imageWidth: numProp('og:image:width'),
      imageHeight: numProp('og:image:height'),
    );
    return data.hasContent ? data : null;
  }
}

/// Telegram-style rich link preview card embedded inside a chat message.
class UrlPreviewCard extends StatefulWidget {
  const UrlPreviewCard({
    super.key,
    required this.client,
    required this.url,
    required this.own,
    this.timestampMs,
    this.maxWidth = 360,
  });

  final Client client;
  final Uri url;
  final bool own;
  final int? timestampMs;
  final double maxWidth;

  @override
  State<UrlPreviewCard> createState() => _UrlPreviewCardState();
}

class _UrlPreviewCardState extends State<UrlPreviewCard> {
  UrlPreviewData? _data;

  @override
  void initState() {
    super.initState();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnect);
    _load();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnect);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant UrlPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _load();
    }
  }

  void _onReconnect() {
    if (!mounted || _data != null) return;
    UrlPreviewService.clearNegativeCache();
    _load();
  }

  void _load() {
    if (UrlPreviewService.hasCached(widget.url)) {
      _data = UrlPreviewService.peek(widget.url);
      return;
    }
    _data = null;
    final target = widget.url;
    UrlPreviewService.load(
      widget.client,
      target,
      timestampMs: widget.timestampMs,
    ).then((resolved) {
      if (!mounted || widget.url != target || resolved == null) return;
      setState(() => _data = resolved);
    });
  }

  Future<void> _open() async {
    try {
      await launchUrl(widget.url, mode: LaunchMode.externalApplication);
    } on Object catch (e, s) {
      DetErrorLog.warn('url_preview:506', e, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: data == null ? const SizedBox.shrink() : _buildCard(context, data),
    );
  }

  Widget _buildCard(BuildContext context, UrlPreviewData data) {
    final palette = context.det;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = widget.own ? palette.accent : palette.secondary;
    final textColor = widget.own ? palette.bubbleOwnText : palette.text;
    final subColor = widget.own
        ? palette.bubbleOwnText.withValues(alpha: 0.72)
        : palette.textDim;

    final imageHeaders =
        data.imageRequiresMatrixAuth && widget.client.accessToken != null
        ? {'authorization': 'Bearer ${widget.client.accessToken}'}
        : null;

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          data.displaySiteName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: accent,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.25,
          ),
        ),
        if (data.title != null && data.title!.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            data.title!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textColor,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
        if (data.description != null && data.description!.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            data.description!,
            maxLines: data.imageUrl != null ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: subColor, fontSize: 12.5, height: 1.35),
          ),
        ],
      ],
    );

    final compactThumb = data.imageUrl != null && data.useCompactThumbnail;
    final wideBanner = data.imageUrl != null && !data.useCompactThumbnail;

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final compactCacheW = (54 * dpr).round().clamp(64, 256);
    final bannerCacheW = (widget.maxWidth * dpr).round().clamp(240, 1200);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Material(
          color: accent.withValues(alpha: dark ? 0.13 : 0.075),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _open,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 3.2,
                  child: ColoredBox(color: accent),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (compactThumb)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: textBlock),
                            const SizedBox(width: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                data.imageUrl.toString(),
                                width: 54,
                                height: 54,
                                cacheWidth: compactCacheW,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                headers: imageHeaders,
                                errorBuilder: (ctx, err, st) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        )
                      else
                        textBlock,
                      if (wideBanner) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxHeight: 172,
                              minWidth: double.infinity,
                            ),
                            child: Image.network(
                              data.imageUrl.toString(),
                              width: double.infinity,
                              cacheWidth: bannerCacheW,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              headers: imageHeaders,
                              errorBuilder: (ctx, err, st) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
