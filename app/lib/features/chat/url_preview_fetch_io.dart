import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/error_log.dart';

class HtmlHeadResponse {
  const HtmlHeadResponse({required this.finalUri, required this.html});

  final Uri finalUri;
  final String html;
}

const int _maxBytes = 128 * 1024;
const int _maxRedirects = 3;
const Duration _timeout = Duration(seconds: 5);

bool _isPrivateOrLocalAddress(InternetAddress addr) {
  if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
  final raw = addr.rawAddress;
  if (addr.type == InternetAddressType.IPv4 && raw.length == 4) {
    final a = raw[0];
    final b = raw[1];
    if (a == 0 || a == 10 || a == 127) return true;
    if (a == 100 && b >= 64 && b <= 127) return true; // CGNAT
    if (a == 169 && b == 254) return true; // link-local
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }
  if (addr.type == InternetAddressType.IPv6 && raw.length == 16) {
    // Unique local fc00::/7 or link-local fe80::/10
    if ((raw[0] & 0xfe) == 0xfc) return true;
    if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) return true;
  }
  return false;
}

Future<bool> _isSafeHost(String host) async {
  final lower = host.trim().toLowerCase();
  if (lower.isEmpty ||
      lower == 'localhost' ||
      lower.endsWith('.local') ||
      lower.endsWith('.internal')) {
    return false;
  }
  final literal = InternetAddress.tryParse(lower);
  if (literal != null) {
    return !_isPrivateOrLocalAddress(literal);
  }
  try {
    final addrs = await InternetAddress.lookup(lower).timeout(_timeout);
    if (addrs.isEmpty) return false;
    return addrs.every((a) => !_isPrivateOrLocalAddress(a));
  } on Object catch (e, s) {
    DetErrorLog.warn('url_preview_fetch_io:53', e, s);
    return false;
  }
}

/// Safely fetches only the opening bytes of an HTML page on native platforms
/// when the Matrix homeserver does not provide a URL preview.
Future<HtmlHeadResponse?> fetchHtmlHeadDirect(Uri url) async {
  if (url.scheme != 'http' && url.scheme != 'https') return null;
  final client = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..connectionTimeout = _timeout
    ..autoUncompress = true
    ..userAgent =
        'Mozilla/5.0 (compatible; DetMatrixClient/0.2; +https://github.com/vaaandark/det)';

  try {
    var current = url;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!await _isSafeHost(current.host)) return null;
      final req = await client.getUrl(current).timeout(_timeout);
      req.followRedirects = false;
      req.headers.set(
        HttpHeaders.acceptHeader,
        'text/html,application/xhtml+xml;q=0.9,*/*;q=0.1',
      );
      req.headers.set(
        HttpHeaders.acceptLanguageHeader,
        'zh-CN,zh;q=0.9,en;q=0.8',
      );

      final res = await req.close().timeout(_timeout);
      if (res.isRedirect && hop < _maxRedirects) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>().catchError((_) {});
        if (loc == null || loc.isEmpty) return null;
        final next = current.resolve(loc);
        if (next.scheme != 'http' && next.scheme != 'https') return null;
        current = next;
        continue;
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>().catchError((_) {});
        return null;
      }

      final mime = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      if (mime.isNotEmpty &&
          !mime.contains('html') &&
          !mime.contains('xhtml')) {
        await res.drain<void>().catchError((_) {});
        return null;
      }

      final bytes = <int>[];
      final completer = Completer<void>();
      late final StreamSubscription<List<int>> sub;
      sub = res.listen(
        (chunk) {
          final remaining = _maxBytes - bytes.length;
          if (remaining <= 0) {
            sub.cancel();
            if (!completer.isCompleted) completer.complete();
            return;
          }
          if (chunk.length <= remaining) {
            bytes.addAll(chunk);
          } else {
            bytes.addAll(chunk.sublist(0, remaining));
            sub.cancel();
            if (!completer.isCompleted) completer.complete();
          }
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );
      await completer.future.timeout(
        _timeout,
        onTimeout: () {
          sub.cancel();
        },
      );

      if (bytes.isEmpty) return null;
      final html = utf8.decode(bytes, allowMalformed: true);
      return HtmlHeadResponse(finalUri: current, html: html);
    }
    return null;
  } on Object catch (e, s) {
    DetErrorLog.warn('url_preview_fetch_io:147', e, s);
    return null;
  } finally {
    client.close(force: true);
  }
}
