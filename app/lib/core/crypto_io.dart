import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;

/// Native builds use the library cargokit puts next to the executable.
Future<void> initCrypto() => vod.init();
