import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import '../../core/network_monitor.dart';

/// Matrix "image pack" support as used by Element and Cinny
/// (MSC2545: `im.ponies.user_emotes` / `im.ponies.room_emotes`).
///
/// A pack image can be used as an inline emoticon (`:shortcode:`), a sticker
/// (sent as `m.sticker`) or both. The pack format has two historical shapes:
///
/// * new: `{pack: {usage: [...]}, images: {shortcode: {url, body, info, usage}}}`
/// * old: `{emoticons: {shortcode: {url, body, info}}}`
class EmoteImage {
  const EmoteImage({
    required this.shortcode,
    required this.url,
    required this.client,
    this.body,
    this.info,
    this.sticker = false,
    this.fromUserPack = true,
    this.roomStateKey,
    this.sourceRoomId,
  });

  final String shortcode;
  final Uri url;
  final Client client;
  final String? body;
  final Map<String, dynamic>? info;
  final bool sticker;
  final bool fromUserPack;
  final String? roomStateKey;
  final String? sourceRoomId;

  String get label => body ?? shortcode;
}

class ImagePacks {
  const ImagePacks({
    this.emoticons = const [],
    this.stickers = const [],
    Map<String, EmoteImage>? precomputedEmoticonMap,
  }) : _emoticonMap = precomputedEmoticonMap;

  final List<EmoteImage> emoticons;
  final List<EmoteImage> stickers;
  final Map<String, EmoteImage>? _emoticonMap;

  Map<String, EmoteImage> get emoticonMap {
    final cached = _emoticonMap;
    if (cached != null) return cached;
    if (emoticons.isEmpty) return const <String, EmoteImage>{};
    return {for (final emote in emoticons) emote.shortcode: emote};
  }

  bool get isEmpty => emoticons.isEmpty && stickers.isEmpty;

  static Future<ImagePacks> load(Client client, Room room) async {
    final seen = <String>{};
    final emoticons = <EmoteImage>[];
    final stickers = <EmoteImage>[];

    void addPack(
      Map<String, Object?> content, {
      required bool fromUserPack,
      String? stateKey,
      String? sourceRoomId,
    }) {
      final pack = content['pack'];
      final packUsage = pack is Map
          ? _usageOf(pack['usage'], fallback: const {'emoticon', 'sticker'})
          : const {'emoticon', 'sticker'};
      final oldStyle = content['images'] == null;
      final images = (content['images'] ?? content['emoticons']) as Map?;
      if (images == null) return;

      images.forEach((key, value) {
        if (key is! String || value is! Map) return;
        final rawUrl = value['url'];
        final url = rawUrl is String ? Uri.tryParse(rawUrl) : null;
        if (url == null || url.scheme != 'mxc') return;
        final usage = _usageOf(value['usage'], fallback: packUsage);
        // Old style packs are always emoticons.
        final emote = EmoteImage(
          shortcode: key,
          url: url,
          client: client,
          body: value['body'] is String ? value['body'] as String : key,
          info: value['info'] is Map
              ? Map<String, dynamic>.from(value['info'] as Map)
              : null,
          sticker: !oldStyle && usage.contains('sticker'),
          fromUserPack: fromUserPack,
          roomStateKey: stateKey,
          sourceRoomId: sourceRoomId,
        );
        if (!seen.add('${emote.shortcode}|${emote.url}')) return;
        if (usage.contains('emoticon') || oldStyle) emoticons.add(emote);
        if (emote.sticker) stickers.add(emote);
      });
    }

    final userPack = client.accountData[kUserEmotesType]?.content;
    if (userPack != null) addPack(userPack, fromUserPack: true);

    final roomPacks = room.states[kRoomEmotesType];
    if (roomPacks != null) {
      for (final entry in roomPacks.entries) {
        addPack(
          entry.value.content,
          fromUserPack: false,
          stateKey: entry.key,
          sourceRoomId: room.id,
        );
      }
    }

    // MSC2545 global subscribed pack rooms (`im.ponies.emote_rooms`).
    final subscribedRooms =
        client.accountData[kEmoteRoomsType]?.content['rooms'];
    if (subscribedRooms is Map) {
      for (final roomEntry in subscribedRooms.entries) {
        final packRoomId = roomEntry.key;
        final packKeys = roomEntry.value;
        if (packRoomId is! String || packKeys is! Map) continue;
        final packRoom = client.getRoomById(RoomId(packRoomId));
        final packStates = packRoom?.states[kRoomEmotesType];
        if (packStates == null) continue;
        for (final stateKey in packKeys.keys) {
          if (stateKey is! String) continue;
          final stateEvent = packStates[stateKey];
          if (stateEvent == null) continue;
          addPack(
            stateEvent.content,
            fromUserPack: false,
            stateKey: stateKey,
            sourceRoomId: packRoomId,
          );
        }
      }
    }

    emoticons.sort((a, b) => a.shortcode.compareTo(b.shortcode));
    stickers.sort((a, b) => a.shortcode.compareTo(b.shortcode));
    final map = Map<String, EmoteImage>.unmodifiable({
      for (final emote in emoticons) emote.shortcode: emote,
    });
    return ImagePacks(
      emoticons: List<EmoteImage>.unmodifiable(emoticons),
      stickers: List<EmoteImage>.unmodifiable(stickers),
      precomputedEmoticonMap: map,
    );
  }

