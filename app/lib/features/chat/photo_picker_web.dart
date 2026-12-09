import 'package:file_selector/file_selector.dart';

import 'photo_picker.dart';

Future<List<PickedPhoto>> pickPhotosImpl({bool allowMultiple = true}) async {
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
