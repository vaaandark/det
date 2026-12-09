import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import 'photo_picker.dart';

const _channel = MethodChannel('top.vaaandark.det/media_picker');

Future<List<PickedPhoto>> pickPhotosImpl({bool allowMultiple = true}) async {
  if (Platform.isAndroid) {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('pickImages', {
        'allowMultiple': allowMultiple,
      });
      if (raw == null || raw.isEmpty) return const [];
      final photos = <PickedPhoto>[];
      for (final entry in raw) {
        if (entry is! Map) continue;
        final path = entry['path'] as String?;
        final name = (entry['name'] as String?)?.trim();
        final mimeType = entry['mimeType'] as String?;
        if (path == null || path.isEmpty) continue;
        final file = File(path);
        try {
          if (!await file.exists()) continue;
          final bytes = await file.readAsBytes();
          if (bytes.isEmpty) continue;
          photos.add(
            PickedPhoto(
              name: (name != null && name.isNotEmpty) ? name : 'photo.jpg',
              bytes: bytes,
              mimeType: mimeType,
            ),
          );
        } finally {
          file.delete().catchError((_) => file);
        }
      }
      return photos;
    } on MissingPluginException {
      // Fall back to file_selector when running under headless tests.
    }
  }

  final picked = allowMultiple
      ? await openFiles(acceptedTypeGroups: const [kImageTypeGroup])
      : [
          ?await openFile(acceptedTypeGroups: const [kImageTypeGroup]),
        ];
  if (picked.isEmpty) return const [];
  final photos = <PickedPhoto>[];
  for (final file in picked) {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) continue;
    photos.add(
      PickedPhoto(name: file.name, bytes: bytes, mimeType: file.mimeType),
    );
  }
  return photos;
}
