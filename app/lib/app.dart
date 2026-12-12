import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'core/accounts.dart';
import 'core/conversation_shortcuts.dart';
import 'core/database/database.dart';
import 'core/desktop_platform.dart';
import 'core/det_client.dart';
import 'core/network_monitor.dart';
import 'core/notifications.dart';
import 'core/secure_store.dart';
import 'core/settings.dart';
import 'core/sliding_sync.dart';
import 'l10n/app_localizations.dart';
import 'l10n/l10n.dart';
import 'features/chat/attachments.dart' show clearAttachmentCache;
import 'features/chat/url_preview.dart' show UrlPreviewService;
import 'features/login/login_page.dart';
import 'features/rooms/room_list_page.dart';
import 'features/settings/app_lock_screen.dart';
import 'ui/det_mark.dart';
import 'ui/theme.dart';

const String detVersion = '0.4.0';

/// Owns the active [Client] and swaps it when the user changes accounts.
class DetRoot extends StatefulWidget {
  const DetRoot({
    super.key,
    required this.manager,
    required this.settings,
    @visibleForTesting this.clientFactory,
  });

  final AccountManager manager;
  final AppSettings settings;
  final Future<DetMatrixClient> Function(String accountId)? clientFactory;

  @override
  State<DetRoot> createState() => _DetRootState();
}

class _DetRootState extends State<DetRoot> with WidgetsBindingObserver {
  Client? _client;
  Account? _account;
  Object? _error;
  bool _busy = true;
  StreamSubscription<LoginState>? _loginSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      DetNotifications.setAppInForeground(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      DetNotifications.setAppInForeground(false);
    }
    DetNetworkController.instance.onAppLifecycleChanged(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loginSub?.cancel();
    final client = _client;
    if (client != null) {
      unawaited(SlidingSyncController.instance.detach());
      DetNetworkController.instance.detach(client);
      client.dispose();
    }
    super.dispose();
  }

