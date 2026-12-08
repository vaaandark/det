import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme.dart';
import 'image_packs.dart';

const _commonEmojis = <String>[
  '😀',
  '😁',
  '😂',
  '🤣',
  '😊',
  '😍',
  '😘',
  '😎',
  '🤔',
  '😅',
  '😭',
  '😢',
  '😡',
  '🥳',
  '😴',
  '🤯',
  '🥺',
  '😱',
  '🙃',
  '😇',
  '👍',
  '👎',
  '👏',
  '🙏',
  '💪',
  '🤝',
  '👀',
  '🫡',
  '🤙',
  '✌️',
  '❤️',
  '🧡',
  '💛',
  '💚',
  '💙',
  '💜',
  '🖤',
  '💔',
  '💯',
  '🔥',
  '🎉',
  '🎊',
  '✨',
  '⭐',
  '🌈',
  '☀️',
  '🌙',
  '⚡',
  '💫',
  '🎁',
  '✅',
  '❌',
  '⚠️',
  '❓',
  '❗',
  '💡',
  '📌',
  '📎',
  '🔗',
  '🔒',
  '🍕',
  '🍔',
  '🍟',
  '🍺',
  '☕',
  '🍰',
  '🍎',
  '🍉',
  '🌮',
  '🍜',
  '🐱',
  '🐶',
  '🦊',
  '🐼',
  '🐸',
  '🐧',
  '🦄',
  '🐝',
  '🌻',
  '🌲',
  '🚀',
  '🎮',
  '🎧',
  '🎵',
  '⚽',
  '🏀',
  '🎯',
  '🏆',
  '💻',
  '📱',
  '🙈',
  '🙉',
  '🙊',
  '💀',
  '👻',
  '🤖',
  '👽',
  '🤡',
  '💩',
  '🫠',
];

enum _Tab { emoji, sticker, custom }

/// Opens the emoji / sticker / custom emoji board.
///
/// [onText] receives text to insert into the composer, [onSticker] sends a
/// sticker event and [onPacksChanged] is called after a new image was added to
/// the user's personal pack.
Future<void> showEmojiPicker({
  required BuildContext context,
  required Room room,
  required ValueChanged<String> onText,
  required Future<void> Function(EmoteImage sticker) onSticker,
  required ValueChanged<ImagePacks> onPacksChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.det.surface,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: EmojiBoard(
        room: room,
        onText: onText,
        onSticker: onSticker,
        onPacksChanged: onPacksChanged,
        onDismiss: () => Navigator.pop(sheetContext),
      ),
    ),
  );
}

class EmojiBoard extends StatefulWidget {
  const EmojiBoard({
    super.key,
    required this.room,
    required this.onText,
    required this.onSticker,
    required this.onPacksChanged,
    required this.onDismiss,
  });

  final Room room;
  final ValueChanged<String> onText;
  final Future<void> Function(EmoteImage sticker) onSticker;
  final ValueChanged<ImagePacks> onPacksChanged;
  final VoidCallback onDismiss;

  @override
  State<EmojiBoard> createState() => _EmojiBoardState();
}

class _EmojiBoardState extends State<EmojiBoard> {
  _Tab _tab = _Tab.emoji;
  ImagePacks _packs = const ImagePacks();
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final packs = await ImagePacks.load(widget.room.client, widget.room);
    if (!mounted) return;
    setState(() => _packs = packs);
  }

  Future<void> _addImage() async {
    if (_adding) return;
    XFile? picked;
    try {
      picked = await openFile();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.uploadFailed('$error'))),
      );
      return;
    }
    if (picked == null || !mounted) return;

    setState(() => _adding = true);
    final imagesOnlyMessage = context.l10n.imagesOnly;
    try {
      final bytes = await picked.readAsBytes();
      final mime = picked.mimeType ?? 'image/png';
      if (!mime.startsWith('image/')) {
        throw Exception(imagesOnlyMessage);
      }
      await ImagePacks.addImage(
        client: widget.room.client,
        bytes: bytes,
        filename: picked.name,
        mimeType: mime,
      );
      final packs = await ImagePacks.load(widget.room.client, widget.room);
      if (!mounted) return;
      setState(() => _packs = packs);
      widget.onPacksChanged(packs);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.packImageAdded)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.uploadFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = switch (_tab) {
      _Tab.emoji => null,
      _Tab.sticker => _packs.stickers,
      _Tab.custom => _packs.emoticons,
    };
    final canAdd = _tab != _Tab.emoji;

    return SizedBox(
      height: 356,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Expanded(
            child: items == null
                ? _emojiGrid(context)
                : items.isEmpty
                ? _empty(context)
                : _imageGrid(context, items),
          ),
          Divider(height: 1, color: context.det.line),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                _tabButton(
                  _Tab.emoji,
                  Icons.emoji_emotions_outlined,
                  context.l10n.emojiTab,
                ),
                _tabButton(
                  _Tab.sticker,
                  Icons.sticky_note_2_outlined,
                  context.l10n.stickerTab,
                ),
                _tabButton(
                  _Tab.custom,
                  Icons.interests_outlined,
                  context.l10n.customEmojiTab,
                ),
                const Spacer(),
                if (canAdd)
                  IconButton(
                    onPressed: _adding ? null : _addImage,
                    tooltip: context.l10n.addPackImage,
                    visualDensity: VisualDensity.compact,
                    icon: _adding
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add_photo_alternate_outlined),
                    color: context.det.accent,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(_Tab tab, IconData icon, String tooltip) {
    final selected = _tab == tab;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => setState(() => _tab = tab),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          width: 38,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? context.det.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected ? context.det.accent : context.det.textDim,
          ),
        ),
      ),
    );
  }

  Widget _emojiGrid(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 50,
        mainAxisExtent: 44,
      ),
      itemCount: _commonEmojis.length,
      itemBuilder: (context, index) {
        final emoji = _commonEmojis[index];
        return InkWell(
          onTap: () {
            widget.onText(emoji);
            widget.onDismiss();
          },
          borderRadius: BorderRadius.circular(10),
          child: Center(
            child: Text(emoji, style: const TextStyle(fontSize: 24)),
          ),
        );
      },
    );
  }

  Widget _imageGrid(BuildContext context, List<EmoteImage> items) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 76,
        mainAxisExtent: 76,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            if (_tab == _Tab.sticker) {
              widget.onDismiss();
              widget.onSticker(item);
            } else {
              widget.onText(':${item.shortcode}:');
              widget.onDismiss();
            }
          },
          child: Tooltip(
            message: item.shortcode,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: context.det.surfaceHigh,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.det.line),
              ),
              child: CustomEmojiImage(emoji: item, size: 58),
            ),
          ),
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.emoji_emotions_outlined, color: context.det.textDim),
            const SizedBox(height: 8),
            Text(
              _tab == _Tab.sticker
                  ? context.l10n.noStickers
                  : context.l10n.noCustomEmoji,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _adding ? null : _addImage,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(context.l10n.addPackImage),
            ),
          ],
        ),
      ),
    );
  }
}
