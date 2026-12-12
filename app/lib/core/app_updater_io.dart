import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'error_log.dart';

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

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

const Duration _connectTimeout = Duration(seconds: 15);
const int _maxRedirects = 6;

HttpClient _newHttpClient() {
  final client = HttpClient()
    ..connectionTimeout = _connectTimeout
    ..userAgent = 'det-updater';
  if (HttpOverrides.current == null) {
    client.findProxy = (uri) =>
        (uri.host == '127.0.0.1' ||
            uri.host == 'localhost' ||
            uri.host == '::1')
        ? 'DIRECT'
        : HttpClient.findProxyFromEnvironment(uri);
  }
  return client;
}

Future<HttpClientResponse> _openFollowingRedirects(
  HttpClient client,
  Uri url,
) async {
  var current = url;
  for (var hop = 0; hop <= _maxRedirects; hop++) {
    final req = await client.getUrl(current).timeout(_connectTimeout);
    req.followRedirects = false;
    final res = await req.close().timeout(_connectTimeout);
    if (res.isRedirect && hop < _maxRedirects) {
      final loc = res.headers.value(HttpHeaders.locationHeader);
      await res.drain<void>().catchError((_) {});
      if (loc == null || loc.isEmpty) {
        throw HttpException('Redirect without Location header', uri: current);
      }
      current = current.resolve(loc);
      continue;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>().catchError((_) {});
      throw HttpException('HTTP ${res.statusCode}', uri: current);
    }
    return res;
  }
  throw HttpException('Too many redirects', uri: url);
}

/// Downloads a small UTF-8 text resource (such as `SHA256SUMS`) directly.
Future<String?> fetchTextDirect(Uri url) async {
  final client = _newHttpClient();
  try {
    final res = await _openFollowingRedirects(client, url);
    final bytes = await res.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    return utf8.decode(bytes, allowMalformed: true);
  } on Object catch (e, s) {
    DetErrorLog.warn('app_updater_io:98', e, s);
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Streams a release artifact to disk while computing its SHA-256 digest in a
/// single pass (constant memory even for large packages).
Future<DownloadedUpdate> downloadUpdateAsset({
  required Uri url,
  required String fileName,
  required bool isAndroid,
  bool useTempDir = false,
  void Function(int received, int total)? onProgress,
  bool Function()? isCancelled,
}) async {
  final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  Directory targetDir;
  if (isAndroid || useTempDir) {
    final tempDir = await getTemporaryDirectory();
    targetDir = Directory(p.join(tempDir.path, 'updates'));
  } else {
    final downloads = await getDownloadsDirectory();
    targetDir =
        downloads ??
        Directory(p.join((await getTemporaryDirectory()).path, 'updates'));
  }
  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }

  // Clean stale cached packages in temp dir before downloading the new release.
  if (isAndroid || useTempDir) {
    await for (final entity in targetDir.list()) {
      if (entity is File &&
          (entity.path.endsWith('.apk') ||
              entity.path.endsWith('.zip') ||
              entity.path.endsWith('.tar.gz'))) {
        try {
          await entity.delete();
        } on Object catch (e, s) {
          DetErrorLog.debug('app_updater_io:139', e, s);
        }
      }
    }
  }

  final finalPath = p.join(targetDir.path, safeName);
  final partPath = '$finalPath.part';
  final partFile = File(partPath);
  if (await partFile.exists()) {
    await partFile.delete();
  }

  final client = _newHttpClient();
  IOSink? sink;
  try {
    final res = await _openFollowingRedirects(client, url);
    final total = res.contentLength;
    sink = partFile.openWrite();
    final digestSink = _DigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);

    var received = 0;
    await for (final chunk in res) {
      if (isCancelled?.call() == true) {
        throw const _DownloadCancelled();
      }
      sink.add(chunk);
      hashInput.add(chunk);
      received += chunk.length;
      onProgress?.call(received, total);
    }

    await sink.flush();
    await sink.close();
    sink = null;
    hashInput.close();

    final finalFile = File(finalPath);
    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    await partFile.rename(finalPath);

    return DownloadedUpdate(
      filePath: finalPath,
      sha256Hex: digestSink.value!.toString().toLowerCase(),
      bytes: received,
    );
  } on Object catch (e, s) {
    DetErrorLog.warn('app_updater_io:187', e, s);
    await sink?.close().catchError((_) {});
    if (await partFile.exists()) {
      await partFile.delete().catchError((_) => partFile);
    }
    rethrow;
  } finally {
    client.close(force: true);
  }
}

