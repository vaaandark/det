import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kDebugMode, kIsWeb;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import 'crypto.dart';
import 'database/database.dart';
import 'proxy_config.dart';

/// Builds a lean Matrix `/sync` filter inspired by Sliding Sync:
/// - Lazy-loads room members in both state and timeline (`lazy_load_members`)
/// - Caps initial per-room timeline payload to 15 events (older history loads
///   on demand inside `ChatPage`)
/// - Enables MSC3773 per-thread unread notification counts
/// - Drops global presence noise and left rooms from sync payloads
Filter buildDetSyncFilter() => Filter(
  presence: EventFilter(notTypes: const ['*']),
  room: RoomFilter(
    includeLeave: false,
    state: StateFilter(lazyLoadMembers: true),
    timeline: StateFilter(
      limit: 15,
      lazyLoadMembers: true,
      unreadThreadNotifications: true,
    ),
  ),
);

/// `Client` subclass that allows [SlidingSyncController] to suppress the SDK's
/// built-in `GET /_matrix/client/v3/sync` (including the unconditional initial
/// `_sync(timeout: Duration.zero)` inside `Client.init()`) while MSC4186
/// Simplified Sliding Sync is probing or active.
class DetMatrixClient extends Client {
  DetMatrixClient(
    super.clientName, {
    required super.database,
    super.httpClient,
    super.syncFilter,
    super.shareKeysWith,
    super.enableDehydratedDevices,
    super.enableLatexMarkdown,
    super.importantStateEvents,
    super.verificationMethods,
    super.logLevel,
  });

  bool suppressStandardSync = false;

  bool _backgroundSyncEnabled = true;

  /// Whether standard SDK background `/v3/sync` looping is currently enabled.
  bool get isBackgroundSyncEnabled => _backgroundSyncEnabled;

  @override
  set backgroundSync(bool enable) {
    _backgroundSyncEnabled = enable;
    super.backgroundSync = enable;
  }

  // TODO(sdk-debt): Remove this `Client.sync()` override once `package:matrix`
  // exposes an official hook to start `Client.init()` without triggering an
  // unconditional `/_matrix/client/v3/sync` call (re-verify on matrix >= 20.x).
  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    if (suppressStandardSync) {
      // Yield once so `Client._innerSync` records `_currentSyncId`, then abort
      // so `_innerSync` drops this no-op response cleanly without network I/O,
      // database writes, prevBatch mutation, or SyncStatus.error emission.
      await Future<void>.delayed(Duration.zero);
      if (suppressStandardSync) {
        unawaited(abortSync());
        return SyncUpdate(nextBatch: prevBatch ?? '');
      }
    }
    return super.sync(
      filter: filter,
      since: since,
      fullState: fullState,
      setPresence: setPresence,
      timeout: timeout,
      useStateAfter: useStateAfter,
    );
  }
}

/// Builds the one [Client] the app talks to.
///
/// The access token lives inside the SDK database, so `client.init()` is enough
/// to restore a session on the next launch.
abstract final class DetClient {
  static const String clientName = 'Det';
  static const String databaseName = 'det';

  static String databaseNameFor(String accountId) =>
      accountId == 'default' ? databaseName : '${databaseName}_$accountId';

  static Future<DetMatrixClient> create({String accountId = 'default'}) async {
    await initCrypto();
    final dbName = databaseNameFor(accountId);
    final database = await MatrixSdkDatabase.init(
      dbName,
      database: await openDetDatabase(dbName),
    );
    return DetMatrixClient(
      clientName,
      database: database,
      httpClient: DetProxy.createHttpClient(),
      syncFilter: buildDetSyncFilter(),
      // Match Element / Cinny / FluffyChat: encrypt room keys to all
      // non-blocked devices instead of silently skipping un-cross-signed
      // (even directly SAS-verified) devices.
      shareKeysWith: ShareKeysWith.all,
      enableDehydratedDevices: true,
      enableLatexMarkdown: true,
      importantStateEvents: {
        EventTypes.RoomPowerLevels,
        EventTypes.RoomTopic,
        EventTypes.RoomPinnedEvents,
        EventTypes.RoomJoinRules,
        EventTypes.HistoryVisibility,
        EventTypes.GroupCallMember,
        'org.matrix.msc3401.call.member',
        'm.call.member',
        'org.matrix.msc3672.beacon_info',
        'im.ponies.room_emotes',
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
