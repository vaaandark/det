import 'dart:typed_data';

import 'media_prepare_common.dart';

Future<PreparedMedia> prepareMediaBytes(
  Uint8List bytes, {
  required String name,
  required String mimeType,
}) async {
  throw UnsupportedError('Media playback is not supported on this platform.');
}

Future<PreparedMedia> prepareMedia(dynamic event) async {
  throw UnsupportedError('Media playback is not supported on this platform.');
}