Future<void> deleteFileQuietly(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } on Object catch (e, s) {
    DetErrorLog.debug('app_updater_io:204', e, s);
  }
}

Future<void> deleteDirQuietly(String path) async {
  try {
    final dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  } on Object catch (e, s) {
    DetErrorLog.debug('app_updater_io:213', e, s);
  }
}

/// Returns true when running as a standalone Windows (`det.exe`) or Linux
/// (`det`) desktop bundle whose installation directory is writable in-place.
Future<bool> canSelfUpdateDesktopImpl({
  String? executablePathOverride,
  bool? isWindowsOverride,
  bool? isLinuxOverride,
}) async {
  final isWin = isWindowsOverride ?? Platform.isWindows;
  final isLin = isLinuxOverride ?? Platform.isLinux;
  if (!isWin && !isLin) return false;

  final exePath = executablePathOverride ?? Platform.resolvedExecutable;
  if (exePath.isEmpty) return false;
  final exeName = p.basename(exePath).toLowerCase();
  if (isWin && exeName != 'det.exe') return false;
  if (isLin && exeName != 'det') return false;

  final installDir = p.dirname(exePath);
  if (isLin) {
    // AppImage mounts, Flatpak sandboxes, and snaps are read-only bundles.
    if (installDir.startsWith('/tmp/.mount_') ||
        installDir.startsWith('/app/') ||
        installDir == '/app' ||
        installDir.startsWith('/snap/')) {
      return false;
    }
  }

  return _isDirectoryWritable(installDir);
}

Future<bool> _isDirectoryWritable(String dirPath) async {
  final dir = Directory(dirPath);
  if (!await dir.exists()) return false;
  final probe = File(
    p.join(
      dirPath,
      '.det-update-probe-$pid-${DateTime.now().microsecondsSinceEpoch}',
    ),
  );
  try {
    await probe.writeAsString('ok', flush: true);
    await probe.delete();
    return true;
  } on Object catch (e, s) {
    DetErrorLog.debug('app_updater_io:260', e, s);
    try {
      if (await probe.exists()) await probe.delete();
    } on Object catch (e, s) {
      DetErrorLog.debug('app_updater_io:263', e, s);
    }
    return false;
  }
}

/// Locates the directory containing the desktop executable inside an extracted
/// staging directory (either at root or inside a single wrapper subdirectory).
Future<String?> resolveExtractedPayloadDir(
  String stageDir, {
  required bool isWindows,
}) async {
  final expectedExe = isWindows ? 'det.exe' : 'det';
  if (await File(p.join(stageDir, expectedExe)).exists()) {
    return stageDir;
  }
  final root = Directory(stageDir);
  if (!await root.exists()) return null;
  final children = await root.list(followLinks: false).toList();
  final dirs = children.whereType<Directory>().toList();
  final files = children.whereType<File>().toList();
  if (dirs.length == 1 && files.isEmpty) {
    final nested = dirs.first.path;
    if (await File(p.join(nested, expectedExe)).exists()) {
      return nested;
    }
  }
  return null;
}

/// Extracts a verified desktop archive (`.zip` on Windows, `.tar.gz` on Linux)
/// into a fresh temporary staging directory and validates that the executable
/// is present before touching the current installation.
Future<ExtractedDesktopUpdate> extractDesktopUpdate({
  required String archivePath,
  String? stageParentDir,
}) async {
  if (!Platform.isWindows && !Platform.isLinux) {
    throw UnsupportedError(
      'Desktop self-update is only supported on Windows and Linux',
    );
  }
  final baseDir = stageParentDir ?? (await getTemporaryDirectory()).path;
  final stageDir = p.join(
    baseDir,
    'det-update-stage-${DateTime.now().microsecondsSinceEpoch}',
  );
  await Directory(stageDir).create(recursive: true);

  try {
    final ProcessResult res;
    if (Platform.isWindows) {
      res = await Process.run(
        'powershell.exe',
        const [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          r'Expand-Archive -LiteralPath $env:DET_UPDATE_ARCHIVE -DestinationPath $env:DET_UPDATE_STAGE -Force',
        ],
        environment: {
          'DET_UPDATE_ARCHIVE': archivePath,
          'DET_UPDATE_STAGE': stageDir,
        },
      );
    } else {
      res = await Process.run('tar', ['-xzf', archivePath, '-C', stageDir]);
    }
    if (res.exitCode != 0) {
      final err = '${res.stderr}'.trim();
      throw ProcessException(
        Platform.isWindows ? 'powershell.exe' : 'tar',
        const [],
        err.isEmpty ? 'Extraction failed (exit ${res.exitCode})' : err,
        res.exitCode,
      );
    }

    final payloadRoot = await resolveExtractedPayloadDir(
      stageDir,
      isWindows: Platform.isWindows,
    );
    if (payloadRoot == null) {
      throw const FormatException(
        'Update archive is missing the det executable',
      );
    }
    return ExtractedDesktopUpdate(stageDir: stageDir, payloadRoot: payloadRoot);
  } on Object catch (e, s) {
    DetErrorLog.warn('app_updater_io:352', e, s);
    await deleteDirQuietly(stageDir);
    rethrow;
  }
}

