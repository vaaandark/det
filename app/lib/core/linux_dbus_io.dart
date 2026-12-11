import 'dart:io';

/// Returns `false` on Linux when no D-Bus session bus socket is available
/// (for example in WSL2, minimal tiling WMs, or headless X11 environments).
/// Prevents `flutter_local_notifications_linux` from leaking unhandled async
/// `SocketException` errors during `init()`.
bool hasLinuxSessionDbus() {
  if (!Platform.isLinux) return true;
  final envAddr = Platform.environment['DBUS_SESSION_BUS_ADDRESS']?.trim();
  if (envAddr != null && envAddr.isNotEmpty) {
    final match = RegExp(r'unix:path=([^,]+)').firstMatch(envAddr);
    if (match != null) {
      final socketPath = match.group(1)!;
      return FileSystemEntity.typeSync(socketPath) !=
          FileSystemEntityType.notFound;
    }
    // Non-path addresses (e.g. abstract sockets or tcp) — let dbus try.
    return true;
  }
  final runtimeDir = Platform.environment['XDG_RUNTIME_DIR']?.trim();
  if (runtimeDir != null && runtimeDir.isNotEmpty) {
    return FileSystemEntity.typeSync('$runtimeDir/bus') !=
        FileSystemEntityType.notFound;
  }
  return false;
}
