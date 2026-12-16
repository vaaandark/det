import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/sliding_sync.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import 'clipboard_paste.dart';
import 'emoji_data.dart';
import 'image_packs.dart';
import 'photo_picker.dart';

import '../../core/error_log.dart';

/// Merges local MRU recent emojis with remote `io.element.recent_emoji`
/// frequency counts (Element / Cinny compatible), preserving local recency at
/// the front and appending high-frequency synced emojis without duplicates.
List<String> mergeSyncedRecentEmojis({
  required List<String> local,
  required Map<String, int> remote,
  int maxItems = RecentEmojis.maxItems,
}) {
  final remoteSorted = remote.entries.toList()
    ..sort((a, b) {
      final countCmp = b.value.compareTo(a.value);
      return countCmp != 0 ? countCmp : a.key.compareTo(b.key);
    });
  final seen = <String>{};
  final merged = <String>[];
  for (final item in local) {
    final trimmed = item.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      merged.add(trimmed);
      if (merged.length >= maxItems) return merged;
    }
  }
  for (final entry in remoteSorted) {
    final trimmed = entry.key.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      merged.add(trimmed);
      if (merged.length >= maxItems) return merged;
    }
  }
  return merged;
}

/// Persists the user's most recently tapped emojis locally and synchronizes
/// them across devices via Matrix `io.element.recent_emoji` account data.
class RecentEmojis extends ChangeNotifier {
  RecentEmojis._();

  static final RecentEmojis instance = RecentEmojis._();
  static const _prefKey = 'emoji.recent.v1';
  static const int maxItems = 24;

  List<String> _emojis = const [];
  bool _loaded = false;
  Client? _client;
  Timer? _syncDebounce;
  final List<String> _pendingRemote = [];

  List<String> get emojis => _emojis;

  void attachClient(Client? client) {
    if (identical(_client, client)) return;
    _client = client;
    _syncDebounce?.cancel();
    _syncDebounce = null;
    _pendingRemote.clear();
    if (client != null) {
      unawaited(syncFromClient());
    }
  }

  void detachClient(Client client) {
    if (!identical(_client, client)) return;
    attachClient(null);
  }

  /// Pulls `io.element.recent_emoji` from the attached Matrix client's account
  /// data and merges it into the local list.
  Future<void> syncFromClient() async {
    await ensureLoaded();
    final client = _client;
    if (client == null || !client.isLogged()) return;
    final remote = client.recentEmojis;
    if (remote.isEmpty) return;
    final merged = mergeSyncedRecentEmojis(
      local: _emojis,
      remote: remote,
      maxItems: maxItems,
    );
    if (listEquals(merged, _emojis)) return;
    _emojis = List<String>.unmodifiable(merged);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefKey, merged);
    } on Object catch (e, s) {
      DetErrorLog.warn('emoji_picker:105', e, s);
    }
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefKey);
      if (saved != null && saved.isNotEmpty) {
        _emojis = List<String>.unmodifiable(saved.take(maxItems));
        notifyListeners();
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('emoji_picker:118', e, s);
    }
  }

  Future<void> record(String emoji) async {
    final trimmed = emoji.trim();
    if (trimmed.isEmpty) return;
    final next = <String>[
      trimmed,
      ..._emojis.where((item) => item != trimmed),
    ].take(maxItems).toList();
    _emojis = List<String>.unmodifiable(next);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefKey, next);
    } on Object catch (e, s) {
      DetErrorLog.warn('emoji_picker:133', e, s);
    }

    final client = _client;
    if (client != null && client.isLogged()) {
      _pendingRemote.add(trimmed);
      _syncDebounce?.cancel();
      _syncDebounce = Timer(const Duration(milliseconds: 1200), () {
        unawaited(_flushRemote(client));
      });
    }
  }

  Future<void> _flushRemote(Client client) async {
    if (_pendingRemote.isEmpty || !client.isLogged()) return;
    final batch = List<String>.from(_pendingRemote);
    _pendingRemote.clear();
    try {
      final counts = Map<String, int>.from(client.recentEmojis);
      for (final emoji in batch) {
        counts[emoji] = (counts[emoji] ?? 0) + 1;
      }
      await client.setRecentEmojiData(counts);
    } on Object catch (e, s) {
      DetErrorLog.warn('emoji_picker:155', e, s);
      // Account data sync is best effort.
    }
  }

  @visibleForTesting
  void resetForTest() {
    _syncDebounce?.cancel();
    _syncDebounce = null;
    _pendingRemote.clear();
    _client = null;
    _emojis = const [];
    _loaded = false;
  }
}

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
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 420,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: EmojiBoard(
        room: room,
        onText: onText,
        onSticker: onSticker,
        onPacksChanged: onPacksChanged,
        closeOnText: isDesktopUi(sheetContext),
        onDismiss: () => Navigator.pop(sheetContext),
      ),
    ),
  );
}

