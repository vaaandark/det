import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;

bool _initialized = false;

/// vodozemac's Rust bridge may only be initialized once per process, while the
/// app creates a new [Client] after logout or account switches.
Future<void> initCrypto() async {
  if (_initialized) return;
  await vod.init();
  _initialized = true;
}
