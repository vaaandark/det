import 'package:matrix/matrix.dart';

/// No-op stub on Web; background isolate recovery is native-only.
Future<T?> runWithHeadlessClient<T>(
  Future<T?> Function(Client client, bool sendPublicReceipts) task,
) async {
  return null;
}