  Account? _find(String? id) {
    if (id == null) return null;
    for (final account in widget.manager.accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  Future<void> _boot() async {
    final manager = widget.manager;
    if (manager.accounts.isEmpty) {
      await _open(Account(id: 'default', userId: '', homeserver: ''));
      return;
    }
    await _open(_find(manager.activeId) ?? manager.accounts.last);
  }

  Future<void> _open(Account account) async {
    var previous = _client;
    await _loginSub?.cancel();
    _loginSub = null;
    setState(() {
      _busy = true;
      _error = null;
    });

    if (previous != null) {
      await SlidingSyncController.instance.detach();
      clearAttachmentCache();
      UrlPreviewService.clearCache();
      unawaited(DetNotifications.clearAll());
      unawaited(ConversationShortcuts.instance.clear());
    }
    // Reopening the same account would share the sqlite handle, so close it
    // first instead of opening a second client on top of it.
    if (previous != null && _account?.id == account.id) {
      DetNetworkController.instance.detach(previous);
      await previous.dispose();
      previous = null;
    }

    DetMatrixClient? created;
    try {
      created = widget.clientFactory != null
          ? await widget.clientFactory!(account.id)
          : await DetClient.create(accountId: account.id);
      final client = created;
      if (widget.settings.syncTransportMode == SyncTransportMode.auto) {
        client.suppressStandardSync = true;
        client.backgroundSync = false;
      }
      await client.init(waitForFirstSync: false);
      if (!mounted) {
        await client.dispose();
        return;
      }

      // If the SDK database lost its session (e.g. cache reset) for a known
      // account, restore from the OS keystore backup vaulted in SecureStore.
      if (!client.isLogged() &&
          account.registered &&
          account.homeserver.isNotEmpty) {
        final vaultedToken = await SecureStore.readSessionToken(account.id);
        final vaultedDeviceId = await SecureStore.readSessionDeviceId(
          account.id,
        );
        final hsUri = Uri.tryParse(account.homeserver);
        if (vaultedToken != null &&
            vaultedToken.isNotEmpty &&
            vaultedDeviceId != null &&
            vaultedDeviceId.isNotEmpty &&
            hsUri != null) {
          await client.init(
            newToken: vaultedToken,
            newUserID: UserId(account.userId),
            newHomeserver: hsUri,
            newDeviceID: DeviceId(vaultedDeviceId),
            newDeviceName: DetClient.clientName,
            waitForFirstSync: false,
          );
          if (!mounted) {
            await client.dispose();
            return;
          }
        }
      }

      if (client.isLogged()) {
        account = Account(
          id: account.id,
          userId: client.userID ?? '',
          homeserver: client.homeserver?.toString() ?? '',
        );
        widget.manager.upsert(account);
        final token = client.accessToken;
        if (token != null && token.isNotEmpty) {
          unawaited(
            SecureStore.storeSessionToken(
              account.id,
              token,
              deviceId: client.deviceID,
            ),
          );
        }
      }

      _loginSub = client.onLoginStateChanged.stream.listen((state) {
        _handleLoginState(client, state);
      });

      created = null;
      DetNetworkController.instance.attach(client);
      unawaited(
        SlidingSyncController.instance.attach(
          client,
          accountId: account.id,
          mode: widget.settings.syncTransportMode,
        ),
      );
      setState(() {
        _client = client;
        _account = account;
        _busy = false;
      });
      if (previous != null) {
        DetNetworkController.instance.detach(previous);
        await previous.dispose();
      }
    } catch (error) {
      await created?.dispose();
      if (!mounted) return;
      setState(() {
        _error = error;
        _busy = false;
      });
    }
  }

  void _handleLoginState(Client client, LoginState state) {
    if (!mounted || _client != client) return;
    if (state == LoginState.loggedIn) {
      final current = _account;
      if (current == null) return;
      final updated = Account(
        id: current.id,
        userId: client.userID ?? '',
        homeserver: client.homeserver?.toString() ?? '',
      );
      if (updated.userId != current.userId ||
          updated.homeserver != current.homeserver) {
        widget.manager.upsert(updated);
        setState(() => _account = updated);
      }
      final token = client.accessToken;
      if (token != null && token.isNotEmpty) {
        unawaited(
          SecureStore.storeSessionToken(
            updated.id,
            token,
            deviceId: client.deviceID,
          ),
        );
      }
    } else if (state == LoginState.loggedOut) {
      final current = _account;
      if (current == null || !current.registered) return;
      unawaited(SecureStore.deleteSessionToken(current.id));
      widget.manager.remove(current.id);
      _afterLogout(loggedOutId: current.id);
    }
  }

  Future<void> _afterLogout({String? loggedOutId}) async {
    clearAttachmentCache();
    UrlPreviewService.clearCache();
    unawaited(DetNotifications.clearAll());
    unawaited(ConversationShortcuts.instance.clear());
    final manager = widget.manager;
    if (manager.accounts.isEmpty) {
      await _open(Account(id: 'default', userId: '', homeserver: ''));
    } else {
      await _open(_find(manager.activeId) ?? manager.accounts.last);
    }
    if (loggedOutId != null && loggedOutId != 'default') {
      await deleteDetDatabase(DetClient.databaseNameFor(loggedOutId));
    }
  }

  void _switchAccount(Account account) {
    widget.manager.setActive(account.id);
    _open(account);
  }

  void _addAccount() {
    _open(Account(id: widget.manager.newId(), userId: '', homeserver: ''));
  }

  Future<void> _cancelAdd() async {
    final cancelled = _account;
    final fallback =
        _find(widget.manager.activeId) ??
        (widget.manager.accounts.isEmpty ? null : widget.manager.accounts.last);
    if (fallback != null) {
      await _open(fallback);
      if (cancelled != null &&
          !cancelled.registered &&
          cancelled.id != 'default') {
        await deleteDetDatabase(DetClient.databaseNameFor(cancelled.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        title: 'det',
        debugShowCheckedModeBanner: false,
        theme: DetTheme.build(
          settings.themeId,
          Brightness.light,
          platform: defaultTargetPlatform,
        ),
        darkTheme: DetTheme.build(
          settings.themeId,
          Brightness.dark,
          platform: defaultTargetPlatform,
        ),
        themeMode: settings.themeMode,
        locale: settings.locale,
        localizationsDelegates: detLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final effectiveBrightness = switch (settings.themeMode) {
            ThemeMode.light => Brightness.light,
            ThemeMode.dark => Brightness.dark,
            ThemeMode.system => media.platformBrightness,
          };
          final palette = DetTheme.palette(
            settings.themeId,
            effectiveBrightness,
          );
          final isDark = effectiveBrightness == Brightness.dark;
          final overlayStyle = SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            statusBarBrightness: effectiveBrightness,
            systemNavigationBarColor: palette.ink,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          );
          SystemChrome.setSystemUIOverlayStyle(overlayStyle);
          unawaited(
            DetDesktopPlatform.syncWindowBrightness(effectiveBrightness),
          );
          final baseScale = media.textScaler.scale(1.0);
          final effectiveScale = (baseScale * settings.fontScale).clamp(
            0.85,
            1.5,
          );
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlayStyle,
            child: AppSettingsScope(
              settings: settings,
              child: MediaQuery(
                data: media.copyWith(
                  textScaler: TextScaler.linear(effectiveScale),
                ),
                child: AppLockGate(child: child ?? const SizedBox.shrink()),
              ),
            ),
          );
        },
        home: _home(),
      ),
    );
  }

  Widget _home() {
    if (_error != null) {
      return _StartupErrorPage(error: _error!, onRetry: _boot);
    }

    final client = _client;
    if (_busy || client == null) {
      return const _SplashPage();
    }

    final account = _account;
    final canCancel =
        (account == null || !account.registered) &&
        widget.manager.accounts.isNotEmpty;
    return KeyedSubtree(
      key: ValueKey('${account?.id}-${client.hashCode}'),
      child: _AuthGate(
        client: client,
        settings: widget.settings,
        accounts: widget.manager.accounts,
        activeAccountId: account?.id,
        onSwitchAccount: _switchAccount,
        onAddAccount: _addAccount,
        onCancel: canCancel ? _cancelAdd : null,
      ),
    );
  }
}

class _AuthGate extends StatelessWidget {
  const _AuthGate({
    required this.client,
    required this.settings,
    required this.accounts,
    required this.activeAccountId,
    required this.onSwitchAccount,
    required this.onAddAccount,
    required this.onCancel,
  });

