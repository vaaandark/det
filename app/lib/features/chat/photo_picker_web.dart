import 'package:file_selector/file_selector.dart';

import 'photo_picker.dart';

Future<List<PickedPhoto>> pickPhotosImpl() async {
  final picked = await openFiles(acceptedTypeGroups: const [kImageTypeGroup]);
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
