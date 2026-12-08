import 'dart:async';

import 'package:flutter/widgets.dart';

/// Disposes a controller after the dialog/sheet that owns it has finished its
/// exit transition. Disposing immediately after `showDialog` returns makes the
/// still-animating TextField rebuild with a disposed controller.
void disposeControllerLater(
  TextEditingController controller, [
  Duration delay = const Duration(milliseconds: 500),
]) {
  Timer(delay, controller.dispose);
}
