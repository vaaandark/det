import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;

bool _initialized = false;

/// vodozemac's wasm bridge may only be initialized once per page.
Future<void> initCrypto() async {
  if (_initialized) return;
  await vod.init(wasmPath: 'pkg/');
  _initialized = true;
}
