import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/chat/image_packs.dart';

import '../core/error_log.dart';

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
  static final RegExp _headingDetectRe = RegExp(r'^#{1,3}\s+\S');
  static final RegExp _bulletDetectRe = RegExp(r'^[-*]\s+\S');
  static final RegExp _orderedDetectRe = RegExp(r'^\d+\.\s+\S');
  static final RegExp _ruleRe = RegExp(r'^(---|\*\*\*)$');
  static final RegExp _headingRe = RegExp(r'^(#{1,3})\s+(.+)$');
  static final RegExp _bulletRe = RegExp(r'^[-*]\s+(.+)$');
  static final RegExp _orderedRe = RegExp(r'^(\d+\.)\s+(.+)$');
  static final RegExp _trailingUrlPunctRe = RegExp(r'[.,!?;:]+$');

  /// Returns `true` when [source] contains zero Markdown, link, mention,
  /// spoiler, math, or custom-emote syntax triggers so it can render directly
  /// as a plain [Text] widget without allocating `TextSpan` lists or running
  /// four regex passes.
  static bool _isPlainTextFastPath(String source) {
    final len = source.length;
    for (var i = 0; i < len; i++) {
      final c = source.codeUnitAt(i);
      if (c == 0x2A /* * */ ||
          c == 0x60 /* ` */ ||
          c == 0x7E /* ~ */ ||
          c == 0x5B /* [ */ ||
          c == 0x7C /* | */ ||
          c == 0x24 /* $ */ ||
          c == 0x3A /* : */ ||
          c == 0x40 /* @ */ ||
          c == 0x23 /* # */ ||
          c == 0x3E /* > */ ) {
        return false;
      }
      // Check potential list/rule starters at start of line.
      if (i == 0 || source.codeUnitAt(i - 1) == 0x0A) {
        if (c == 0x2D /* - */ ||
            (c >= 0x30 && c <= 0x39) ||
            c == 0x20 ||
            c == 0x09) {
          // Only bail out if line actually starts with a block token after whitespace.
          var j = i;
          while (j < len &&
              (source.codeUnitAt(j) == 0x20 || source.codeUnitAt(j) == 0x09)) {
            j++;
          }
          if (j < len) {
            final first = source.codeUnitAt(j);
            if (first == 0x2D ||
                first == 0x2A ||
                first == 0x3E ||
                first == 0x23 ||
                (first >= 0x30 && first <= 0x39)) {
              return false;
            }
          }
        }
      }
    }
    return true;
  }

  static bool _hasBlockStructure(String source) {
    if (source.contains('```') || source.contains(r'$$')) return true;
    final len = source.length;
    var start = 0;
    while (start < len) {
      final nl = source.indexOf('\n', start);
      final end = nl == -1 ? len : nl;
      var i = start;
      while (i < end &&
          (source.codeUnitAt(i) == 0x20 || source.codeUnitAt(i) == 0x09)) {
        i++;
      }
      if (i < end) {
        final c = source.codeUnitAt(i);
        if (c == 0x3E /* > */ ) {
          if (i + 1 == end || source.codeUnitAt(i + 1) == 0x20) return true;
        } else if (c == 0x23 /* # */ ) {
          if (_headingDetectRe.hasMatch(source.substring(i, end))) return true;
        } else if (c == 0x2D /* - */ || c == 0x2A /* * */ ) {
          final line = source.substring(i, end);
          if (_bulletDetectRe.hasMatch(line) || _ruleRe.hasMatch(line.trim())) {
            return true;
          }
        } else if (c >= 0x30 && c <= 0x39) {
          if (_orderedDetectRe.hasMatch(source.substring(i, end))) return true;
        }
      }
      if (nl == -1) break;
      start = nl + 1;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;

    final jumboSize = jumboEmojiFontSize(text, emotes: emotes);
    if (jumboSize != null) {
      final link = linkColor ?? Theme.of(context).colorScheme.secondary;
      final mention = mentionColor ?? Theme.of(context).colorScheme.primary;
      final jumboStyle = base.copyWith(fontSize: jumboSize, height: 1.15);
      return Text.rich(
        TextSpan(
          children: _withSpecials(text.trim(), jumboStyle, link, mention),
        ),
        style: jumboStyle,
      );
    }

    if (_isPlainTextFastPath(text)) {
      return Text(text, style: base);
    }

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
      final heading = _headingRe.firstMatch(trimmed);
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
      if (_ruleRe.hasMatch(trimmed.trim())) {
        flushPara();
        blocks.add(const _RuleBlock());
        i++;
        continue;
      }

      // Unordered list item
      final bullet = _bulletRe.firstMatch(trimmed);
      if (bullet != null) {
        flushPara();
        blocks.add(_ListItemBlock(marker: '•', text: bullet.group(1)!));
        i++;
        continue;
      }

      // Ordered list item
      final ordered = _orderedRe.firstMatch(trimmed);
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
        final cleaned = bareUrl.replaceFirst(_trailingUrlPunctRe, '');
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
    } on Object catch (e, s) {
      DetErrorLog.warn('markdown_text:582', e, s);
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
  final ScrollController _scrollController = ScrollController();
  bool _copied = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncScrollCue);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollCue());
  }

  @override
  void didUpdateWidget(covariant _CodeBlockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollCue());
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncScrollCue);
    _scrollController.dispose();
    super.dispose();
  }

  void _syncScrollCue() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final next =
        pos.maxScrollExtent > 2 && pos.pixels < pos.maxScrollExtent - 2;
    if (next != _canScrollRight) {
      setState(() => _canScrollRight = next);
    }
  }

  Future<void> _copy() async {
    HapticFeedback.selectionClick();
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
    final fadeColor = dark
        ? Colors.black.withValues(alpha: 0.48)
        : Colors.black.withValues(alpha: 0.09);
    final border = (widget.base.color ?? Colors.grey).withValues(alpha: 0.16);
    final muted = (widget.base.color ?? Colors.grey).withValues(alpha: 0.62);

    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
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
          Stack(
            children: [
              Scrollbar(
                controller: _scrollController,
                thumbVisibility: _canScrollRight,
                thickness: 3,
                radius: const Radius.circular(2),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(10, 10, 14, 12),
                  child: Text(
                    widget.code,
                    style: widget.base.copyWith(
                      fontFamily: 'monospace',
                      fontSize: (widget.base.fontSize ?? 14) - 1,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
              if (_canScrollRight)
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  width: 22,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [fadeColor.withValues(alpha: 0), fadeColor],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cover = dark ? const Color(0xFF3A414E) : const Color(0xFFD0D6C9);
    return Semantics(
      button: !_revealed,
      excludeSemantics: !_revealed,
      label: _revealed ? null : 'spoiler',
      child: GestureDetector(
        onTap: () {
          if (!_revealed) HapticFeedback.selectionClick();
          setState(() => _revealed = true);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: _revealed ? Colors.transparent : cover,
            borderRadius: BorderRadius.circular(5),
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

final RegExp _customEmoteTokenRe = RegExp(r'^:([A-Za-z0-9_+-]+):$');
final RegExp _whitespaceSplitRe = RegExp(r'\s+');

/// Returns the number of emojis if [text] consists exclusively of Unicode
/// emoji grapheme clusters (ignoring whitespace), or `0` otherwise.
int countEmojiOnly(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  // Fast reject for ordinary ASCII prose before iterating grapheme clusters
  // (keep `#`, `*`, `0`-`9` eligible for keycap emoji sequences like `1️⃣`).
  final first = trimmed.codeUnitAt(0);
  if (first >= 0x21 &&
      first <= 0x7E &&
      first != 0x23 &&
      first != 0x2A &&
      (first < 0x30 || first > 0x39)) {
    return 0;
  }
  var count = 0;
  for (final grapheme in trimmed.characters) {
    if (grapheme.trim().isEmpty) continue;
    if (!_isEmojiGrapheme(grapheme)) return 0;
    count++;
  }
  return count;
}

/// Returns the number of known custom `:shortcode:` emotes if [text] consists
/// exclusively of whitespace-separated custom emotes present in [emotes].
int countCustomEmoteOnly(String text, Map<String, EmoteImage>? emotes) {
  if (emotes == null || emotes.isEmpty) return 0;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  final parts = trimmed.split(_whitespaceSplitRe);
  for (final part in parts) {
    final m = _customEmoteTokenRe.firstMatch(part);
    if (m == null || !emotes.containsKey(m.group(1))) return 0;
  }
  return parts.length;
}

/// Telegram-style scaled font size for emoji-only or custom-emote-only
/// messages, or `null` for regular text messages.
double? jumboEmojiFontSize(String text, {Map<String, EmoteImage>? emotes}) {
  final emojiCount = countEmojiOnly(text);
  if (emojiCount == 1) return 54;
  if (emojiCount == 2) return 44;
  if (emojiCount == 3) return 36;
  if (emojiCount >= 4 && emojiCount <= 6) return 28;

  final customCount = countCustomEmoteOnly(text, emotes);
  if (customCount == 1) return 42;
  if (customCount == 2 || customCount == 3) return 32;
  return null;
}

/// True when a bubble-layout message should render without a surrounding
/// bubble box (Telegram-style floating jumbo emoji for 1-3 emojis/emotes).
bool isFramelessJumboEmoji(String text, {Map<String, EmoteImage>? emotes}) {
  final emojiCount = countEmojiOnly(text);
  if (emojiCount >= 1 && emojiCount <= 3) return true;
  final customCount = countCustomEmoteOnly(text, emotes);
  return customCount >= 1 && customCount <= 3;
}

bool _isEmojiGrapheme(String grapheme) {
  final runes = grapheme.runes.toList();
  if (runes.isEmpty) return false;
  // Keycap emoji sequence: [0-9#*]\uFE0F?\u20E3
  if (runes.contains(0x20E3)) {
    final first = runes.first;
    return (first >= 0x30 && first <= 0x39) || first == 0x23 || first == 0x2A;
  }
  // Regional indicator flag pair (e.g. 🇨🇳, 🇺🇸).
  if (runes.length == 2 &&
      runes[0] >= 0x1F1E6 &&
      runes[0] <= 0x1F1FF &&
      runes[1] >= 0x1F1E6 &&
      runes[1] <= 0x1F1FF) {
    return true;
  }

  var hasEmojiCore = false;
  for (final r in runes) {
    if (r == 0x200D || r == 0xFE0F || r == 0xFE0E) continue; // ZWJ / VS
    if (r >= 0x1F3FB && r <= 0x1F3FF) continue; // Skin tone modifier
    if (r >= 0xE0020 && r <= 0xE007F) continue; // Subdivision flag tags
    if (_isEmojiCodePoint(r)) {
      hasEmojiCore = true;
      continue;
    }
    return false;
  }
  return hasEmojiCore;
}

bool _isEmojiCodePoint(int r) {
  return (r >= 0x1F300 && r <= 0x1FAFF) ||
      (r >= 0x1F000 && r <= 0x1F02F) ||
      (r >= 0x1F0A0 && r <= 0x1F0FF) ||
      (r >= 0x2600 && r <= 0x27BF) ||
      (r >= 0x231A && r <= 0x231B) ||
      (r >= 0x23E9 && r <= 0x23FA) ||
      (r >= 0x25AA && r <= 0x25AB) ||
      (r >= 0x25B6 && r <= 0x25C0) ||
      (r >= 0x25FB && r <= 0x25FE) ||
      (r >= 0x2B05 && r <= 0x2B07) ||
      (r >= 0x2B1B && r <= 0x2B1C) ||
      r == 0x2B50 ||
      r == 0x2B55 ||
      r == 0x2328 ||
      r == 0x23CF ||
      r == 0x203C ||
      r == 0x2049 ||
      r == 0x2122 ||
      r == 0x2139 ||
      (r >= 0x2194 && r <= 0x21AA) ||
      r == 0x2934 ||
      r == 0x2935 ||
      r == 0x3030 ||
      r == 0x303D ||
      r == 0x3297 ||
      r == 0x3299;
}
