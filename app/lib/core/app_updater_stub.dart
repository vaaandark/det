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

/// Result of extracting a desktop release archive into a temporary staging dir.
class ExtractedDesktopUpdate {
  const ExtractedDesktopUpdate({
    required this.stageDir,
    required this.payloadRoot,
  });

  final String stageDir;
  final String payloadRoot;
}

/// Web builds cannot download/install local binaries; callers open the release
/// page or reload the web app instead.
Future<DownloadedUpdate> downloadUpdateAsset({
  required Uri url,
  required String fileName,
  required bool isAndroid,
  bool useTempDir = false,
  void Function(int received, int total)? onProgress,
  bool Function()? isCancelled,
}) {
  throw UnsupportedError('Direct package download is unsupported on web');
}

Future<String?> fetchTextDirect(Uri url) async => null;

Future<void> deleteFileQuietly(String path) async {}

Future<void> deleteDirQuietly(String path) async {}

Future<bool> canSelfUpdateDesktopImpl({
  String? executablePathOverride,
  bool? isWindowsOverride,
  bool? isLinuxOverride,
}) async => false;

Future<ExtractedDesktopUpdate> extractDesktopUpdate({
  required String archivePath,
  String? stageParentDir,
}) {
  throw UnsupportedError('Desktop self-update is unsupported on web');
}

Future<void> applyDesktopUpdateAndRestart({
  required String archivePath,
  required ExtractedDesktopUpdate extracted,
  String? executablePathOverride,
  String? scriptDirOverride,
  int? targetPidOverride,
  bool relaunch = true,
  bool exitAfterLaunch = true,
}) {
  throw UnsupportedError('Desktop self-update is unsupported on web');
}

Future<void> revealFileInManager(String filePath) async {}
