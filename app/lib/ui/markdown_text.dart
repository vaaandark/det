import 'package:flutter/gestures.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/chat/image_packs.dart';

/// Minimal inline markdown renderer: bold, italic, strikethrough, inline code
/// and links. Full CommonMark is out of scope; this covers what a chat needs.
class MarkdownText extends StatelessWidget {
  const MarkdownText({
    super.key,
    required this.text,
    this.style,
    this.linkColor,
    this.mentionColor,
    this.emotes,
  });

  final String text;
  final TextStyle? style;
  final Color? linkColor;
  final Color? mentionColor;
  final Map<String, EmoteImage>? emotes;

  static final RegExp _pattern = RegExp(
    r'\*\*(.+?)\*\*|`([^`]+)`|~~(.+?)~~|\*(.+?)\*|\[([^\]]+)\]\(([^)]+)\)|(https?://[^\s<>()]+)',
  );

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final link = linkColor ?? Theme.of(context).colorScheme.secondary;
    final mention = mentionColor ?? Theme.of(context).colorScheme.primary;
    final block = _blockMathPattern.firstMatch(text);
    if (block == null) {
      return Text.rich(
        TextSpan(children: _withSpecials(text, base, link, mention)),
        style: base,
      );
    }

    // Display math cannot live inside a single TextSpan, so split the message
    // into text segments and centered equations.
    final children = <Widget>[];
    var cursor = 0;
    for (final match in _blockMathPattern.allMatches(text)) {
      if (match.start > cursor) {
        children.add(
          Text.rich(
            TextSpan(
              children: _withSpecials(
                text.substring(cursor, match.start),
                base,
                link,
                mention,
              ),
            ),
            style: base,
          ),
        );
      }
      children.add(_blockMath(match.group(1)!, base));
      cursor = match.end;
    }
    if (cursor < text.length) {
      children.add(
        Text.rich(
          TextSpan(
            children: _withSpecials(
              text.substring(cursor),
              base,
              link,
              mention,
            ),
          ),
          style: base,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  static final RegExp _blockMathPattern = RegExp(r'\$\$([\s\S]+?)\$\$');
  static final RegExp _specialPattern = RegExp(
    r'\|\|([^|\n]+)\|\||\$([^$\n]+)\$|:([A-Za-z0-9_+-]+):',
  );

  Widget _blockMath(String tex, TextStyle base) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Math.tex(
          tex,
          mathStyle: MathStyle.display,
          textStyle: base.copyWith(fontSize: (base.fontSize ?? 14) + 2),
        ),
      ),
    );
  }

  List<InlineSpan> _withSpecials(
    String source,
    TextStyle base,
    Color link,
    Color mention,
  ) {
    final emoteMap = emotes;
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _specialPattern.allMatches(source)) {
      final spoiler = match.group(1);
      final math = match.group(2);
      final emoteKey = match.group(3);
      EmoteImage? emote;
      if (emoteKey != null && emoteMap != null) {
        emote = emoteMap[emoteKey];
        if (emote == null) continue;
      }
      if (spoiler == null && math == null && emote == null) continue;

      if (match.start > cursor) {
        spans.addAll(
          _parse(source.substring(cursor, match.start), base, link, mention),
        );
      }
      if (spoiler != null) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SpoilerText(text: spoiler, style: base),
          ),
        );
      } else if (math != null) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Math.tex(
              math,
              mathStyle: MathStyle.text,
              textStyle: base.copyWith(fontSize: base.fontSize ?? 14),
            ),
          ),
        );
      } else if (emote != null) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: CustomEmojiImage(
                emoji: emote,
                size: (base.fontSize ?? 14) * 1.35,
              ),
            ),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < source.length) {
      spans.addAll(_parse(source.substring(cursor), base, link, mention));
    }
    return spans;
  }

  List<InlineSpan> _parse(
    String source,
    TextStyle base,
    Color link,
    Color mention,
  ) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _pattern.allMatches(source)) {
      if (match.start > cursor) {
        spans.addAll(
          _mentionSpans(
            source.substring(cursor, match.start),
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
      final bareUrl = match.group(7);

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
      } else if (bareUrl != null) {
        final cleaned = bareUrl.replaceFirst(RegExp(r'[.,!?;:]+$'), '');
        final trailing = bareUrl.substring(cleaned.length);
        spans.add(
          TextSpan(
            text: cleaned,
            style: TextStyle(
              color: link,
              decoration: TextDecoration.underline,
              decorationColor: link,
            ),
            recognizer: TapGestureRecognizer()..onTap = () => _open(cleaned),
          ),
        );
        if (trailing.isNotEmpty) {
          spans.add(TextSpan(text: trailing));
        }
      }
      cursor = match.end;
    }
    if (cursor < source.length) {
      spans.addAll(
        _mentionSpans(source.substring(cursor), mention, base.fontSize ?? 14),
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

/// An inline `||spoiler||`: covered until the reader taps it.
class SpoilerText extends StatefulWidget {
  const SpoilerText({super.key, required this.text, this.style});

  final String text;
  final TextStyle? style;

  @override
  State<SpoilerText> createState() => _SpoilerTextState();
}

class _SpoilerTextState extends State<SpoilerText> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    final cover = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.82);
    return Semantics(
      button: true,
      label: _revealed ? widget.text : 'spoiler',
      child: GestureDetector(
        onTap: () => setState(() => _revealed = true),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: _revealed ? Colors.transparent : cover,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            widget.text,
            style: base.copyWith(
              color: _revealed ? base.color : Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }
}
