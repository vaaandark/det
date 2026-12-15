import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart' show Client;

import '../app.dart';
import 'app_updater_stub.dart' if (dart.library.io) 'app_updater_io.dart';
import 'error_log.dart';

/// Thrown when the downloaded release artifact fails SHA-256 verification.
class UpdateChecksumMismatchException implements Exception {
  const UpdateChecksumMismatchException({
    required this.expected,
    required this.actual,
  });

  final String expected;
  final String actual;

  @override
  String toString() =>
      'UpdateChecksumMismatchException(expected=$expected, actual=$actual)';
}

/// Thrown on Android when "Install unknown apps" permission is not yet granted.
class InstallPermissionRequiredException implements Exception {
  const InstallPermissionRequiredException();
}

/// A single downloadable asset attached to a GitHub Release.
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  final String name;
  final Uri downloadUrl;
  final int size;
}

/// Parsed metadata for the latest GitHub Release of `det`.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestTag,
    required this.latestVersion,
    required this.hasUpdate,
    required this.releaseNotes,
    required this.htmlUrl,
    this.isPrerelease = false,
    this.platformAsset,
    this.checksumsAsset,
  });

  final String currentVersion;
  final String latestTag;
  final String latestVersion;
  final bool hasUpdate;
  final String releaseNotes;
  final Uri htmlUrl;
  final bool isPrerelease;
  final ReleaseAsset? platformAsset;
  final ReleaseAsset? checksumsAsset;
}

/// GitHub Releases self-updater for `det` (Android in-app APK install +
/// Windows/Linux verified self-replace & restart + Web version check).
class AppUpdater {
  AppUpdater._();

  static const String repoSlug = 'vaaandark/det';
  static final Uri latestReleaseApi = Uri.parse(
    'https://api.github.com/repos/$repoSlug/releases/latest',
  );
  static final Uri releasesPageUrl = Uri.parse(
    'https://github.com/$repoSlug/releases',
  );

  static const MethodChannel _androidChannel = MethodChannel(
    'top.vaaandark.det/app_updater',
  );

  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Prioritized release asset names for the current platform and ABI.
  static List<String> expectedAssetNames({
    bool? isWebOverride,
    TargetPlatform? platformOverride,
    List<String>? androidAbis,
  }) {
    final web = isWebOverride ?? kIsWeb;
    if (web) return const ['det-web.zip'];
    final platform = platformOverride ?? defaultTargetPlatform;
    return switch (platform) {
      TargetPlatform.android => _androidAssetCandidates(androidAbis),
      TargetPlatform.windows => const ['det-windows-x64.zip'],
      TargetPlatform.linux => const ['det-linux-x64.tar.gz'],
      _ => const <String>[],
    };
  }

  static List<String> _androidAssetCandidates(List<String>? abis) {
    final names = <String>[];
    if (abis != null) {
      for (final raw in abis) {
        final mapped = switch (raw.trim().toLowerCase()) {
          'arm64-v8a' => 'det-android-arm64.apk',
          'armeabi-v7a' => 'det-android-armeabi-v7a.apk',
          'x86_64' => 'det-android-x86_64.apk',
          _ => null,
        };
        if (mapped != null && !names.contains(mapped)) {
          names.add(mapped);
        }
      }
    }
    if (!names.contains('det-android.apk')) {
      names.add('det-android.apk');
    }
    return names;
  }

  /// Expected primary release asset name for the current platform.
  static String? expectedAssetName({
    bool? isWebOverride,
    TargetPlatform? platformOverride,
    List<String>? androidAbis,
  }) {
    final candidates = expectedAssetNames(
      isWebOverride: isWebOverride,
      platformOverride: platformOverride,
      androidAbis: androidAbis,
    );
    return candidates.isEmpty ? null : candidates.first;
  }

  static Future<List<String>> androidSupportedAbis() async {
    if (!isAndroid) return const <String>[];
    try {
      final abis = await _androidChannel.invokeListMethod<String>(
        'supportedAbis',
      );
      return abis ?? const <String>[];
    } on Object catch (e) {
      DetErrorLog.debug('AppUpdater.androidSupportedAbis', e);
      return const <String>[];
    }
  }

