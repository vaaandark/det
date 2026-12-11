import 'temp_cleanup_stub.dart' if (dart.library.io) 'temp_cleanup_io.dart';

/// Asynchronously removes stale temporary files created by previous sessions
/// (interrupted media playback, photo picks, shares, voice recordings, and
/// completed updater packages) without touching recent files from the current
/// launch.
Future<int> pruneStaleTempFiles({
  Duration maxAge = const Duration(hours: 24),
}) => pruneStaleTempFilesImpl(maxAge: maxAge);
