import 'package:matrix/matrix.dart' show Logs;

/// Structured error logging helpers that replace silent `catch (_)` blocks
/// across `det`.
///
/// Operational failures (network, storage, crypto, sync, notifications) use
/// [DetErrorLog.warn] so they appear in `Logs()` and `DevToolsPage`. Expected
/// best-effort cleanup or unsupported-platform errors use [DetErrorLog.debug].
abstract final class DetErrorLog {
  static void warn(String context, Object error, [StackTrace? stackTrace]) {
    Logs().w('[$context] $error', error, stackTrace);
  }

  static void debug(String context, Object error, [StackTrace? stackTrace]) {
    Logs().d('[$context] $error', error, stackTrace);
  }
}
