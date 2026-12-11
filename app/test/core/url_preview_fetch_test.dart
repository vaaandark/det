import 'package:det/features/chat/url_preview.dart';
import 'package:det/features/chat/url_preview_fetch_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fetchHtmlHeadDirect SSRF & scheme guards', () {
    test('rejects private, loopback, CGNAT, link-local, internal, and non-HTTP URLs immediately', () async {
      final blocked = <String>[
        'file:///etc/passwd',
        'ftp://example.com/file.txt',
        'javascript:alert(1)',
        'http://localhost:8080/admin',
        'http://127.0.0.1/secret',
        'http://10.0.0.1/router',
        'http://172.16.0.5/internal',
        'http://192.168.1.1/setup',
        'http://169.254.169.254/latest/meta-data/',
        'http://100.64.0.1/cgnat',
        'http://0.0.0.0/',
        'http://[::1]/loopback',
        'http://[fc00::1]/ula',
        'http://[fe80::1]/link-local',
        'https://printer.local/status',
        'https://service.internal/metrics',
      ];
      for (final raw in blocked) {
        final result = await fetchHtmlHeadDirect(Uri.parse(raw));
        expect(result, isNull, reason: 'Expected SSRF block for $raw');
      }
    });
  });

  group('UrlPreviewService HTML parsing & LRU cache', () {
    setUp(() => UrlPreviewService.clearCache());

    test('parses OpenGraph, Twitter Card, HTML entities, relative og:image, and title fallback', () {
      final base = Uri.parse('https://blog.example.org/posts/sliding-sync');
      const html = '''
<!doctype html>
<html>
<head>
  <title>Fallback &amp; Title</title>
  <meta property="og:title" content="MSC4186 &mdash; Fast Sync &quot;Now&quot;">
  <meta property="og:description" content="Instant startup &amp; &lt;200ms sync.">
  <meta property="og:site_name" content="Matrix Blog">
  <meta property="og:image" content="/assets/banner.png">
</head>
<body>hello</body>
</html>
''';
      final parsed = parseHtmlLinkPreview(base, html);
      expect(parsed, isNotNull);
      expect(parsed!.title, 'MSC4186 — Fast Sync "Now"');
      expect(parsed.description, 'Instant startup & <200ms sync.');
      expect(parsed.siteName, 'Matrix Blog');
      expect(
        parsed.imageUrl,
        Uri.parse('https://blog.example.org/assets/banner.png'),
      );

      final titleOnly = parseHtmlLinkPreview(
        base,
        '<html><head><title>Plain &amp; Simple</title></head></html>',
      );
      expect(titleOnly?.title, 'Plain & Simple');
      expect(titleOnly?.imageUrl, isNull);
    });

    test('extractPreviewUrl extracts first HTTP(S) link without trailing punctuation and ignores code blocks', () {
      expect(
        extractPreviewUrl(
          'Check https://matrix.org/docs/. Ignore ftp://bad.host.',
        ),
        Uri.parse('https://matrix.org/docs/'),
      );
      expect(
        extractPreviewUrl(
          '`https://inline-code.example/` then (https://example.org/a?x=1&y=2).',
        ),
        Uri.parse('https://example.org/a?x=1&y=2'),
      );
      expect(
        extractPreviewUrl('```dart\nfinal u = "https://fenced.example/";\n```'),
        isNull,
      );
      expect(
        decodeHtmlEntities('A &amp; B &lt;C&gt; &quot;D&quot; &#39;E&#39;'),
        'A & B <C> "D" \'E\'',
      );
    });

    test('enforces 200-entry LRU bound and clearCache removes all entries', () {
      for (var i = 0; i < 210; i++) {
        final u = Uri.parse('https://example.org/item/$i');
        UrlPreviewService.prime(u, UrlPreviewData(url: u, title: 'Item $i'));
      }
      expect(
        UrlPreviewService.hasCached(Uri.parse('https://example.org/item/0')),
        isFalse,
      );
      expect(
        UrlPreviewService.hasCached(Uri.parse('https://example.org/item/209')),
        isTrue,
      );

      UrlPreviewService.clearCache();
      expect(
        UrlPreviewService.hasCached(Uri.parse('https://example.org/item/209')),
        isFalse,
      );
    });
  });
}
