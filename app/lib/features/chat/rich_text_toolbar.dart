import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Markdown formatting operations exposed in [RichTextFormatToolbar].
enum MarkdownFormatAction {
  bold,
  italic,
  strikethrough,
  inlineCode,
  codeBlock,
  quote,
  bulletList,
  spoiler,
  link,
}

/// Applies [action] to [value] (wrapping or toggling around the active
/// selection, or inserting delimiters at the caret) and returns the updated
/// [TextEditingValue].
TextEditingValue applyMarkdownFormat(
  TextEditingValue value,
  MarkdownFormatAction action,
) {
  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
  final lo = start <= end ? start : end;
  final hi = start <= end ? end : start;
  final selected = text.substring(lo, hi);

  TextEditingValue wrap(String prefix, String suffix) {
    // Toggle off when the selection is already wrapped with prefix/suffix.
    if (lo >= prefix.length &&
        hi + suffix.length <= text.length &&
        text.substring(lo - prefix.length, lo) == prefix &&
        text.substring(hi, hi + suffix.length) == suffix) {
      final next =
          text.substring(0, lo - prefix.length) +
          selected +
          text.substring(hi + suffix.length);
      return TextEditingValue(
        text: next,
        selection: TextSelection(
          baseOffset: lo - prefix.length,
          extentOffset: hi - prefix.length,
        ),
      );
    }
    final next =
        text.substring(0, lo) + prefix + selected + suffix + text.substring(hi);
    if (selected.isEmpty) {
      final caret = lo + prefix.length;
      return TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: caret),
      );
    }
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: lo + prefix.length,
        extentOffset: hi + prefix.length,
      ),
    );
  }

  TextEditingValue prefixLines(String linePrefix) {
    final lineStart = lo == 0 ? 0 : text.lastIndexOf('\n', lo - 1) + 1;
    final rawLineEnd = text.indexOf('\n', hi);
    final lineEnd = rawLineEnd == -1 ? text.length : rawLineEnd;
    final block = text.substring(lineStart, lineEnd);
    final lines = block.split('\n');
    final allPrefixed = lines.every((l) => l.startsWith(linePrefix));
    final updated = lines
        .map(
          (l) => allPrefixed ? l.substring(linePrefix.length) : '$linePrefix$l',
        )
        .join('\n');
    final next =
        text.substring(0, lineStart) + updated + text.substring(lineEnd);
    final delta = updated.length - block.length;
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: (hi + delta).clamp(0, next.length),
      ),
    );
  }

  switch (action) {
    case MarkdownFormatAction.bold:
      return wrap('**', '**');
    case MarkdownFormatAction.italic:
      return wrap('*', '*');
    case MarkdownFormatAction.strikethrough:
      return wrap('~~', '~~');
    case MarkdownFormatAction.inlineCode:
      return wrap('`', '`');
    case MarkdownFormatAction.spoiler:
      return wrap('||', '||');
    case MarkdownFormatAction.codeBlock:
      final leading = lo > 0 && text[lo - 1] != '\n' ? '\n```\n' : '```\n';
      final trailing = hi < text.length && text[hi] != '\n'
          ? '\n```\n'
          : '\n```';
      return wrap(leading, trailing);
    case MarkdownFormatAction.quote:
      return prefixLines('> ');
    case MarkdownFormatAction.bulletList:
      return prefixLines('- ');
    case MarkdownFormatAction.link:
      final trimmed = selected.trim();
      final looksLikeUrl =
          trimmed.startsWith('http://') || trimmed.startsWith('https://');
      if (looksLikeUrl) {
        final next =
            '${text.substring(0, lo)}[]($trimmed)${text.substring(hi)}';
        return TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: lo + 1),
        );
      }
      const urlPlaceholder = 'https://';
      final label = selected.isEmpty ? 'link' : selected;
      final inserted = '[$label]($urlPlaceholder)';
      final next = text.substring(0, lo) + inserted + text.substring(hi);
      final urlStart = lo + label.length + 3;
      return TextEditingValue(
        text: next,
        selection: TextSelection(
          baseOffset: urlStart,
          extentOffset: urlStart + urlPlaceholder.length,
        ),
      );
  }
}

/// Compact horizontally scrollable Markdown formatting bar docked above the
/// chat composer (matching Element X's rich-text toolbar).
class RichTextFormatToolbar extends StatelessWidget {
  const RichTextFormatToolbar({
    super.key,
    required this.onFormat,
    required this.onClose,
  });

  final ValueChanged<MarkdownFormatAction> onFormat;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final l10n = context.l10n;
    final items = <(MarkdownFormatAction, IconData, String)>[
      (MarkdownFormatAction.bold, Icons.format_bold, l10n.formatBold),
      (MarkdownFormatAction.italic, Icons.format_italic, l10n.formatItalic),
      (
        MarkdownFormatAction.strikethrough,
        Icons.format_strikethrough,
        l10n.formatStrike,
      ),
      (MarkdownFormatAction.inlineCode, Icons.code, l10n.formatCode),
      (
        MarkdownFormatAction.codeBlock,
        Icons.data_object_rounded,
        l10n.formatCodeBlock,
      ),
      (
        MarkdownFormatAction.quote,
        Icons.format_quote_rounded,
        l10n.formatQuote,
      ),
      (
        MarkdownFormatAction.bulletList,
        Icons.format_list_bulleted_rounded,
        l10n.formatBulletList,
      ),
      (
        MarkdownFormatAction.spoiler,
        Icons.visibility_off_outlined,
        l10n.formatSpoiler,
      ),
      (MarkdownFormatAction.link, Icons.link_rounded, l10n.formatLink),
    ];

    return Container(
      height: 36,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: palette.surfaceHigh,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (action, icon, tooltip) in items)
                    Tooltip(
                      message: tooltip,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onFormat(action),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Icon(icon, size: 17, color: palette.text),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          VerticalDivider(
            width: 1,
            indent: 7,
            endIndent: 7,
            color: palette.line,
          ),
          Tooltip(
            message: l10n.close,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onClose,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                child: Icon(Icons.close, size: 16, color: palette.textDim),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
