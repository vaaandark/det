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
    this.mentionColor,
  });

  final String text;
  final TextStyle? style;
  final Color? linkColor;
  final Color? mentionColor;

  static final RegExp _pattern = RegExp(
    r'\*\*(.+?)\*\*|`([^`]+)`|~~(.+?)~~|\*(.+?)\*|\[([^\]]+)\]\(([^)]+)\)',
  );

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final link = linkColor ?? Theme.of(context).colorScheme.secondary;
    final mention = mentionColor ?? Theme.of(context).colorScheme.primary;
    return Text.rich(
      TextSpan(children: _parse(base, link, mention)),
      style: base,
    );
  }

  List<InlineSpan> _parse(TextStyle base, Color link, Color mention) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.addAll(
          _mentionSpans(
            text.substring(cursor, match.start),
            mention,
            base.fontSize ?? 14,
          ),
        );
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
      spans.addAll(
        _mentionSpans(text.substring(cursor), mention, base.fontSize ?? 14),
      );
    }
    return spans;
  }

  static final RegExp _mentionPattern = RegExp(
    r'(?<![\w@])(@room|@[A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+|#[A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+)',
  );

  List<InlineSpan> _mentionSpans(String text, Color color, double fontSize) {
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in _mentionPattern.allMatches(text)) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start)));
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 1),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              match.group(0)!,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w600,
                fontSize: fontSize,
              ),
            ),
          ),
        ),
      );
      start = match.end;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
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
