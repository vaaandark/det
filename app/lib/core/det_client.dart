import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import 'crypto.dart';
import 'database/database.dart';
import 'proxy_config.dart';

/// Builds the one [Client] the app talks to.
///
/// The access token lives inside the SDK database, so `client.init()` is enough
/// to restore a session on the next launch.
abstract final class DetClient {
  static const String clientName = 'Det';
  static const String databaseName = 'det';

  static String databaseNameFor(String accountId) =>
      accountId == 'default' ? databaseName : '${databaseName}_$accountId';

  static Future<Client> create({String accountId = 'default'}) async {
    await initCrypto();
    final dbName = databaseNameFor(accountId);
    final database = await MatrixSdkDatabase.init(
      dbName,
      database: await openDetDatabase(dbName),
    );
    return Client(
      clientName,
      database: database,
      httpClient: DetProxy.createHttpClient(),
      // Match Element / Cinny / FluffyChat: encrypt room keys to all
      // non-blocked devices instead of silently skipping un-cross-signed
      // (even directly SAS-verified) devices.
      shareKeysWith: ShareKeysWith.all,
      enableLatexMarkdown: true,
      importantStateEvents: {
        EventTypes.RoomPinnedEvents,
        EventTypes.RoomJoinRules,
        EventTypes.HistoryVisibility,
        'im.vector.modular.widgets',
        'm.widget',
      },
      verificationMethods: {
        KeyVerificationMethod.emoji,
        KeyVerificationMethod.numbers,
        KeyVerificationMethod.qrShow,
        KeyVerificationMethod.reciprocate,
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          KeyVerificationMethod.qrScan,
      },
      // Release builds keep the SDK quiet: its logs include server addresses
      // and room ids.
      logLevel: kDebugMode ? Level.info : Level.warning,
    );
  }
}
