import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

const Duration _connectTimeout = Duration(seconds: 15);
const int _maxRedirects = 6;

HttpClient _newHttpClient() => HttpClient()
  ..findProxy = HttpClient.findProxyFromEnvironment
  ..connectionTimeout = _connectTimeout
  ..userAgent = 'det-updater';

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
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Streams a release artifact to disk while computing its SHA-256 digest in a
/// single pass (constant memory even for large APKs).
Future<DownloadedUpdate> downloadUpdateAsset({
  required Uri url,
  required String fileName,
  required bool isAndroid,
  void Function(int received, int total)? onProgress,
  bool Function()? isCancelled,
}) async {
  final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  Directory targetDir;
  if (isAndroid) {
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

  // Clean stale cached APKs on Android before downloading the new release.
  if (isAndroid) {
    await for (final entity in targetDir.list()) {
      if (entity is File && entity.path.endsWith('.apk')) {
        try {
          await entity.delete();
        } catch (_) {}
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
  } catch (_) {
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
  } catch (_) {}
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}
