import 'package:flutter/foundation.dart'
    show Brightness, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import 'error_log.dart';

/// Windows Internet Settings proxy snapshot from the Win32 registry.
class WindowsSystemProxy {
  const WindowsSystemProxy({
    required this.enabled,
    this.server = '',
    this.bypass = '',
  });

  final bool enabled;
  final String server;
  final String bypass;
}

/// Optional desktop-native helpers exposed by the Windows runner.
///
/// Safe to call on every platform — silently degrades to no-op / `null`
/// outside Windows or in headless unit tests.
abstract final class DetDesktopPlatform {
  static const MethodChannel _channel = MethodChannel(
    'top.vaaandark.det/desktop_platform',
  );

  static bool? _lastDarkTitleBar;

  static bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Reads `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`.
  static Future<WindowsSystemProxy?> readWindowsSystemProxy() async {
    if (!_isWindows) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getSystemProxy',
      );
      if (raw == null) return null;
      return WindowsSystemProxy(
        enabled: raw['enabled'] == true,
        server: (raw['server'] as String?)?.trim() ?? '',
        bypass: (raw['bypass'] as String?)?.trim() ?? '',
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('desktop_platform:45', e, s);
      return null;
    }
  }

  /// Syncs the native Windows 10/11 title bar to light or dark mode via DWM.
  static Future<void> syncWindowBrightness(Brightness brightness) async {
    if (!_isWindows) return;
    final dark = brightness == Brightness.dark;
    if (_lastDarkTitleBar == dark) return;
    _lastDarkTitleBar = dark;
    try {
      await _channel.invokeMethod<void>('setDarkTitleBar', {'dark': dark});
    } on Object catch (e, s) {
      DetErrorLog.debug('desktop_platform:58', e, s);
      // Ignore in tests or older Windows builds without immersive dark mode.
    }
  }
}
