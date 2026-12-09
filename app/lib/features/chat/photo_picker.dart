import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import 'photo_picker_web.dart'
    if (dart.library.io) 'photo_picker_io.dart'
    as impl;

/// Image filter shared across desktop and Web file dialogs.
const XTypeGroup kImageTypeGroup = XTypeGroup(
  label: 'Images',
  mimeTypes: ['image/*'],
  extensions: [
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'heic',
    'heif',
    'bmp',
    'avif',
  ],
);

/// Full-resolution image bytes returned by [pickPhotos].
class PickedPhoto {
  const PickedPhoto({required this.name, required this.bytes, this.mimeType});

  final String name;
  final Uint8List bytes;
  final String? mimeType;
}

/// Opens the platform's native photo/gallery picker (Android Photo Picker on
/// Android 11+/13+, image-filtered multi-file dialog on desktop and Web) and
/// returns full unmodified bytes for each selected image.
Future<List<PickedPhoto>> pickPhotos({bool allowMultiple = true}) =>
    impl.pickPhotosImpl(allowMultiple: allowMultiple);

/// Opens the native photo picker in single-selection mode (for avatars and
/// custom emoji/sticker imports).
Future<PickedPhoto?> pickSinglePhoto() async {
  final list = await pickPhotos(allowMultiple: false);
  return list.isEmpty ? null : list.first;
}