  /// Uploads [bytes] and stores them in either the user's personal pack
  /// (`room == null`) or [room]'s shared room pack (`im.ponies.room_emotes`).
  static Future<EmoteImage> addImage({
    required Client client,
    Room? room,
    required Uint8List bytes,
    required String filename,
    required String mimeType,
    String? shortcode,
    int? width,
    int? height,
  }) async {
    final code = sanitizeShortcode(shortcode ?? filename);
    final mxc = await client.uploadContent(
      bytes,
      filename: filename,
      contentType: mimeType,
    );
    final info = <String, Object?>{
      'mimetype': mimeType,
      'size': bytes.length,
      'w': ?width,
      'h': ?height,
    };
    final entry = <String, Object?>{
      'url': mxc.toString(),
      'body': code,
      'info': info,
      'usage': ['emoticon', 'sticker'],
    };

    if (room != null) {
      final existing = room.states[kRoomEmotesType]?['']?.content ?? const {};
      final content = Map<String, Object?>.from(existing);
      final images = Map<String, Object?>.from(
        content['images'] is Map ? content['images'] as Map : const {},
      );
      images[code] = entry;
      content['images'] = images;
      content['pack'] ??= {
        'display_name': room.name.isNotEmpty ? room.name : 'room',
        'usage': ['emoticon', 'sticker'],
      };
      await client.setRoomStateWithKey(room.id, kRoomEmotesType, '', content);
      return EmoteImage(
        shortcode: code,
        url: mxc,
        client: client,
        body: code,
        info: info,
        sticker: true,
        fromUserPack: false,
        roomStateKey: '',
      );
    }

    final content = Map<String, Object?>.from(
      client.accountData[kUserEmotesType]?.content ?? const {},
    );
    final images = Map<String, Object?>.from(
      (content['images'] as Map?) ?? const {},
    );
    images[code] = entry;
    content['images'] = images;
    content['pack'] ??= {
      'display_name': 'det',
      'usage': ['emoticon', 'sticker'],
    };
    await client.setAccountData(client.userID!, kUserEmotesType, content);
    return EmoteImage(
      shortcode: code,
      url: mxc,
      client: client,
      body: code,
      info: info,
      sticker: true,
      fromUserPack: true,
    );
  }

  /// Removes [image] from its personal or room pack.
  static Future<void> removeImage({
    required Client client,
    Room? room,
    required EmoteImage image,
  }) async {
    if (image.fromUserPack) {
      final content = Map<String, Object?>.from(
        client.accountData[kUserEmotesType]?.content ?? const {},
      );
      final images = Map<String, Object?>.from(
        content['images'] is Map ? content['images'] as Map : const {},
      );
      images.remove(image.shortcode);
      content['images'] = images;
      await client.setAccountData(client.userID!, kUserEmotesType, content);
      return;
    }
    if (room == null) return;
    final stateKey = image.roomStateKey ?? '';
    final existing =
        room.states[kRoomEmotesType]?[stateKey]?.content ?? const {};
    final content = Map<String, Object?>.from(existing);
    final images = Map<String, Object?>.from(
      (content['images'] as Map?) ?? const {},
    );
    images.remove(image.shortcode);
    content['images'] = images;
    await client.setRoomStateWithKey(
      room.id,
      kRoomEmotesType,
      stateKey,
      content,
    );
  }

