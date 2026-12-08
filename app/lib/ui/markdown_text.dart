import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Minimal inline markdown renderer: bold, italic, strikethrough, inline code
/// and links. Full CommonMark is out of scope; this covers what a chat needs.
class MarkdownText extends StatelessWidget {
  const MarkdownText({
    super.key,
    required this.text,
    this.style,
    this.linkColor,
  });

  final String text;
  final TextStyle? style;
  final Color? linkColor;

  static final RegExp _pattern = RegExp(
    r'\*\*(.+?)\*\*|`([^`]+)`|~~(.+?)~~|\*(.+?)\*|\[([^\]]+)\]\(([^)]+)\)',
  );

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final link = linkColor ?? Theme.of(context).colorScheme.secondary;
    return Text.rich(TextSpan(children: _parse(base, link)), style: base);
  }

  List<InlineSpan> _parse(TextStyle base, Color link) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final bold = match.group(1);
      final code = match.group(2);
      final strike = match.group(3);
      final italic = match.group(4);
      final linkText = match.group(5);
      final linkUrl = match.group(6);

      if (bold != null) {
        spans.add(
          TextSpan(
            text: bold,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? 14) - 1,
              backgroundColor: base.color?.withValues(alpha: 0.12),
            ),
          ),
        );
      } else if (strike != null) {
        spans.add(
          TextSpan(
            text: strike,
            style: const TextStyle(decoration: TextDecoration.lineThrough),
          ),
        );
      } else if (italic != null) {
        spans.add(
          TextSpan(
            text: italic,
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      } else if (linkText != null && linkUrl != null) {
        spans.add(
          TextSpan(
            text: linkText,
            style: TextStyle(
              color: link,
              decoration: TextDecoration.underline,
              decorationColor: link,
            ),
            recognizer: TapGestureRecognizer()..onTap = () => _open(linkUrl),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return spans;
  }

  static Future<void> _open(String raw) async {
    final parsed = Uri.tryParse(raw.trim());
    if (parsed == null) return;
    final uri = parsed.hasScheme ? parsed : Uri.tryParse('https://$raw');
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Ignore: no handler for this scheme.
    }
  }
}
