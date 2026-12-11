import 'package:http/http.dart' as http;

import 'proxy_config.dart';
import 'settings.dart';

/// Web stub — browsers manage network proxies directly.
abstract final class DetProxy {
  static bool get isSupported => false;

  static Future<void> apply(AppSettings settings) async {}

  static http.Client createHttpClient() => http.Client();

  static void resetConnections() {}

  static Future<String?> detectSystemProxySummary() async => null;

  static Future<ProxyTestResult> testConnection(
    Uri probeUri, {
    required ProxyMode mode,
    required String address,
    required String bypass,
  }) async {
    return const ProxyTestResult.failure('Unsupported on Web');
  }
}