/// Deletes the selected range, or the single user-perceived grapheme cluster
/// (including multi-codepoint ZWJ emojis and flag sequences) immediately before
/// the cursor.
TextEditingValue deleteLastGraphemeAtSelection(TextEditingValue value) {
  final text = value.text;
  if (text.isEmpty) return value;
  final selection = value.selection;
  final rawStart = selection.isValid ? selection.start : text.length;
  final rawEnd = selection.isValid ? selection.end : text.length;
  final start = rawStart.clamp(0, text.length);
  final end = rawEnd.clamp(start, text.length);
  if (start != end) {
    final next = text.replaceRange(start, end, '');
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start),
    );
  }
  if (start == 0) return value;
  final prefix = text.substring(0, start);
  final suffix = text.substring(start);
  final shortened = prefix.characters.skipLast(1).toString();
  return TextEditingValue(
    text: '$shortened$suffix',
    selection: TextSelection.collapsed(offset: shortened.length),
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
    this.closeOnText = true,
    this.height = 374,
    this.onBackspace,
  });

  final Room room;
  final ValueChanged<String> onText;
  final Future<void> Function(EmoteImage sticker) onSticker;
  final ValueChanged<ImagePacks> onPacksChanged;
  final VoidCallback onDismiss;

  /// When `false` (inline mobile panel / mobile bottom sheet), tapping an emoji
  /// inserts it without closing the panel so users can tap multiple emojis in a
  /// row while watching the composer update live.
  final bool closeOnText;

  /// Fixed height of the board container. Inline mobile panels scale this with
  /// the available viewport height so both the composer and emoji grid fit even
  /// when the emoji search keyboard opens.
  final double height;

  /// Optional backspace callback shown on the bottom toolbar for inline panels
  /// where the system keyboard is hidden.
  final VoidCallback? onBackspace;

  @override
  State<EmojiBoard> createState() => _EmojiBoardState();
}

class _EmojiBoardState extends State<EmojiBoard> {
  static const _categoryIcons = {
    'smileys': Icons.emoji_emotions_outlined,
    'people': Icons.person_outline,
    'nature': Icons.park_outlined,
    'food': Icons.restaurant_outlined,
    'travel': Icons.flight_outlined,
    'activities': Icons.sports_soccer,
    'objects': Icons.lightbulb_outline,
    'symbols': Icons.tag_outlined,
    'flags': Icons.flag_outlined,
  };

