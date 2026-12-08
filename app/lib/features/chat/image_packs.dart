import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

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
  });

  final String shortcode;
  final Uri url;
  final Client client;
  final String? body;
  final Map<String, dynamic>? info;
  final bool sticker;

  String get label => body ?? shortcode;
}

class ImagePacks {
  const ImagePacks({this.emoticons = const [], this.stickers = const []});

  final List<EmoteImage> emoticons;
  final List<EmoteImage> stickers;

  Map<String, EmoteImage> get emoticonMap => {
    for (final emote in emoticons) emote.shortcode: emote,
  };

  bool get isEmpty => emoticons.isEmpty && stickers.isEmpty;

  static Future<ImagePacks> load(Client client, Room room) async {
    final seen = <String>{};
    final emoticons = <EmoteImage>[];
    final stickers = <EmoteImage>[];

    void addPack(Map<String, Object?> content) {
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
        );
        if (!seen.add('${emote.shortcode}|${emote.url}')) return;
        if (usage.contains('emoticon') || oldStyle) emoticons.add(emote);
        if (emote.sticker) stickers.add(emote);
      });
    }

    final userPack = client.accountData[kUserEmotesType]?.content;
    if (userPack != null) addPack(userPack);

    final roomPacks = room.states[kRoomEmotesType];
    if (roomPacks != null) {
      for (final state in roomPacks.values) {
        addPack(state.content);
      }
    }

    emoticons.sort((a, b) => a.shortcode.compareTo(b.shortcode));
    stickers.sort((a, b) => a.shortcode.compareTo(b.shortcode));
    return ImagePacks(emoticons: emoticons, stickers: stickers);
  }

  /// Uploads [bytes] and stores them in the user's personal pack so the emoji
  /// or sticker is available in every room and on every device.
  static Future<EmoteImage> addImage({
    required Client client,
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
    final content = Map<String, Object?>.from(
      client.accountData[kUserEmotesType]?.content ?? const {},
    );
    final images = Map<String, Object?>.from(
      (content['images'] as Map?) ?? const {},
    );
    images[code] = {
      'url': mxc.toString(),
      'body': code,
      'info': info,
      'usage': ['emoticon', 'sticker'],
    };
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
    );
  }

  /// Sends an `m.sticker` event pointing at the pack image.
  static Future<void> sendSticker(Room room, EmoteImage sticker) {
    return room.sendEvent({
      'body': sticker.label,
      'url': sticker.url.toString(),
      'info': ?sticker.info,
    }, type: EventTypes.Sticker);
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

const kUserEmotesType = 'im.ponies.user_emotes';
const kRoomEmotesType = 'im.ponies.room_emotes';

/// Inline custom emoji (`:shortcode:`) rendered at text height.
class CustomEmojiImage extends StatelessWidget {
  const CustomEmojiImage({super.key, required this.emoji, this.size = 22});

  final EmoteImage emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final future = emoji.url.getThumbnailUri(
      emoji.client,
      width: (size * 2).round(),
      height: (size * 2).round(),
    );
    return FutureBuilder<Uri>(
      future: future,
      builder: (context, snapshot) {
        final uri = snapshot.data;
        if (uri == null) {
          return SizedBox(
            width: size,
            height: size,
            child: Center(
              child: SizedBox(
                width: size * 0.5,
                height: size * 0.5,
                child: const CircularProgressIndicator(strokeWidth: 1.5),
              ),
            ),
          );
        }
        return Image.network(
          uri.toString(),
          width: size,
          height: size,
          fit: BoxFit.contain,
          headers: {'authorization': 'Bearer ${emoji.client.accessToken}'},
          errorBuilder: (context, error, stack) => Text(
            ':${emoji.shortcode}:',
            style: TextStyle(fontSize: size * 0.7),
          ),
        );
      },
    );
  }
}
