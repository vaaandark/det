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
  if (kIsWeb) {
    // On Web, notification init registers a service worker; run it in the
    // background so a blocked/stalled SW can never hold up flutter-first-frame.
    unawaited(DetNotifications.init());
  } else {
    await DetNotifications.init().timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
  }
  unawaited(PushService.init());
  unawaited(pruneStaleTempFiles());
  final accounts = await AccountManager.load();
  final settings = await AppSettings.load();
  await DetProxy.apply(settings);
  runApp(DetRoot(manager: accounts, settings: settings));
}
