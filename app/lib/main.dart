import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/accounts.dart';
import 'core/notifications.dart';
import 'core/proxy_config.dart';
import 'core/push_service.dart';
import 'core/settings.dart';
import 'core/temp_cleanup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await DetNotifications.init();
  unawaited(PushService.init());
  unawaited(pruneStaleTempFiles());
  final accounts = await AccountManager.load();
  final settings = await AppSettings.load();
  await DetProxy.apply(settings);
  runApp(DetRoot(manager: accounts, settings: settings));
}