  /// Renames [image]'s shortcode inside its personal or room pack.
  static Future<void> renameImage({
    required Client client,
    Room? room,
    required EmoteImage image,
    required String newShortcode,
  }) async {
    final code = sanitizeShortcode(newShortcode);
    if (code == image.shortcode) return;

    Map<String, Object?> mutate(Map<String, Object?> raw) {
      final content = Map<String, Object?>.from(raw);
      final images = Map<String, Object?>.from(
        content['images'] is Map ? content['images'] as Map : const {},
      );
      final existing = images.remove(image.shortcode);
      if (existing is Map) {
        final copy = Map<String, Object?>.from(existing);
        copy['body'] = code;
        images[code] = copy;
      }
      content['images'] = images;
      return content;
    }

    if (image.fromUserPack) {
      final next = mutate(
        client.accountData[kUserEmotesType]?.content ?? const {},
      );
      await client.setAccountData(client.userID!, kUserEmotesType, next);
      return;
    }
    if (room == null) return;
    final stateKey = image.roomStateKey ?? '';
    final next = mutate(
      room.states[kRoomEmotesType]?[stateKey]?.content ?? const {},
    );
    await client.setRoomStateWithKey(room.id, kRoomEmotesType, stateKey, next);
  }

  /// Sends an `m.sticker` event pointing at the pack image.
  static Future<void> sendSticker(Room room, EmoteImage sticker) {
    return MessageOutbox.instance.sendEvent(room, {
      'body': sticker.label,
      'url': sticker.url.toString(),
      'info': ?sticker.info,
    }, type: EventTypes.Sticker);
  }

  /// Saves a received `m.sticker` [event] into the current user's personal
  /// MSC2545 pack (`im.ponies.user_emotes`), avoiding duplicate URLs and
  /// re-uploading encrypted sticker attachments when no plaintext `mxc://` URL
  /// is present.
  static Future<SaveStickerResult> saveStickerToUserPack(
    Client client,
    Event event, {
    String? shortcode,
  }) async {
    final userId = client.userID;
    if (userId == null) {
      throw StateError('Matrix client is not logged in');
    }
    final rawInfo = event.content['info'];
    final infoCopy = rawInfo is Map
        ? Map<String, Object?>.from(rawInfo)
        : <String, Object?>{};
    final rawUrl = event.content['url'];
    String mxcUrl;
    if (rawUrl is String && rawUrl.startsWith('mxc://')) {
      mxcUrl = rawUrl;
    } else {
      final downloaded = await event.downloadAndDecryptAttachment();
      final rawMime = infoCopy['mimetype'];
      final mime = (rawMime is String && rawMime.isNotEmpty)
          ? rawMime
          : downloaded.mimeType;
      final uploaded = await client.uploadContent(
        downloaded.bytes,
        filename: event.body.trim().isEmpty ? 'sticker' : event.body.trim(),
        contentType: mime,
      );
      mxcUrl = uploaded.toString();
      infoCopy['mimetype'] = mime;
      infoCopy['size'] = downloaded.bytes.length;
    }

    final existingPack = client.accountData[kUserEmotesType]?.content;
    final content = Map<String, Object?>.from(existingPack ?? const {});
    final images = Map<String, Object?>.from(
      content['images'] is Map ? content['images'] as Map : const {},
    );
    for (final value in images.values) {
      if (value is Map && value['url'] == mxcUrl) {
        return SaveStickerResult.alreadyExists;
      }
    }

    final baseCode = sanitizeShortcode(
      shortcode ?? (event.body.trim().isEmpty ? 'sticker' : event.body.trim()),
    );
    var code = baseCode;
    var suffix = 2;
    while (images.containsKey(code)) {
      code = '${baseCode}_${suffix++}';
    }

    images[code] = <String, Object?>{
      'url': mxcUrl,
      'body': event.body.trim().isEmpty ? code : event.body.trim(),
      if (infoCopy.isNotEmpty) 'info': infoCopy,
      'usage': ['emoticon', 'sticker'],
    };
    content['images'] = images;
    content['pack'] ??= {
      'display_name': 'det',
      'usage': ['emoticon', 'sticker'],
    };
    await client.setAccountData(userId, kUserEmotesType, content);
    return SaveStickerResult.added;
  }

