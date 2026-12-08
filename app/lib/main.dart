import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/det_client.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final client = await DetClient.create();
  runApp(DetApp(client: client));
}
