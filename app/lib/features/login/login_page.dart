import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/proxy_config.dart';
import '../../core/settings.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/det_mark.dart';
import '../../ui/theme.dart';
import '../settings/proxy_dialog.dart';
import 'oidc_login.dart';
import 'sso_providers.dart';
import 'sso_session.dart';

/// Extracts the homeserver domain from a full Matrix ID (`@alice:example.org`
/// -> `example.org`), or returns `null` if [input] is a bare localpart.
String? extractHomeserverFromUserId(String input) {
  final trimmed = input.trim();
  if (!trimmed.startsWith('@')) return null;
  final colon = trimmed.indexOf(':');
  if (colon <= 1 || colon >= trimmed.length - 1) return null;
  final host = trimmed.substring(colon + 1).trim();
  if (host.isEmpty || host.contains(RegExp(r'\s'))) return null;
  return host;
}

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.client,
    this.notice,
    this.onCancel,
  });

  final Client client;
  final String? notice;
  final VoidCallback? onCancel;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _token = TextEditingController();

  bool _register = false;
  bool _busy = false;
  bool _ssoWaiting = false;
  bool _ssoCancelled = false;
  SsoSession? _ssoSession;
  bool _obscure = true;
  String? _error;
  String? _discovered;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _completeWebSsoIfPresent();
      });
    }
  }

  Future<void> _completeWebSsoIfPresent() async {
    final oidcCallback = consumeWebOidcCallback();
    if (oidcCallback != null && mounted) {
      await _completeWebOidc(oidcCallback);
      return;
    }
    final callback = consumeWebSsoCallback();
    if (callback == null || !mounted) return;
    _server.text = callback.homeserver;
    setState(() {
      _busy = true;
      _error = null;
    });
    final l10n = context.l10n;
    try {
      await widget.client.checkHomeserver(
        _parseHomeserver(callback.homeserver),
      );
      await widget.client.login(
        LoginType.mLoginToken,
        token: callback.token,
        initialDeviceDisplayName: 'Det · ${_platformLabel()}',
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is MatrixException
            ? error.errorMessage
            : _describe(l10n, error),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _completeWebOidc(
    ({Map<String, Object?> pendingState, Uri callbackUri}) callback,
  ) async {
    final decoded = decodePendingWebOidc(callback.pendingState);
    if (decoded == null || !mounted) return;
    _server.text = decoded.homeserver;
    setState(() {
      _busy = true;
      _error = null;
    });
    final l10n = context.l10n;
    try {
      final params = parseOidcCallbackParams(callback.callbackUri);
      if (params.error != null && params.error!.isNotEmpty) {
        throw Exception(params.errorDescription ?? params.error!);
      }
      if (!params.isSuccess) {
        throw Exception(l10n.ssoNoToken);
      }
      await widget.client.checkHomeserver(_parseHomeserver(decoded.homeserver));
      await widget.client.oidcLogin(
        session: decoded.session,
        code: params.code!,
        state: params.state!,
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is OidcException
            ? (error.errorDescription ?? error.error)
            : (error is MatrixException
                  ? error.errorMessage
                  : _describe(l10n, error)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runOidcLogin(
    GetAuthMetadataResponse metadata,
    AppLocalizations l10n,
  ) async {
    final homeserver = widget.client.homeserver!.toString();
    if (kIsWeb) {
      final redirectUri = currentWebSsoReturnUrl();
      final clientData = await ensureDetOidcClient(
        client: widget.client,
        metadata: metadata,
        redirectUri: redirectUri,
        isWeb: true,
      );
      final oidcSession = await widget.client.initOidcLoginSession(
        oidcClientData: clientData,
        redirectUri: redirectUri,
      );
      startWebOidcRedirect(
        oidcSession.authenticationUri,
        pendingState: encodePendingWebOidc(
          homeserver: homeserver,
          session: oidcSession,
        ),
      );
      return;
    }

    SsoSession? session;
    try {
      session = await startSsoSession();
      _ssoSession = session;
      final clientData = await ensureDetOidcClient(
        client: widget.client,
        metadata: metadata,
        redirectUri: session.redirectUri,
        isWeb: false,
      );
      final oidcSession = await widget.client.initOidcLoginSession(
        oidcClientData: clientData,
        redirectUri: session.redirectUri,
      );
      final launched = await launchUrl(
        oidcSession.authenticationUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception(l10n.ssoOpenBrowserFailed);
      if (!mounted) return;
      setState(() {
        _ssoWaiting = true;
        _discovered = widget.client.homeserver?.host;
      });
      final callbackUri = await session.waitForOidcUri();
      final params = parseOidcCallbackParams(callbackUri);
      if (params.error != null && params.error!.isNotEmpty) {
        throw Exception(params.errorDescription ?? params.error!);
      }
      if (!params.isSuccess) {
        throw Exception(l10n.ssoNoToken);
      }
      await widget.client.oidcLogin(
        session: oidcSession,
        code: params.code!,
        state: params.state!,
      );
    } finally {
      await session?.cancel();
      _ssoSession = null;
    }
  }

  Future<SsoIdentityProvider?> _chooseIdp(List<SsoIdentityProvider> providers) {
    return showAdaptiveSheet<SsoIdentityProvider>(
      context: context,
      desktopMaxWidth: 380,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                isDesktopUi(sheet) ? 16 : 0,
                18,
                10,
              ),
              child: Text(
                sheet.l10n.chooseIdentityProvider,
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            Divider(height: 1, color: sheet.det.line),
            for (final idp in providers)
              ListTile(
                leading: Icon(Icons.login_outlined, color: sheet.det.accent),
                title: Text(sheet.l10n.continueWithProvider(idp.name)),
                onTap: () => Navigator.pop(sheet, idp),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_ssoSession?.cancel());
    _ssoSession = null;
    _server.dispose();
    _user.dispose();
    _password.dispose();
    _confirm.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _ssoLogin() async {
    if (_busy) return;
    final l10n = context.l10n;
    final server = _server.text.trim();
    if (server.isEmpty) {
      setState(() => _error = context.l10n.fillHomeserver);
      return;
    }
    setState(() {
      _busy = true;
      _ssoCancelled = false;
      _error = null;
      _discovered = null;
    });
    SsoSession? session;
    try {
      await widget.client.checkHomeserver(_parseHomeserver(server));

      // Prefer native Matrix OIDC / MAS (MSC2964 + MSC2966) when advertised by
      // the homeserver; fall back cleanly to legacy m.login.sso otherwise.
      final oidcMeta = await discoverOidcMetadata(widget.client);
      if (oidcMeta != null) {
        await _runOidcLogin(oidcMeta, l10n);
        return;
      }

      final flows = await widget.client.getLoginFlows() ?? const <LoginFlow>[];
      final hasSso = flows.any((flow) => flow.type == 'm.login.sso');
      if (!hasSso) throw Exception(l10n.ssoUnavailable);

      final providers = parseSsoIdentityProviders(flows);
      SsoIdentityProvider? chosenIdp;
      if (providers.length > 1) {
        if (!mounted) return;
        chosenIdp = await _chooseIdp(providers);
        if (chosenIdp == null) return;
      } else if (providers.length == 1) {
        chosenIdp = providers.first;
      }

      final homeserver = widget.client.homeserver!;
      final redirectPath = chosenIdp == null
          ? '/_matrix/client/v3/login/sso/redirect'
          : '/_matrix/client/v3/login/sso/redirect/${Uri.encodeComponent(chosenIdp.id)}';

      if (kIsWeb) {
        final redirect = homeserver
            .resolve(redirectPath)
            .replace(
              queryParameters: {
                'redirectUrl': currentWebSsoReturnUrl().toString(),
              },
            );
        startWebSsoRedirect(redirect, homeserver.toString());
        return;
      }

      session = await startSsoSession();
      _ssoSession = session;
      final redirect = homeserver
          .resolve(redirectPath)
          .replace(
            queryParameters: {'redirectUrl': session.redirectUri.toString()},
          );
      final launched = await launchUrl(
        redirect,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception(l10n.ssoOpenBrowserFailed);
      if (!mounted) return;
      setState(() {
        _ssoWaiting = true;
        _discovered = widget.client.homeserver?.host;
      });
      final token = await session.waitForToken();
      if (token == null || token.isEmpty) {
        throw Exception(l10n.ssoNoToken);
      }
      await widget.client.login(
        LoginType.mLoginToken,
        token: token,
        initialDeviceDisplayName: 'Det · ${_platformLabel()}',
      );
    } catch (error) {
      if (!_ssoCancelled && mounted) {
        setState(
          () => _error = error is OidcException
              ? (error.errorDescription ?? error.error)
              : (error is MatrixException
                    ? error.errorMessage
                    : _describe(l10n, error)),
        );
      }
    } finally {
      await session?.cancel();
      _ssoSession = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _ssoWaiting = false;
        });
      }
    }
  }

  void _cancelSso() {
    _ssoCancelled = true;
    _ssoSession?.cancel();
  }

  Future<void> _submit() async {
    if (_busy) return;

    final user = _user.text.trim();
    var server = _server.text.trim();
    if (server.isEmpty) {
      final derived = extractHomeserverFromUserId(user);
      if (derived != null) {
        server = derived;
        _server.text = derived;
      }
    }
    final password = _password.text;

    if (server.isEmpty) {
      setState(() => _error = context.l10n.fillHomeserver);
      return;
    }
    if (user.isEmpty || password.isEmpty) {
      setState(() => _error = context.l10n.fillCredentials);
      return;
    }
    if (_register && _confirm.text != password) {
      setState(() => _error = context.l10n.passwordMismatch);
      return;
    }

    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
      _discovered = null;
    });

    try {
      await widget.client.checkHomeserver(_parseHomeserver(server));
      if (!mounted) return;
      setState(() => _discovered = widget.client.homeserver?.host);

      if (_register) {
        await _registerAccount(user, password);
      } else {
        try {
          await widget.client.login(
            LoginType.mLoginPassword,
            identifier: AuthenticationUserIdentifier(user: user),
            password: password,
            initialDeviceDisplayName: 'Det · ${_platformLabel()}',
          );
        } on MatrixException {
          // Homeservers running MAS / native OIDC disable `m.login.password`.
          // Automatically hand off to OIDC when password flow is absent.
          final flows =
              await widget.client.getLoginFlows() ?? const <LoginFlow>[];
          final hasPassword = flows.any((f) => f.type == 'm.login.password');
          if (!hasPassword) {
            final oidcMeta = await discoverOidcMetadata(widget.client);
            if (oidcMeta != null && mounted) {
              await _runOidcLogin(oidcMeta, l10n);
              return;
            }
          }
          rethrow;
        }
      }
      if (!mounted) return;
      TextInput.finishAutofillContext();
      _password.clear();
      _confirm.clear();
      // The auth gate rebuilds on the login state change; nothing else to do.
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = _register
            ? _describeRegistration(context.l10n, error)
            : _describe(context.l10n, error),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _registerAccount(String user, String password) async {
    final deviceName = 'Det · ${_platformLabel()}';
    final tokenRequiredMessage = context.l10n.registrationTokenRequired;
    try {
      // A server without UIA completes registration immediately. Servers with
      // a registration-token stage reply 401 with a session and flows.
      await widget.client.register(
        username: user,
        password: password,
        initialDeviceDisplayName: deviceName,
      );
      return;
    } on MatrixException catch (error) {
      final session = error.session;
      final flows = error.raw['flows'];
      final needsToken =
          flows is List &&
          flows.any(
            (flow) =>
                flow is Map &&
                (flow['stages'] as List?)?.contains(
                      'm.login.registration_token',
                    ) ==
                    true,
          );
      if (!error.requireAdditionalAuthentication ||
          session == null ||
          !needsToken) {
        rethrow;
      }
      final token = _token.text.trim();
      if (token.isEmpty) {
        throw MatrixException.fromJson({
          'errcode': 'M_FORBIDDEN',
          'error': tokenRequiredMessage,
        });
      }
      await widget.client.register(
        username: user,
        password: password,
        initialDeviceDisplayName: deviceName,
        auth: AuthenticationData(
          type: 'm.login.registration_token',
          session: session,
          additionalFields: {'token': token},
        ),
      );
    }
  }

  String _describeRegistration(AppLocalizations l10n, Object error) {
    if (error is MatrixException) return error.errorMessage;
    return _describe(l10n, error);
  }

  Uri _parseHomeserver(String input) {
    final text = input.trim();
    if (text.contains('://')) return Uri.parse(text);
    return Uri.https(text, '');
  }

  String _platformLabel() {
    if (kIsWeb) return 'Web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.linux => 'Linux',
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.fuchsia => 'Fuchsia',
    };
  }

  String _describe(AppLocalizations l10n, Object error) {
    if (error is BadServerLoginTypesException) {
      return l10n.errPasswordLoginUnsupported;
    }
    if (error is MatrixException) {
      return switch (error.errcode) {
        'M_FORBIDDEN' => l10n.errInvalidCredentials,
        'M_USER_DEACTIVATED' => l10n.errAccountDeactivated,
        'M_UNKNOWN_TOKEN' => l10n.errSessionExpired,
        _ => error.errorMessage,
      };
    }
    var text = '$error';
    if (text.startsWith('Exception: ')) {
      text = text.substring('Exception: '.length);
    }
    if (text.contains('SocketException') ||
        text.contains('ClientException') ||
        text.contains('Failed host lookup')) {
      return l10n.errNetwork;
    }
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final wide = MediaQuery.sizeOf(context).width >= 600;

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const DetMark(size: 42),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const DetWordmark(size: 26),
                Text(
                  context.l10n.matrixClient,
                  style: textTheme.labelSmall?.copyWith(letterSpacing: 1.1),
                ),
              ],
            ),
            const Spacer(),
            if (DetProxy.isSupported &&
                AppSettingsScope.maybeOf(context) != null)
              IconButton(
                onPressed: () {
                  final settings = AppSettingsScope.maybeOf(context);
                  if (settings == null) return;
                  final serverText = _server.text.trim();
                  final probe = serverText.isNotEmpty
                      ? _parseHomeserver(serverText)
                      : null;
                  showProxySettingsDialog(
                    context: context,
                    settings: settings,
                    probeUri: probe,
                  );
                },
                tooltip: context.l10n.proxySettings,
                icon: const Icon(Icons.lan_outlined, size: 19),
                color: palette.textDim,
              ),
            if (widget.onCancel != null)
              TextButton(
                onPressed: widget.onCancel,
                child: Text(context.l10n.back),
              ),
          ],
        ),
        const SizedBox(height: 30),
        Text(
          _register ? context.l10n.register : context.l10n.login,
          style: textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(
          _register
              ? context.l10n.registerSubtitle
              : context.l10n.loginSubtitle,
          style: textTheme.bodySmall,
        ),
        if (widget.notice != null) ...[
          const SizedBox(height: 16),
          _Notice(message: widget.notice!),
        ],
        const SizedBox(height: 22),
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _server,
                enabled: !_busy,
                autocorrect: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.l10n.homeserver,
                  hintText: 'your-homeserver.tld',
                  prefixIcon: const Icon(Icons.dns_outlined, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _user,
                enabled: !_busy,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
                decoration: InputDecoration(
                  labelText: context.l10n.username,
                  hintText: context.l10n.usernameHint,
                  prefixIcon: const Icon(Icons.person_outline, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: _obscure,
                autofillHints: _register
                    ? const [AutofillHints.newPassword]
                    : const [AutofillHints.password],
                textInputAction: _register
                    ? TextInputAction.next
                    : TextInputAction.go,
                onSubmitted: (_) {
                  if (!_register) _submit();
                },
                decoration: InputDecoration(
                  labelText: context.l10n.password,
                  prefixIcon: const Icon(Icons.lock_outline, size: 20),
                  suffixIcon: IconButton(
                    tooltip: _obscure
                        ? context.l10n.showPassword
                        : context.l10n.hidePassword,
                    onPressed: _busy
                        ? null
                        : () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_register) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _confirm,
            enabled: !_busy,
            obscureText: _obscure,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.l10n.confirmPassword,
              prefixIcon: const Icon(Icons.lock_outline, size: 20),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _token,
            enabled: !_busy,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: context.l10n.registrationToken,
              prefixIcon: const Icon(Icons.key_outlined, size: 20),
            ),
          ),
        ],
        if (_discovered != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 16, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.discovered(_discovered!),
                  style: textTheme.bodySmall?.copyWith(color: palette.accent),
                ),
              ),
            ],
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 14),
          _ErrorBox(message: _error!),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.accent,
                    ),
                  )
                : Text(_register ? context.l10n.register : context.l10n.login),
          ),
        ),
        if (!_register) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _ssoLogin,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.account_circle_outlined, size: 18),
              label: Text(context.l10n.ssoLogin),
            ),
          ),
        ],
        if (_ssoWaiting) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.inkSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.line),
            ),
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.ssoWaiting,
                    style: textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: _cancelSso,
                  child: Text(context.l10n.cancel),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _register = !_register;
                    _error = null;
                  }),
            child: Text(
              _register
                  ? context.l10n.haveAccountLogin
                  : context.l10n.noAccountRegister,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text('det(A) ≠ 0 · v$detVersion', style: textTheme.labelSmall),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: wide ? palette.rail : palette.ink,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: wide
                  ? Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: palette.line),
                      ),
                      child: form,
                    )
                  : form,
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.det.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.det.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: context.det.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: context.det.danger,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.det.secondary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.det.secondary.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: context.det.secondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: context.det.secondary,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
