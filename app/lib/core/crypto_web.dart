import 'package:vodozemac/vodozemac.dart' as vod;

/// Web builds load the wasm module from `web/pkg/`.
Future<void> initCrypto() => vod.init(wasmPath: 'pkg/');
