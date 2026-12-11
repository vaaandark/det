/// Non-web stub: browser `online` / `offline` listeners are only installed on
/// web builds (Android uses native `ConnectivityManager.NetworkCallback`).
bool? currentWebOnlineStatus() => null;

void Function() listenWebOnlineStatus(void Function(bool online) onChanged) {
  return () {};
}
