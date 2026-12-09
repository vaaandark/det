import 'dart:async';

/// Result of downloading an update file locally.
class DownloadedUpdate {
  const DownloadedUpdate({
    required this.filePath,
    required this.sha256Hex,
    required this.bytes,
  });

  final String filePath;
  final String sha256Hex;
  final int bytes;
}

/// Web builds cannot download/install local binaries; callers open the release
/// page or reload the web app instead.
Future<DownloadedUpdate> downloadUpdateAsset({
  required Uri url,
  required String fileName,
  required bool isAndroid,
  void Function(int received, int total)? onProgress,
  bool Function()? isCancelled,
}) {
  throw UnsupportedError('Direct package download is unsupported on web');
}

Future<String?> fetchTextDirect(Uri url) async => null;

Future<void> deleteFileQuietly(String path) async {}