  final Client client;
  final AppSettings settings;
  final List<Account> accounts;
  final String? activeAccountId;
  final void Function(Account) onSwitchAccount;
  final VoidCallback onAddAccount;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LoginState>(
      stream: client.onLoginStateChanged.stream,
      initialData: client.onLoginStateChanged.value,
      builder: (context, snapshot) {
        final state =
            snapshot.data ??
            (client.isLogged() ? LoginState.loggedIn : LoginState.loggedOut);
        return switch (state) {
          LoginState.loggedIn => RoomListPage(
            client: client,
            settings: settings,
            accounts: accounts,
            activeAccountId: activeAccountId,
            onSwitchAccount: onSwitchAccount,
            onAddAccount: onAddAccount,
          ),
          LoginState.softLoggedOut => LoginPage(
            client: client,
            notice: context.l10n.sessionExpiredNotice,
            onCancel: onCancel,
          ),
          LoginState.loggedOut => LoginPage(client: client, onCancel: onCancel),
        };
      },
    );
  }
}

class _SplashPage extends StatelessWidget {
  const _SplashPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const DetMark(size: 58),
            const SizedBox(height: 18),
            const DetWordmark(size: 30),
            const SizedBox(height: 26),
            SizedBox(
              width: 96,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  minHeight: 2,
                  backgroundColor: context.det.line,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StartupErrorPage extends StatelessWidget {
  const _StartupErrorPage({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DetMark(size: 40, color: context.det.danger),
                const SizedBox(height: 20),
                Text(
                  context.l10n.cannotStart,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.startFailedBody,
                  style: TextStyle(color: context.det.textDim, height: 1.5),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.det.danger.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: context.det.danger.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    '$error',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.det.danger,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onRetry,
                    child: Text(context.l10n.retry),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
