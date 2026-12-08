import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/accounts.dart';
import 'core/notifications.dart';
import 'core/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DetNotifications.init();
  final accounts = await AccountManager.load();
  final settings = await AppSettings.load();
  runApp(DetRoot(manager: accounts, settings: settings));
}
