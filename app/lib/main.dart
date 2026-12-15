import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/accounts.dart';
import 'core/notifications.dart';
import 'core/proxy_config.dart';
import 'core/push_service.dart';
import 'core/settings.dart';
import 'core/temp_cleanup.dart';

import 'core/error_log.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    MediaKit.ensureInitialized();
  } on Object catch (e, s) {
    DetErrorLog.warn('main:19', e, s);
    // Never let media backend init block the app from rendering its first frame.
  }
  // Overlap independent boot I/O (notifications init, account list, settings)
  // so cold startup on Android, Desktop, and Web renders its first frame sooner.
  final Future<void> notificationsFuture = kIsWeb
      ? () {
          unawaited(DetNotifications.init());
          return Future<void>.value();
        }()
      : DetNotifications.init().timeout(
          const Duration(seconds: 3),
          onTimeout: () {},
        );
  unawaited(PushService.init());
  unawaited(pruneStaleTempFiles());
  final accountsFuture = AccountManager.load();
  final settingsFuture = AppSettings.load();
  final accounts = await accountsFuture;
  final settings = await settingsFuture;
  await Future.wait<void>([notificationsFuture, DetProxy.apply(settings)]);
  runApp(DetRoot(manager: accounts, settings: settings));
}
