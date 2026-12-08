import 'package:media_kit/media_kit.dart';

/// A media source prepared for playback plus the cleanup it needs.
class PreparedMedia {
  const PreparedMedia(this.media, this.cleanup);

  final Media media;
  final Future<void> Function() cleanup;
}
