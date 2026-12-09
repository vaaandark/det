import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/chat/image_packs.dart';

/// Block + inline Markdown renderer tailored for Matrix chat messages:
/// fenced code blocks (with copy button), blockquotes, headings, lists,
/// horizontal rules, bold/italic/strikethrough/inline code, Markdown & bare
/// URLs, custom `:shortcode:` emotes, `@mention`/`#room` pills, `||spoiler||`,
/// and inline/display KaTeX math.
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

  static final RegExp _blockMathPattern = RegExp(r'\$\$([\s\S]+?)\$\$');
  static final RegExp _specialPattern = RegExp(
    r'\|\|([^|\n]+)\|\||\$([^$\n]+)\$|:([A-Za-z0-9_+-]+):',
  );
  static final RegExp _mentionPattern = RegExp(
    r'(?<![\w@])(@room|@[A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+|#[A-Za-z0-9._=/+-]+:[A-Za-z0-9.-]+)',
  );

  static bool _hasBlockStructure(String source) {
    if (source.contains('```') || source.contains(r'$$')) return true;
    for (final line in source.split('\n')) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('> ') ||
          trimmed == '>' ||
          RegExp(r'^#{1,3}\s+\S').hasMatch(trimmed) ||
          RegExp(r'^[-*]\s+\S').hasMatch(trimmed) ||
          RegExp(r'^\d+\.\s+\S').hasMatch(trimmed) ||
          RegExp(r'^(---|\*\*\*)$').hasMatch(trimmed.trim())) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final link = linkColor ?? Theme.of(context).colorScheme.secondary;
    final mention = mentionColor ?? Theme.of(context).colorScheme.primary;

    if (!_hasBlockStructure(text)) {
      return Text.rich(
        TextSpan(children: _withSpecials(text, base, link, mention)),
        style: base,
      );
    }

    final blocks = _parseBlocks(text);
    if (blocks.length == 1 && blocks.first is _ParagraphBlock) {
      return _buildParagraph(
        (blocks.first as _ParagraphBlock).text,
        base,
        link,
        mention,
      );
    }

    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) children.add(const SizedBox(height: 6));
      final block = blocks[i];
      switch (block) {
        case _CodeBlock(:final language, :final code):
          children.add(
            _CodeBlockView(language: language, code: code, base: base),
          );
        case _QuoteBlock(:final text):
          children.add(
            Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: mention.withValues(alpha: 0.7),
                    width: 2.5,
                  ),
                ),
              ),
              child: _buildParagraph(
                text,
                base.copyWith(color: base.color?.withValues(alpha: 0.82)),
                link,
                mention,
              ),
            ),
          );
        case _HeadingBlock(:final level, :final text):
          final delta = switch (level) {
            1 => 4.0,
            2 => 2.5,
            _ => 1.0,
          };
          children.add(
            _buildParagraph(
              text,
              base.copyWith(
                fontSize: (base.fontSize ?? 14) + delta,
                fontWeight: FontWeight.w700,
              ),
              link,
              mention,
            ),
          );
        case _ListItemBlock(:final marker, :final text):
          children.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    marker,
                    style: base.copyWith(
                      color: base.color?.withValues(alpha: 0.72),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Flexible(child: _buildParagraph(text, base, link, mention)),
              ],
            ),
          );
        case _RuleBlock():
          children.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Divider(
                height: 1,
                color: (base.color ?? Colors.grey).withValues(alpha: 0.22),
              ),
            ),
          );
        case _ParagraphBlock(:final text):
          children.add(_buildParagraph(text, base, link, mention));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<_Block> _parseBlocks(String source) {
    final blocks = <_Block>[];
    final lines = source.split('\n');
    final para = <String>[];

    void flushPara() {
      if (para.isEmpty) return;
      blocks.add(_ParagraphBlock(para.join('\n')));
      para.clear();
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trimLeft();

      // Fenced code block: ```lang ... ```
      if (trimmed.startsWith('```')) {
        flushPara();
        final language = trimmed.substring(3).trim();
        final codeLines = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++; // Consume closing fence.
        blocks.add(
          _CodeBlock(
            language: language.isEmpty ? null : language,
            code: codeLines.join('\n'),
          ),
        );
        continue;
      }

      // Blockquote: consecutive lines starting with `>`
      if (trimmed.startsWith('> ') || trimmed == '>') {
        flushPara();
        final quoteLines = <String>[];
        while (i < lines.length) {
          final t = lines[i].trimLeft();
          if (t.startsWith('> ')) {
            quoteLines.add(t.substring(2));
          } else if (t == '>') {
            quoteLines.add('');
          } else {
            break;
          }
          i++;
        }
        blocks.add(_QuoteBlock(quoteLines.join('\n').trim()));
        continue;
      }

      // Heading: # / ## / ###
      final heading = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(trimmed);
      if (heading != null) {
        flushPara();
        blocks.add(
          _HeadingBlock(
            level: heading.group(1)!.length,
            text: heading.group(2)!.trim(),
          ),
        );
        i++;
        continue;
      }

      // Horizontal rule
      if (RegExp(r'^(---|\*\*\*)$').hasMatch(trimmed.trim())) {
        flushPara();
        blocks.add(const _RuleBlock());
        i++;
        continue;
      }

      // Unordered list item
      final bullet = RegExp(r'^[-*]\s+(.+)$').firstMatch(trimmed);
      if (bullet != null) {
        flushPara();
        blocks.add(_ListItemBlock(marker: '•', text: bullet.group(1)!));
        i++;
        continue;
      }

      // Ordered list item
      final ordered = RegExp(r'^(\d+\.)\s+(.+)$').firstMatch(trimmed);
      if (ordered != null) {
        flushPara();
        blocks.add(
          _ListItemBlock(marker: ordered.group(1)!, text: ordered.group(2)!),
        );
        i++;
        continue;
      }

      if (trimmed.isEmpty) {
        flushPara();
        i++;
        continue;
      }

      para.add(line);
      i++;
    }
    flushPara();
    return blocks;
  }

  Widget _buildParagraph(
    String source,
    TextStyle base,
    Color link,
    Color mention,
  ) {
    final block = _blockMathPattern.firstMatch(source);
    if (block == null) {
      return Text.rich(
        TextSpan(children: _withSpecials(source, base, link, mention)),
        style: base,
      );
    }

    final children = <Widget>[];
    var cursor = 0;
    for (final match in _blockMathPattern.allMatches(source)) {
      if (match.start > cursor) {
        children.add(
          Text.rich(
            TextSpan(
              children: _withSpecials(
                source.substring(cursor, match.start),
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
    if (cursor < source.length) {
      children.add(
        Text.rich(
          TextSpan(
            children: _withSpecials(
              source.substring(cursor),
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

sealed class _Block {
  const _Block();
}

class _ParagraphBlock extends _Block {
  const _ParagraphBlock(this.text);
  final String text;
}

class _CodeBlock extends _Block {
  const _CodeBlock({required this.language, required this.code});
  final String? language;
  final String code;
}

class _QuoteBlock extends _Block {
  const _QuoteBlock(this.text);
  final String text;
}

class _HeadingBlock extends _Block {
  const _HeadingBlock({required this.level, required this.text});
  final int level;
  final String text;
}

class _ListItemBlock extends _Block {
  const _ListItemBlock({required this.marker, required this.text});
  final String marker;
  final String text;
}

class _RuleBlock extends _Block {
  const _RuleBlock();
}

class _CodeBlockView extends StatefulWidget {
  const _CodeBlockView({
    required this.language,
    required this.code,
    required this.base,
  });

  final String? language;
  final String code;
  final TextStyle base;

  @override
  State<_CodeBlockView> createState() => _CodeBlockViewState();
}

class _CodeBlockViewState extends State<_CodeBlockView> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark
        ? Colors.black.withValues(alpha: 0.32)
        : Colors.black.withValues(alpha: 0.05);
    final border = (widget.base.color ?? Colors.grey).withValues(alpha: 0.16);
    final muted = (widget.base.color ?? Colors.grey).withValues(alpha: 0.62);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: border)),
            ),
            child: Row(
              children: [
                Text(
                  widget.language ?? 'code',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: _copy,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      _copied ? Icons.check : Icons.copy,
                      size: 14,
                      color: muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: Text(
              widget.code,
              style: widget.base.copyWith(
                fontFamily: 'monospace',
                fontSize: (widget.base.fontSize ?? 14) - 1,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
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