/// Single-quotes a literal string for PowerShell (zero variable expansion).
String quotePowerShellLiteral(String value) =>
    "'${value.replaceAll("'", "''")}'";

/// Single-quotes a literal string for POSIX `/bin/sh` (zero expansion).
String quotePosixShellLiteral(String value) =>
    "'${value.replaceAll("'", "'\\''")}'";

/// Generates the detached PowerShell helper script that waits for `det.exe`
/// to exit, overlays the extracted release files onto [installDir] without
/// deleting unrelated user files, cleans up temporary staging files, and
/// relaunches [exePath].
String buildWindowsUpdaterScript({
  required int targetPid,
  required String stageRoot,
  required String stageDir,
  required String installDir,
  required String exePath,
  required String archivePath,
  bool relaunch = true,
}) {
  final qStageRoot = quotePowerShellLiteral(stageRoot);
  final qStageDir = quotePowerShellLiteral(stageDir);
  final qInstallDir = quotePowerShellLiteral(installDir);
  final qExePath = quotePowerShellLiteral(exePath);
  final qArchivePath = quotePowerShellLiteral(archivePath);

  final relaunchBlock = relaunch
      ? '''
Start-Process -FilePath \$exePath -WorkingDirectory \$installDir
'''
      : '';

  return '''
\$ErrorActionPreference = 'SilentlyContinue'
\$targetPid = $targetPid
\$stageRoot = $qStageRoot
\$stageDir = $qStageDir
\$installDir = $qInstallDir
\$exePath = $qExePath
\$archivePath = $qArchivePath

# Wait for the running det.exe process (and any instance from this install path)
# to exit so DLL/EXE handles are released.
for (\$i = 0; \$i -lt 150; \$i++) {
  \$alive = Get-Process -Id \$targetPid -ErrorAction SilentlyContinue
  if (-not \$alive) {
    \$samePath = Get-Process -Name 'det' -ErrorAction SilentlyContinue | Where-Object { \$_.Path -eq \$exePath }
    if (-not \$samePath) {
      break
    }
  }
  Start-Sleep -Milliseconds 200
}
Start-Sleep -Milliseconds 300

# Overlay updated bundle files without purging unrelated files in installDir.
\$copied = \$false
for (\$attempt = 0; \$attempt -lt 8; \$attempt++) {
  & robocopy.exe \$stageRoot \$installDir /E /IS /IT /R:4 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
  if (\$LASTEXITCODE -lt 8) {
    \$copied = \$true
    break
  }
  Start-Sleep -Milliseconds 400
}

if (\$copied) {
  Remove-Item -LiteralPath \$stageDir -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath \$archivePath -Force -ErrorAction SilentlyContinue
}
$relaunchBlock
Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';
}

/// Generates the detached POSIX shell helper script that waits for `det` to
/// exit, copies the extracted release files into [installDir], restores the
/// executable bit, cleans up staging files, and relaunches [exePath].
String buildLinuxUpdaterScript({
  required int targetPid,
  required String stageRoot,
  required String stageDir,
  required String installDir,
  required String exePath,
  required String archivePath,
  bool relaunch = true,
}) {
  final qStageRoot = quotePosixShellLiteral(stageRoot);
  final qStageDir = quotePosixShellLiteral(stageDir);
  final qInstallDir = quotePosixShellLiteral(installDir);
  final qExePath = quotePosixShellLiteral(exePath);
  final qArchivePath = quotePosixShellLiteral(archivePath);

  final relaunchBlock = relaunch
      ? '''
cd "\$INSTALL_DIR" || true
nohup "\$EXE_PATH" >/dev/null 2>&1 &
'''
      : '';

  return '''#!/bin/sh
TARGET_PID=$targetPid
STAGE_ROOT=$qStageRoot
STAGE_DIR=$qStageDir
INSTALL_DIR=$qInstallDir
EXE_PATH=$qExePath
ARCHIVE_PATH=$qArchivePath

i=0
while [ "\$i" -lt 100 ]; do
  if ! kill -0 "\$TARGET_PID" 2>/dev/null; then
    break
  fi
  sleep 0.2
  i=\$((i + 1))
done
sleep 0.2

if cp -af "\$STAGE_ROOT"/. "\$INSTALL_DIR"/; then
  chmod +x "\$EXE_PATH" 2>/dev/null || true
  rm -rf "\$STAGE_DIR" "\$ARCHIVE_PATH" 2>/dev/null || true
fi
$relaunchBlock
rm -f "\$0" 2>/dev/null || true
''';
}

/// Spawns the detached OS helper to replace the current desktop installation
/// with [extracted], then terminates this process so replacement can finish
/// and relaunch the updated binary.
Future<void> applyDesktopUpdateAndRestart({
  required String archivePath,
  required ExtractedDesktopUpdate extracted,
  String? executablePathOverride,
  String? scriptDirOverride,
  int? targetPidOverride,
  bool relaunch = true,
  bool exitAfterLaunch = true,
}) async {
  final exePath = executablePathOverride ?? Platform.resolvedExecutable;
  final installDir = p.dirname(exePath);
  final scriptDir = scriptDirOverride ?? (await getTemporaryDirectory()).path;
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final waitPid = targetPidOverride ?? pid;

  if (Platform.isWindows) {
    final scriptPath = p.join(scriptDir, 'det-apply-update-$stamp.ps1');
    final script = buildWindowsUpdaterScript(
      targetPid: waitPid,
      stageRoot: extracted.payloadRoot,
      stageDir: extracted.stageDir,
      installDir: installDir,
      exePath: exePath,
      archivePath: archivePath,
      relaunch: relaunch,
    );
    // Write UTF-8 with BOM so Windows PowerShell 5.1 decodes CJK paths cleanly.
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(script)];
    await File(scriptPath).writeAsBytes(bytes, flush: true);
    // Launch via cmd.exe's `start "" /b` rather than invoking powershell.exe
    // directly with ProcessStartMode.detached: Dart's DETACHED_PROCESS passes
    // INVALID_HANDLE_VALUE stdio handles, which causes Windows PowerShell 5.1
    // to exit before running a single line of the script.
    await Process.start('cmd.exe', [
      '/d',
      '/c',
      'start',
      '""',
      '/b',
      'powershell.exe',
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      scriptPath,
    ], mode: ProcessStartMode.detached);
  } else if (Platform.isLinux) {
    final scriptPath = p.join(scriptDir, 'det-apply-update-$stamp.sh');
    final script = buildLinuxUpdaterScript(
      targetPid: waitPid,
      stageRoot: extracted.payloadRoot,
      stageDir: extracted.stageDir,
      installDir: installDir,
      exePath: exePath,
      archivePath: archivePath,
      relaunch: relaunch,
    );
    await File(scriptPath).writeAsString(script, flush: true);
    await Process.start('/bin/sh', [
      scriptPath,
    ], mode: ProcessStartMode.detached);
  } else {
    throw UnsupportedError('Unsupported desktop platform for self-update');
  }

  if (exitAfterLaunch) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    exit(0);
  }
}

/// Opens the system file manager highlighting [filePath] (Windows) or its
/// parent directory (Linux/macOS).
Future<void> revealFileInManager(String filePath) async {
  try {
    if (Platform.isWindows) {
      final winPath = filePath.replaceAll('/', r'\');
      await Process.start('explorer.exe', [
        '/select,$winPath',
      ], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', [
        p.dirname(filePath),
      ], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start('open', [
        '-R',
        filePath,
      ], mode: ProcessStartMode.detached);
    }
  } on Object catch (e, s) {
    DetErrorLog.warn('app_updater_io:582', e, s);
  }
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}