  static Set<String> _usageOf(Object? raw, {required Set<String> fallback}) {
    if (raw is! List) return fallback;
    final usage = raw.whereType<String>().toSet();
    return usage.isEmpty ? fallback : usage;
  }

  static String sanitizeShortcode(String filename) {
    final dot = filename.lastIndexOf('.');
    final base = dot > 0 ? filename.substring(0, dot) : filename;
    final cleaned = base
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9_+-]+'), '_')
        .replaceAll(RegExp('^_+|_+\$'), '');
    return cleaned.isEmpty ? 'sticker' : cleaned;
  }
}

/// Outcome of [ImagePacks.saveStickerToUserPack].
enum SaveStickerResult { added, alreadyExists }

const kUserEmotesType = 'im.ponies.user_emotes';
const kRoomEmotesType = 'im.ponies.room_emotes';
const kEmoteRoomsType = 'im.ponies.emote_rooms';

/// Inline custom emoji (`:shortcode:`) or sticker tile image with cached
/// thumbnail URI resolution, bounded decode width, and reconnect retry.
class CustomEmojiImage extends StatefulWidget {
  const CustomEmojiImage({super.key, required this.emoji, this.size = 22});

  final EmoteImage emoji;
  final double size;

  @override
  State<CustomEmojiImage> createState() => _CustomEmojiImageState();
}

class _CustomEmojiImageState extends State<CustomEmojiImage> {
  Future<Uri>? _uriFuture;
  Uri? _lastUri;
  bool _failed = false;
  int _retryAttempt = 0;

  @override
  void initState() {
    super.initState();
    _resolveUri();
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnect);
  }

  @override
  void didUpdateWidget(covariant CustomEmojiImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emoji.url != widget.emoji.url ||
        oldWidget.size != widget.size ||
        oldWidget.emoji.client != widget.emoji.client) {
      _failed = false;
      _resolveUri();
    }
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnect);
    super.dispose();
  }

  void _resolveUri() {
    final px = (widget.size * 2).round().clamp(32, 256);
    _uriFuture = widget.emoji.url.getThumbnailUri(
      widget.emoji.client,
      width: px,
      height: px,
    );
  }

  void _onReconnect() {
    if (!mounted || !_failed) return;
    final uri = _lastUri;
    if (uri != null) {
      final token = widget.emoji.client.accessToken;
      NetworkImage(
        uri.toString(),
        headers: token == null ? null : {'authorization': 'Bearer $token'},
      ).evict();
    }
    setState(() {
      _failed = false;
      _retryAttempt++;
      _resolveUri();
    });
  }

  @override
  Widget build(BuildContext context) {
    final mime = (widget.emoji.info?['mimetype'] as String?)?.toLowerCase();
    final preserveAnimation = mime == 'image/gif' || mime == 'image/webp';
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = preserveAnimation
        ? null
        : (widget.size * dpr).round().clamp(32, 256);
    final token = widget.emoji.client.accessToken;

    return FutureBuilder<Uri>(
      future: _uriFuture,
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (uri == null) {
          return SizedBox(
            width: widget.size,
            height: widget.size,
            child: Center(
              child: SizedBox(
                width: widget.size * 0.45,
                height: widget.size * 0.45,
                child: const CircularProgressIndicator(strokeWidth: 1.5),
              ),
            ),
          );
        }
        _lastUri = uri;
        return Image.network(
          uri.toString(),
          key: ValueKey('${uri.toString()}#$_retryAttempt'),
          width: widget.size,
          height: widget.size,
          cacheWidth: cacheW,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          headers: token == null ? null : {'authorization': 'Bearer $token'},
          errorBuilder: (context, error, stack) {
            _failed = true;
            return Text(
              ':${widget.emoji.shortcode}:',
              style: TextStyle(fontSize: widget.size * 0.7),
            );
          },
        );
      },
    );
  }
}