  final _search = TextEditingController();
  _Tab _tab = _Tab.emoji;
  ImagePacks _packs = const ImagePacks();
  EmojiCatalog? _catalog;
  String _category = 'smileys';
  String _query = '';
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _loadPacks();
    RecentEmojis.instance.ensureLoaded();
    RecentEmojis.instance.addListener(_onRecentChanged);
    EmojiCatalog.load().then((catalog) {
      if (mounted) setState(() => _catalog = catalog);
    });
  }

  @override
  void dispose() {
    RecentEmojis.instance.removeListener(_onRecentChanged);
    _search.dispose();
    super.dispose();
  }

  void _onRecentChanged() {
    if (mounted) setState(() {});
  }

  void _pickEmoji(String emoji) {
    HapticFeedback.selectionClick();
    unawaited(RecentEmojis.instance.record(emoji));
    widget.onText(emoji);
    if (widget.closeOnText) {
      widget.onDismiss();
    }
  }

  Future<void> _loadPacks() async {
    final packs = await ImagePacks.load(widget.room.client, widget.room);
    if (!mounted) return;
    setState(() => _packs = packs);
  }

  Future<void> _addImage() async {
    if (_adding) return;
    PickedPhoto? picked;
    try {
      picked = await pickSinglePhoto();
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.uploadFailed('$error'));
      return;
    }
    if (picked == null || !mounted) return;

    final imagesOnlyMessage = context.l10n.imagesOnly;
    final importTitle = _tab == _Tab.sticker
        ? context.l10n.importSticker
        : context.l10n.importEmoji;
    final bytes = picked.bytes;
    try {
      final mime = (picked.mimeType != null && picked.mimeType!.isNotEmpty)
          ? picked.mimeType!
          : inferMimeType(picked.name);
      if (!mime.startsWith('image/')) throw Exception(imagesOnlyMessage);
      if (!mounted) return;
      final choice = await _askShortcode(bytes, picked.name, importTitle);
      if (choice == null || !mounted) return;

      setState(() => _adding = true);
      ui.Image? decoded;
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        decoded = (await codec.getNextFrame()).image;
        codec.dispose();
      } on Object catch (e, s) {
        DetErrorLog.debug('emoji_picker:357', e, s);
        // Dimensions are only metadata; the upload can proceed without them.
      }
      await ImagePacks.addImage(
        client: widget.room.client,
        room: choice.toRoom ? widget.room : null,
        bytes: bytes,
        filename: picked.name,
        mimeType: mime,
        shortcode: choice.shortcode,
        width: decoded?.width,
        height: decoded?.height,
      );
      decoded?.dispose();
      // Account data is only cached after a sync, so refresh before reading
      // the pack back for the picker.
      try {
        await SlidingSyncController.syncOnce(
          widget.room.client,
          timeout: const Duration(seconds: 10),
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('emoji_picker:378', e, s);
        // The import already succeeded; a stale picker can resync later.
      }
      final packs = await ImagePacks.load(widget.room.client, widget.room);
      if (!mounted) return;
      setState(() => _packs = packs);
      widget.onPacksChanged(packs);
      DetToast.show(context, context.l10n.packImageAdded);
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.uploadFailed('$error'));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<({String shortcode, bool toRoom})?> _askShortcode(
    Uint8List bytes,
    String filename,
    String title,
  ) async {
    final suggested = ImagePacks.sanitizeShortcode(filename);
    final controller = TextEditingController(text: suggested);
    final canRoomPack = widget.room.canChangeStateEvent(kRoomEmotesType);
    var toRoom = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(bytes, height: 120, fit: BoxFit.contain),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: dialogContext.l10n.emojiNameLabel,
                  hintText: dialogContext.l10n.emojiNameHint,
                ),
              ),
              if (canRoomPack) ...[
                const SizedBox(height: 12),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(dialogContext.l10n.packTargetPersonal),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(dialogContext.l10n.packTargetRoom),
                    ),
                  ],
                  selected: {toRoom},
                  onSelectionChanged: (v) =>
                      setDialogState(() => toRoom = v.first),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(dialogContext.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(dialogContext.l10n.importAction),
            ),
          ],
        ),
      ),
    );
    final value = controller.text.trim();
    disposeControllerLater(controller);
    if (confirmed != true || value.isEmpty) return null;
    return (shortcode: value, toRoom: toRoom);
  }

  Future<void> _manageImage(EmoteImage item, {Offset? globalPosition}) async {
    final targetRoom = item.fromUserPack
        ? null
        : (item.sourceRoomId != null
              ? widget.room.client.getRoomById(RoomId(item.sourceRoomId!))
              : widget.room);
    final canEdit =
        item.fromUserPack ||
        (targetRoom != null && targetRoom.canChangeStateEvent(kRoomEmotesType));
    if (!canEdit) return;
    final String? action;
    if (isDesktopUi(context) && globalPosition != null) {
      final palette = context.det;
      final l10n = context.l10n;
      action = await showMenu<String>(
        context: context,
        position: menuPositionAt(context, globalPosition),
        items: [
          PopupMenuItem(
            value: 'rename',
            height: 36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.edit_outlined, size: 17, color: palette.accent),
                const SizedBox(width: 10),
                Text('${l10n.renameEmoji} (:${item.shortcode}:)'),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            height: 36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.delete_outline, size: 17, color: palette.danger),
                const SizedBox(width: 10),
                Text(l10n.deleteEmoji, style: TextStyle(color: palette.danger)),
              ],
            ),
          ),
        ],
      );
    } else {
      action = await showAdaptiveSheet<String>(
        context: context,
        desktopMaxWidth: 340,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.edit_outlined, color: sheet.det.accent),
                title: Text(sheet.l10n.renameEmoji),
                subtitle: Text(':${item.shortcode}:'),
                onTap: () => Navigator.pop(sheet, 'rename'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: sheet.det.danger),
                title: Text(
                  sheet.l10n.deleteEmoji,
                  style: TextStyle(color: sheet.det.danger),
                ),
                onTap: () => Navigator.pop(sheet, 'delete'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    }
    if (!mounted || action == null) return;
    try {
      if (action == 'rename') {
        final controller = TextEditingController(text: item.shortcode);
        final next = await showDialog<String>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(dialogContext.l10n.renameEmoji),
            content: TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: dialogContext.l10n.emojiNameLabel,
                hintText: dialogContext.l10n.emojiNameHint,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(dialogContext.l10n.cancel),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, controller.text.trim()),
                child: Text(dialogContext.l10n.save),
              ),
            ],
          ),
        );
        disposeControllerLater(controller);
        if (next == null || next.isEmpty || !mounted) return;
        await ImagePacks.renameImage(
          client: widget.room.client,
          room: targetRoom,
          image: item,
          newShortcode: next,
        );
      } else if (action == 'delete') {
        await ImagePacks.removeImage(
          client: widget.room.client,
          room: targetRoom,
          image: item,
        );
      }
      try {
        await SlidingSyncController.syncOnce(
          widget.room.client,
          timeout: const Duration(seconds: 10),
        );
      } on Object catch (e, s) {
        DetErrorLog.warn('emoji_picker:582', e, s);
      }
      final packs = await ImagePacks.load(widget.room.client, widget.room);
      if (!mounted) return;
      setState(() => _packs = packs);
      widget.onPacksChanged(packs);
      DetToast.show(
        context,
        action == 'delete'
            ? context.l10n.emojiRemoved
            : context.l10n.emojiRenamed,
      );
    } catch (error) {
      if (!mounted) return;
      DetToast.show(context, context.l10n.actionFailed('$error'));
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

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
      },
      child: Focus(
        autofocus: isDesktopUi(context),
        child: SizedBox(
          height: widget.height,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: items == null
                    ? _emojiTab(context)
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
                        tooltip: _tab == _Tab.sticker
                            ? context.l10n.importSticker
                            : context.l10n.importEmoji,
                        visualDensity: VisualDensity.compact,
                        icon: _adding
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.add_photo_alternate_outlined),
                        color: context.det.accent,
                      ),
                    if (widget.onBackspace != null)
                      IconButton(
                        key: const ValueKey('emoji_board_backspace'),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          widget.onBackspace!();
                        },
                        tooltip: context.l10n.backspace,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.backspace_outlined, size: 19),
                        color: context.det.textDim,
                      ),
                    if (!widget.closeOnText)
                      IconButton(
                        key: const ValueKey('emoji_board_close'),
                        onPressed: widget.onDismiss,
                        tooltip: context.l10n.close,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          widget.onBackspace != null
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.check_rounded,
                          size: 21,
                        ),
                        color: context.det.accent,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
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

  Widget _emojiTab(BuildContext context) {
    final catalog = _catalog;
    if (catalog == null) {
      return const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final group = catalog.groups.firstWhere(
      (group) => group.id == _category,
      orElse: () => catalog.groups.first,
    );
    final searching = _query.trim().isNotEmpty;
    final visible = searching
        ? catalog.groups
              .expand((group) => group.emojis)
              .where((emoji) => emoji.matches(_query))
              .toList()
        : group.emojis;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: SizedBox(
            height: 36,
            child: TextField(
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
              style: Theme.of(context).textTheme.bodySmall,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: context.det.surfaceHigh,
                hintText: context.l10n.emojiSearchHint,
                prefixIcon: Icon(
                  Icons.search,
                  size: 18,
                  color: context.det.textDim,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        tooltip: context.l10n.clearSearch,
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                        icon: Icon(
                          Icons.close,
                          size: 16,
                          color: context.det.textDim,
                        ),
                        visualDensity: VisualDensity.compact,
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        if (!searching)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in _categoryIcons.entries)
                    _categoryButton(entry.key, entry.value),
                ],
              ),
            ),
          ),
        if (!searching &&
            widget.height >= 210 &&
            RecentEmojis.instance.emojis.isNotEmpty)
          SizedBox(
            height: 36,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: RecentEmojis.instance.emojis.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      Icons.history_rounded,
                      size: 16,
                      color: context.det.textDim,
                    ),
                  );
                }
                final glyph = RecentEmojis.instance.emojis[index - 1];
                return InkWell(
                  onTap: () => _pickEmoji(glyph),
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: Text(glyph, style: DetTheme.emojiTextStyle(21)),
                    ),
                  ),
                );
              },
            ),
          ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    context.l10n.noSearchResults,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : GridView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 46,
                    mainAxisExtent: 40,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final emoji = visible[index];
                    return Tooltip(
                      message: emoji.zhLabel.isEmpty
                          ? emoji.label
                          : emoji.zhLabel,
                      child: InkWell(
                        onTap: () => _pickEmoji(emoji.emoji),
                        borderRadius: BorderRadius.circular(10),
                        child: Center(
                          child: Text(
                            emoji.emoji,
                            style: DetTheme.emojiTextStyle(24),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _categoryButton(String id, IconData icon) {
    final selected = _category == id;
    return Tooltip(
      message: _categoryLabel(context, id),
      child: InkWell(
        onTap: () => setState(() => _category = id),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? context.det.accent.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 17,
            color: selected ? context.det.accent : context.det.textDim,
          ),
        ),
      ),
    );
  }

  String _categoryLabel(BuildContext context, String id) => switch (id) {
    'smileys' => context.l10n.emojiCategorySmileys,
    'people' => context.l10n.emojiCategoryPeople,
    'nature' => context.l10n.emojiCategoryNature,
    'food' => context.l10n.emojiCategoryFood,
    'travel' => context.l10n.emojiCategoryTravel,
    'activities' => context.l10n.emojiCategoryActivities,
    'objects' => context.l10n.emojiCategoryObjects,
    'symbols' => context.l10n.emojiCategorySymbols,
    _ => context.l10n.emojiCategoryFlags,
  };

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
          onLongPress: () => _manageImage(item),
          onSecondaryTapUp: (details) =>
              _manageImage(item, globalPosition: details.globalPosition),
          onTap: () {
            if (_tab == _Tab.sticker) {
              widget.onDismiss();
              widget.onSticker(item);
            } else {
              HapticFeedback.selectionClick();
              widget.onText(':${item.shortcode}:');
              if (widget.closeOnText) {
                widget.onDismiss();
              }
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
    final isSticker = _tab == _Tab.sticker;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSticker
                  ? Icons.sticky_note_2_outlined
                  : Icons.interests_outlined,
              color: context.det.textDim,
            ),
            const SizedBox(height: 8),
            Text(
              isSticker ? context.l10n.noStickers : context.l10n.noCustomEmoji,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _adding ? null : _addImage,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: Text(
                isSticker
                    ? context.l10n.importSticker
                    : context.l10n.importEmoji,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
