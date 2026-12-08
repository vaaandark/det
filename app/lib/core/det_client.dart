import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:matrix/matrix.dart';

import 'database/database.dart';

/// Builds the one [Client] the app talks to.
///
/// The access token lives inside the SDK database, so `client.init()` is enough
/// to restore a session on the next launch.
abstract final class DetClient {
  static const String clientName = 'Det';
  static const String databaseName = 'det';

  static Future<Client> create() async {
    final database = await MatrixSdkDatabase.init(
      databaseName,
      database: await openDetDatabase(),
    );
    return Client(
      clientName,
      database: database,
      // Release builds keep the SDK quiet: its logs include server addresses
      // and room ids.
      logLevel: kDebugMode ? Level.info : Level.warning,
    );
  }
}
