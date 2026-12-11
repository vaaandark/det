import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Returns the browser's current `navigator.onLine` state.
bool? currentWebOnlineStatus() => web.window.navigator.onLine;

/// Subscribes to browser `online` and `offline` window events so the web app
/// detects connectivity loss immediately and reconnects as soon as the browser
/// comes back online.
void Function() listenWebOnlineStatus(void Function(bool online) onChanged) {
  final onlineListener = ((web.Event _) => onChanged(true)).toJS;
  final offlineListener = ((web.Event _) => onChanged(false)).toJS;

  web.window.addEventListener('online', onlineListener);
  web.window.addEventListener('offline', offlineListener);

  return () {
    web.window.removeEventListener('online', onlineListener);
    web.window.removeEventListener('offline', offlineListener);
  };
}
