import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:matrix/matrix.dart';

import 'accounts.dart';
import 'det_client.dart';
import 'proxy_config.dart';
import 'settings.dart';

import 'error_log.dart';

Future<void> _headlessChain = Future<void>.value();

/// Opens a short-lived, serialized headless Matrix [Client] for the active
/// account so cold-start UnifiedPush deliveries and background notification
/// actions (Mark as Read / Inline Reply) can decrypt E2EE rooms and talk to
/// the homeserver even when the main UI isolate is not running.
Future<T?> runWithHeadlessClient<T>(
  Future<T?> Function(Client client, bool sendPublicReceipts) task,
) {
  final completer = Completer<T?>();
  _headlessChain = _headlessChain
      .then((_) async {
        Client? client;
        try {
          WidgetsFlutterBinding.ensureInitialized();
          final manager = await AccountManager.load();
          if (manager.accounts.isEmpty) {
            completer.complete(null);
            return;
          }
          Account? active;
          for (final account in manager.accounts) {
            if (account.id == manager.activeId) {
              active = account;
              break;
            }
          }
          active ??= manager.accounts.last;
          if (!active.registered) {
            completer.complete(null);
            return;
          }
          final settings = await AppSettings.load();
          await DetProxy.apply(settings);
          client = await DetClient.create(accountId: active.id);
          await client.init(
            waitForFirstSync: false,
            waitUntilLoadCompletedLoaded: true,
          );
          client.backgroundSync = false;
          if (!client.isLogged()) {
            completer.complete(null);
            return;
          }
          final result = await task(client, settings.sendPublicReceipts);
          completer.complete(result);
        } on Object catch (e, s) {
          DetErrorLog.warn('background_client_io:57', e, s);
          if (!completer.isCompleted) completer.complete(null);
        } finally {
          try {
            await client?.dispose();
          } on Object catch (e, s) {
            DetErrorLog.debug('background_client_io:62', e, s);
          }
        }
      })
      .catchError((_) {
        if (!completer.isCompleted) completer.complete(null);
      });
  return completer.future;
}
