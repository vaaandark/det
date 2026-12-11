import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'desktop_platform.dart';
import 'proxy_config.dart';
import 'settings.dart';

/// Reloadable `http.Client` that swaps its underlying [IOClient] whenever the
/// user changes proxy settings so Matrix sync, media, and login pick up the
/// new proxy immediately without restarting the app.
class _ReloadableHttpClient extends http.BaseClient {
  _ReloadableHttpClient() {
    final pair = _createInner();
    _raw = pair.$1;
    _inner = pair.$2;
    _liveClients.add(this);
  }

  static final Set<_ReloadableHttpClient> _liveClients =
      <_ReloadableHttpClient>{};

  static (HttpClient, IOClient) _createInner() {
    final raw = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 15);
    return (raw, IOClient(raw));
  }

  late HttpClient _raw;
  late IOClient _inner;
  bool _closed = false;

  static void rebuildAll() {
    for (final client in _liveClients.toList()) {
      client._rebuild();
    }
  }

  void _rebuild() {
    if (_closed) return;
    final oldRaw = _raw;
    final pair = _createInner();
    _raw = pair.$1;
    _inner = pair.$2;
    // Force-close active half-open/zombie TCP sockets immediately (IOClient.close
    // uses force: false, which leaves hung mobile sockets stuck for ~60s).
    oldRaw.close(force: true);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return _inner.send(request);
  }

  @override
  void close() {
    _closed = true;
    _liveClients.remove(this);
    _raw.close(force: true);
    super.close();
  }
}

class _DetHttpOverrides extends HttpOverrides {
  _DetHttpOverrides({
    required this.mode,
    required this.customAddress,
    required this.customBypass,
    required this.windowsProxy,
  });

  final ProxyMode mode;
  final String customAddress;
  final String customBypass;
  final WindowsSystemProxy? windowsProxy;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    _configureClient(
      client,
      mode: mode,
      customAddress: customAddress,
      customBypass: customBypass,
      windowsProxy: windowsProxy,
    );
    return client;
  }

  static void _configureClient(
    HttpClient client, {
    required ProxyMode mode,
    required String customAddress,
    required String customBypass,
    required WindowsSystemProxy? windowsProxy,
  }) {
    final systemServer = (windowsProxy != null && windowsProxy.enabled)
        ? windowsProxy.server
        : null;
    final systemBypass = (windowsProxy != null && windowsProxy.enabled)
        ? windowsProxy.bypass
        : null;

    client.findProxy = (uri) {
      final envDirective = mode == ProxyMode.system
          ? HttpClient.findProxyFromEnvironment(
              uri,
              environment: Platform.environment,
            )
          : null;
      return resolveProxyDirective(
        uri: uri,
        mode: mode,
        customAddress: customAddress,
        customBypass: customBypass,
        systemServer: systemServer,
        systemBypass: systemBypass,
        envFallbackDirective: envDirective,
      );
    };

    if (mode == ProxyMode.custom) {
      final spec = parseProxyAddress(customAddress);
      if (spec != null &&
          !spec.isSocks &&
          spec.username != null &&
          spec.username!.isNotEmpty) {
        client.addProxyCredentials(
          spec.host,
          spec.port,
          '',
          HttpClientBasicCredentials(spec.username!, spec.password ?? ''),
        );
      }
    }
  }
}

/// Manages process-wide HTTP(S) proxy routing on desktop & mobile.
abstract final class DetProxy {
  static bool get isSupported => true;

  static WindowsSystemProxy? _cachedWindowsProxy;

  /// Applies [settings] globally via [HttpOverrides.global] and rebuilds active
  /// Matrix HTTP clients so the change takes effect immediately.
  static Future<void> apply(AppSettings settings) async {
    if (settings.proxyMode == ProxyMode.system) {
      _cachedWindowsProxy = await DetDesktopPlatform.readWindowsSystemProxy();
    }
    HttpOverrides.global = _DetHttpOverrides(
      mode: settings.proxyMode,
      customAddress: settings.proxyAddress,
      customBypass: settings.proxyBypass,
      windowsProxy: _cachedWindowsProxy,
    );
    _ReloadableHttpClient.rebuildAll();
  }

  /// Creates an `http.Client` that automatically picks up live proxy updates.
  static http.Client createHttpClient() => _ReloadableHttpClient();

  /// Tears down pooled keep-alive / half-open TCP sockets across all live
  /// clients (for example after an Android WiFi ↔ 5G switch or Doze wakeup)
  /// so the next Matrix sync reconnects immediately instead of waiting on a
  /// stale 30–40s socket timeout.
  static void resetConnections() {
    _ReloadableHttpClient.rebuildAll();
  }

  /// Returns a concise human-readable summary of the active OS / environment
  /// system proxy, or `null` when none is configured.
  static Future<String?> detectSystemProxySummary() async {
    final win = await DetDesktopPlatform.readWindowsSystemProxy();
    if (win != null && win.enabled && win.server.isNotEmpty) {
      return win.server;
    }
    final env = Platform.environment;
    for (final key in const [
      'HTTPS_PROXY',
      'https_proxy',
      'HTTP_PROXY',
      'http_proxy',
      'ALL_PROXY',
      'all_proxy',
    ]) {
      final value = env[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  /// Probes [probeUri] using the candidate proxy settings without mutating
  /// [HttpOverrides.global].
  static Future<ProxyTestResult> testConnection(
    Uri probeUri, {
    required ProxyMode mode,
    required String address,
    required String bypass,
  }) async {
    final win = mode == ProxyMode.system
        ? await DetDesktopPlatform.readWindowsSystemProxy()
        : null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    _DetHttpOverrides._configureClient(
      client,
      mode: mode,
      customAddress: address,
      customBypass: bypass,
      windowsProxy: win,
    );
    final watch = Stopwatch()..start();
    try {
      final request = await client
          .headUrl(probeUri)
          .timeout(const Duration(seconds: 6));
      request.headers.set(HttpHeaders.userAgentHeader, 'det-proxy-test');
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      await response.drain<void>();
      watch.stop();
      return ProxyTestResult.success(
        latencyMs: watch.elapsedMilliseconds,
        statusCode: response.statusCode,
      );
    } catch (error) {
      watch.stop();
      var message = '$error';
      if (message.startsWith('SocketException: ')) {
        message = message.substring('SocketException: '.length);
      }
      return ProxyTestResult.failure(message);
    } finally {
      client.close(force: true);
    }
  }
}