  /// Compares two semantic version strings (with optional leading `v` and
  /// prerelease suffix). Returns > 0 if [a] is newer than [b], < 0 if older,
  /// 0 if equal.
  static int compareVersions(String a, String b) {
    final pa = _ParsedVersion.parse(a);
    final pb = _ParsedVersion.parse(b);
    for (var i = 0; i < 3; i++) {
      final diff = pa.core[i].compareTo(pb.core[i]);
      if (diff != 0) return diff;
    }
    if (pa.prerelease == null && pb.prerelease == null) return 0;
    if (pa.prerelease == null) return 1; // Final > prerelease
    if (pb.prerelease == null) return -1;
    return pa.prerelease!.compareTo(pb.prerelease!);
  }

  /// Parses a standard `SHA256SUMS` file into `{filename: lowercaseHex}`.
  static Map<String, String> parseSha256Sums(String content) {
    final out = <String, String>{};
    final lineRe = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$');
    for (final raw in content.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final m = lineRe.firstMatch(line);
      if (m != null) {
        out[m.group(2)!.trim()] = m.group(1)!.toLowerCase();
      }
    }
    return out;
  }

  /// Parses a GitHub Release JSON payload into [AppUpdateInfo].
  ///
  /// Drafts and prereleases (GitHub `prerelease: true` or semver `-rc`/`-beta`
  /// suffix) are never offered on the stable channel unless [allowPrerelease]
  /// is enabled or [currentVersion] itself is already a prerelease build.
  static AppUpdateInfo parseReleaseJson(
    Map<String, dynamic> json, {
    String currentVersion = detVersion,
    bool allowPrerelease = false,
    bool? isWebOverride,
    TargetPlatform? platformOverride,
    List<String>? androidAbis,
  }) {
    final rawTag = json['tag_name'];
    final tag = rawTag is String ? rawTag.trim() : '';
    final cleanVersion = tag.startsWith('v') || tag.startsWith('V')
        ? tag.substring(1)
        : tag;
    final isDraft = json['draft'] == true;
    final parsedTarget = _ParsedVersion.parse(cleanVersion);
    final parsedCurrent = _ParsedVersion.parse(currentVersion);
    final isPrerelease =
        json['prerelease'] == true || parsedTarget.prerelease != null;
    final channelAllows =
        !isDraft &&
        (!isPrerelease || allowPrerelease || parsedCurrent.prerelease != null);
    final rawHtml = json['html_url'];
    final htmlRaw = rawHtml is String ? rawHtml.trim() : '';
    final htmlUrl = Uri.tryParse(htmlRaw) ?? releasesPageUrl;
    final rawNotes = json['body'];
    final notes = rawNotes is String ? rawNotes.trim() : '';

    final wantNames = expectedAssetNames(
      isWebOverride: isWebOverride,
      platformOverride: platformOverride,
      androidAbis: androidAbis,
    );
    final matchedAssets = <String, ReleaseAsset>{};
    ReleaseAsset? checksumsAsset;
    final rawAssets = json['assets'];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is! Map) continue;
        final rawName = item['name'];
        final rawUrl = item['browser_download_url'];
        final name = rawName is String ? rawName.trim() : '';
        final urlRaw = rawUrl is String ? rawUrl.trim() : '';
        final uri = Uri.tryParse(urlRaw);
        final rawSize = item['size'];
        final size = rawSize is num && rawSize.isFinite && rawSize >= 0
            ? rawSize.toInt()
            : 0;
        if (name.isEmpty || uri == null) continue;
        final asset = ReleaseAsset(name: name, downloadUrl: uri, size: size);
        if (wantNames.contains(name)) {
          matchedAssets[name] = asset;
        } else if (name == 'SHA256SUMS') {
          checksumsAsset = asset;
        }
      }
    }
    ReleaseAsset? platformAsset;
    for (final candidate in wantNames) {
      final hit = matchedAssets[candidate];
      if (hit != null) {
        platformAsset = hit;
        break;
      }
    }

    final hasUpdate =
        channelAllows &&
        cleanVersion.isNotEmpty &&
        compareVersions(cleanVersion, currentVersion) > 0;

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestTag: tag.isEmpty ? 'v$currentVersion' : tag,
      latestVersion: cleanVersion.isEmpty ? currentVersion : cleanVersion,
      hasUpdate: hasUpdate,
      releaseNotes: notes,
      htmlUrl: htmlUrl,
      isPrerelease: isPrerelease,
      platformAsset: platformAsset,
      checksumsAsset: checksumsAsset,
    );
  }

  /// Checks GitHub Releases for a newer version of `det`.
  static Future<AppUpdateInfo> checkForUpdate(
    Client client, {
    String currentVersion = detVersion,
  }) async {
    String? rawBody;
    if (!kIsWeb) {
      rawBody = await fetchTextDirect(latestReleaseApi);
    }
    if (rawBody == null) {
      final response = await client.httpClient
          .get(
            latestReleaseApi,
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('GitHub API HTTP ${response.statusCode}');
      }
      rawBody = utf8.decode(response.bodyBytes, allowMalformed: true);
    }
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected GitHub release response');
    }
    final abis = isAndroid ? await androidSupportedAbis() : null;
    return parseReleaseJson(
      decoded,
      currentVersion: currentVersion,
      androidAbis: abis,
    );
  }

  static Future<bool> canRequestPackageInstalls() async {
    if (!isAndroid) return true;
    try {
      return await _androidChannel.invokeMethod<bool>(
            'canRequestPackageInstalls',
          ) ??
          false;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<void> openInstallUnknownAppsSettings() async {
    if (!isAndroid) return;
    try {
      await _androidChannel.invokeMethod<void>(
        'openInstallUnknownAppsSettings',
      );
    } on Object catch (e) {
      DetErrorLog.debug('AppUpdater.openInstallUnknownAppsSettings', e);
    }
  }

  static Future<void> installAndroidApk(String filePath) async {
    if (!isAndroid) return;
    await _androidChannel.invokeMethod<void>('installApk', {'path': filePath});
  }

  /// Returns true on Windows/Linux when the running `det` bundle directory is
  /// writable so the app can extract, replace itself, and relaunch in one click.
  static Future<bool> canSelfUpdateDesktop() => canSelfUpdateDesktopImpl();

  /// Extracts a verified desktop archive, launches the detached OS replacer
  /// helper, and exits so the new version replaces the bundle and restarts.
  static Future<void> installDesktopUpdateAndRestart(
    String archivePath, {
    void Function()? onExtracting,
    void Function()? onRestarting,
  }) async {
    onExtracting?.call();
    final extracted = await extractDesktopUpdate(archivePath: archivePath);
    onRestarting?.call();
    await applyDesktopUpdateAndRestart(
      archivePath: archivePath,
      extracted: extracted,
    );
  }

  /// Reveals a manually downloaded update package in the system file manager.
  static Future<void> revealDownloadedFile(String filePath) =>
      revealFileInManager(filePath);

  /// Downloads [info.platformAsset], verifies it against `SHA256SUMS` when
  /// present, and returns the local file metadata.
  static Future<DownloadedUpdate> downloadAndVerify(
    AppUpdateInfo info, {
    bool useTempDir = false,
    void Function(int received, int total)? onProgress,
    void Function()? onVerifying,
    bool Function()? isCancelled,
  }) async {
    final asset = info.platformAsset;
    if (asset == null) {
      throw StateError('No downloadable package for this platform');
    }

    if (isAndroid) {
      final allowed = await canRequestPackageInstalls();
      if (!allowed) {
        throw const InstallPermissionRequiredException();
      }
    }

    final downloaded = await downloadUpdateAsset(
      url: asset.downloadUrl,
      fileName: isAndroid ? 'det-${info.latestTag}.apk' : asset.name,
      isAndroid: isAndroid,
      useTempDir: useTempDir,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );

    if (info.checksumsAsset != null) {
      onVerifying?.call();
      final sumsText = await fetchTextDirect(info.checksumsAsset!.downloadUrl);
      if (sumsText != null) {
        final sums = parseSha256Sums(sumsText);
        final expected = sums[asset.name];
        if (expected != null && expected != downloaded.sha256Hex) {
          await deleteFileQuietly(downloaded.filePath);
          throw UpdateChecksumMismatchException(
            expected: expected,
            actual: downloaded.sha256Hex,
          );
        }
      }
    }

    return downloaded;
  }

  /// Formats byte counts cleanly for progress display (e.g. `42.5 MB`).
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _ParsedVersion {
  const _ParsedVersion(this.core, this.prerelease);
  final List<int> core;
  final String? prerelease;

  static _ParsedVersion parse(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus);
    String? pre;
    final dash = s.indexOf('-');
    if (dash >= 0) {
      pre = s.substring(dash + 1);
      s = s.substring(0, dash);
    }
    final parts = s.split('.');
    final core = List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
    return _ParsedVersion(core, pre);
  }
}
