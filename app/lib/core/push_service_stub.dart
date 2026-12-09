import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

enum PushStatus {
  unsupported,
  noDistributor,
  disabled,
  registering,
  enabled,
  error,
}

abstract final class PushService {
  static final ValueNotifier<PushStatus> status = ValueNotifier(
    PushStatus.unsupported,
  );
  static String? endpoint;
  static String? distributor;
  static String? error;

  static bool get supported => false;

  static Future<void> init() async {}
  static void attachClient(Client? client) {}
  static Future<void> refreshDistributors() async {}
  static Future<void> enable() async {}
  static Future<void> disable() async {}
}
