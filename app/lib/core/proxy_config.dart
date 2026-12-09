import 'settings.dart';

export 'proxy_config_stub.dart' if (dart.library.io) 'proxy_config_io.dart';

/// Parsed HTTP(S) proxy specification from user input or Windows registry.
class ProxySpec {
  const ProxySpec({
    required this.host,
    required this.port,
    this.username,
    this.password,
    this.isSocks = false,
  });

  final String host;
  final int port;
  final String? username;
  final String? password;
  final bool isSocks;

  String get hostPort {
    final bare = host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    return '$bare:$port';
  }
}

/// Outcome of a live proxy connectivity test.
class ProxyTestResult {
  const ProxyTestResult.success({required this.latencyMs, this.statusCode})
    : ok = true,
      error = null;

  const ProxyTestResult.failure(this.error)
    : ok = false,
      latencyMs = null,
      statusCode = null;

  final bool ok;
  final int? latencyMs;
  final int? statusCode;
  final String? error;
}

/// Parses a single proxy endpoint such as `127.0.0.1:7890`,
/// `http://127.0.0.1:7890`, `http://user:pass@127.0.0.1:7890`, or
/// `[::1]:7890`.
///
/// Returns `null` when [raw] is empty or malformed. When a `socks://` /
/// `socks5://` URI is given, returns a [ProxySpec] with `isSocks: true` so the
/// caller can surface a clear message instead of silently failing.
ProxySpec? parseProxyAddress(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final lower = trimmed.toLowerCase();
  final isSocks =
      lower.startsWith('socks://') ||
      lower.startsWith('socks4://') ||
      lower.startsWith('socks5://') ||
      lower.startsWith('socks5h://');

  final candidate = trimmed.contains('://') ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(candidate);
  if (uri == null || uri.host.isEmpty || !uri.hasPort || uri.port <= 0) {
    return null;
  }
  if (uri.port > 65535) return null;

  String? username;
  String? password;
  if (uri.userInfo.isNotEmpty) {
    final sep = uri.userInfo.indexOf(':');
    if (sep >= 0) {
      username = Uri.decodeComponent(uri.userInfo.substring(0, sep));
      password = Uri.decodeComponent(uri.userInfo.substring(sep + 1));
    } else {
      username = Uri.decodeComponent(uri.userInfo);
    }
  }

  return ProxySpec(
    host: uri.host,
    port: uri.port,
    username: username,
    password: password,
    isSocks: isSocks,
  );
}

/// Parses Windows `ProxyServer` strings, which may be either a single
/// `host:port` (all protocols) or semicolon-separated `scheme=host:port` pairs
/// such as `http=127.0.0.1:7890;https=127.0.0.1:7890`.
ProxySpec? parseWindowsProxyServer(String raw, {required String scheme}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (!trimmed.contains('=')) {
    return parseProxyAddress(trimmed);
  }
  final map = <String, String>{};
  for (final entry in trimmed.split(';')) {
    final idx = entry.indexOf('=');
    if (idx <= 0) continue;
    final k = entry.substring(0, idx).trim().toLowerCase();
    final v = entry.substring(idx + 1).trim();
    if (k.isNotEmpty && v.isNotEmpty) map[k] = v;
  }
  final target =
      map[scheme.toLowerCase()] ?? map['https'] ?? map['http'] ?? map['all'];
  if (target == null) return null;
  return parseProxyAddress(target);
}

/// Splits a comma- or semicolon-separated proxy bypass list into normalized
/// rules.
List<String> parseProxyBypassList(String raw) {
  return raw
      .split(RegExp(r'[,;\s]+'))
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toList();
}

/// Returns `true` when [host] matches any entry in [rules].
///
/// Supports exact matches (`localhost`, `127.0.0.1`, `::1`), wildcard suffix
/// rules (`*.internal.corp`, `.corp`), and Windows `<local>` (single-label
/// hostnames with no dots).
bool matchesProxyBypass(String host, List<String> rules) {
  final target = host.trim().toLowerCase();
  if (target.isEmpty || rules.isEmpty) return false;
  final bare = target.startsWith('[') && target.endsWith(']')
      ? target.substring(1, target.length - 1)
      : target;
  for (final rule in rules) {
    if (rule == '<local>') {
      if (!bare.contains('.') && !bare.contains(':')) return true;
      continue;
    }
    if (rule == '*' || rule == bare) return true;
    if (rule.startsWith('*.')) {
      final suffix = rule.substring(1); // includes leading '.'
      if (bare.endsWith(suffix) || bare == rule.substring(2)) return true;
    } else if (rule.startsWith('.')) {
      if (bare.endsWith(rule) || bare == rule.substring(1)) return true;
    }
  }
  return false;
}

/// Resolves the PAC proxy directive string (`DIRECT` or `PROXY host:port;
/// DIRECT`) for [uri] given the active [ProxyMode] and optional system proxy.
String resolveProxyDirective({
  required Uri uri,
  required ProxyMode mode,
  required String customAddress,
  required String customBypass,
  String? systemServer,
  String? systemBypass,
  String? envFallbackDirective,
}) {
  switch (mode) {
    case ProxyMode.direct:
      return 'DIRECT';
    case ProxyMode.custom:
      final rules = parseProxyBypassList(customBypass);
      if (matchesProxyBypass(uri.host, rules)) return 'DIRECT';
      final spec = parseProxyAddress(customAddress);
      if (spec == null || spec.isSocks) return 'DIRECT';
      return 'PROXY ${spec.hostPort}; DIRECT';
    case ProxyMode.system:
      if (systemServer != null && systemServer.trim().isNotEmpty) {
        final rules = parseProxyBypassList(systemBypass ?? '');
        if (matchesProxyBypass(uri.host, rules)) return 'DIRECT';
        final spec = parseWindowsProxyServer(
          systemServer,
          scheme: uri.scheme.isEmpty ? 'https' : uri.scheme,
        );
        if (spec != null && !spec.isSocks) {
          return 'PROXY ${spec.hostPort}; DIRECT';
        }
      }
      if (envFallbackDirective != null && envFallbackDirective.isNotEmpty) {
        return envFallbackDirective;
      }
      return 'DIRECT';
  }
}
