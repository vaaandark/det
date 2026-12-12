import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/matrix.dart';

import '../../core/app_lock.dart';
import '../../core/network_monitor.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/format.dart';
import '../../ui/save_file.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';
import 'app_lock_screen.dart';
import 'crypto_recovery.dart';
import 'ignored_users_page.dart';
import 'megolm_key_file.dart';
import 'verification_page.dart';

import '../../core/error_log.dart';

typedef _IdentityState = ({
  bool keyBackupEnabled,
  bool crossSigningEnabled,
  bool initialized,
  bool connected,
});

class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key, required this.client});

  final Client client;

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> {
  _IdentityState? _state;
  List<Device> _serverDevices = const [];
  Object? _error;
  bool _loading = true;
  bool _working = false;
  StreamSubscription<UiaRequest<dynamic>>? _uiaSub;

  @override
  void initState() {
    super.initState();
    _uiaSub = widget.client.onUiaRequest.stream.listen(_handleUia);
    DetNetworkController.instance.reconnectEpoch.addListener(_onReconnected);
    _load();
  }

  @override
  void dispose() {
    DetNetworkController.instance.reconnectEpoch.removeListener(_onReconnected);
    _uiaSub?.cancel();
    super.dispose();
  }

  void _onReconnected() {
    if (!mounted || _loading || _error == null) return;
    _load();
  }

  /// Bootstrapping cross-signing or deleting devices may request UIA.
  /// Automatically completes `m.login.dummy` (used during post-login grace
  /// windows and passwordless/OIDC accounts) before falling back to password.
  Future<void> _handleUia(UiaRequest<dynamic> uia) async {
    final l10n = context.l10n;
    if (uia.nextStages.contains(AuthenticationTypes.dummy)) {
      await uia.completeStage(
        AuthenticationData(
          type: AuthenticationTypes.dummy,
          session: uia.session,
        ),
      );
      return;
    }
    if (!uia.nextStages.contains(AuthenticationTypes.password)) {
      uia.cancel(Exception(l10n.unsupportedUia(uia.nextStages.join(', '))));
      return;
    }

    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.uiaTitle),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.pop(context, value),
          decoration: InputDecoration(labelText: context.l10n.accountPassword),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.continueLabel),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);

    if (password == null || password.isEmpty) {
      uia.cancel(Exception(l10n.uiaCancelled));
      return;
    }

    await uia.completeStage(
      AuthenticationData(
        type: AuthenticationTypes.password,
        session: uia.session,
        additionalFields: {
          'identifier': {
            'type': AuthenticationIdentifierTypes.userId,
            'user': widget.client.userID,
          },
          'password': password,
        },
      ),
    );
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final hasEncryption = widget.client.encryption != null;
      final results = await Future.wait([
        if (hasEncryption)
          widget.client.getCryptoIdentityState().timeout(
            const Duration(seconds: 30),
          )
        else
          Future<_IdentityState?>.value(null),
        widget.client
            .getDevices()
            .timeout(const Duration(seconds: 20))
            .catchError((_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _state = results[0] as _IdentityState?;
        _serverDevices = (results[1] as List<Device>?) ?? const [];
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _createIdentity() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.createIdentity),
        content: Text(context.l10n.createIdentityBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.create),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _working = true);
    try {
      final recoveryKey = await widget.client.initCryptoIdentity();
      if (!mounted) return;
      await _showRecoveryKey(recoveryKey);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.createFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _resetIdentity() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.resetIdentityTitle),
        content: Text(context.l10n.resetIdentityBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.det.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.reset),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _working = true);
    try {
      final recoveryKey = await widget.client.initCryptoIdentity();
      if (!mounted) return;
      await _showRecoveryKey(recoveryKey);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.resetFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreIdentity() async {
    final controller = TextEditingController();
    var obscure = false;
    final key = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: context.det.surface,
          title: Text(context.l10n.restoreIdentity),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: controller,
              autofocus: true,
              obscureText: obscure,
              autocorrect: false,
              enableSuggestions: false,
              minLines: 1,
              maxLines: obscure ? 1 : 3,
              textInputAction: TextInputAction.done,
              onSubmitted: (value) => Navigator.pop(context, value.trim()),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
              decoration: InputDecoration(
                labelText: context.l10n.recoveryKeyField,
                hintText: context.l10n.recoveryKeyHint,
                suffixIcon: IconButton(
                  tooltip: obscure
                      ? context.l10n.showPassword
                      : context.l10n.hidePassword,
                  onPressed: () => setDialogState(() => obscure = !obscure),
                  icon: Icon(
                    obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 19,
                  ),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text(context.l10n.connect),
            ),
          ],
        ),
      ),
    );
    disposeControllerLater(controller);
    if (key == null || key.isEmpty) return;

    setState(() => _working = true);
    try {
      await restoreCryptoIdentitySmart(widget.client, key);
      if (!mounted) return;
      _info(context.l10n.identityRestored);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(formatRecoveryError(error, context.l10n));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _syncKeysFromDevices() async {
    final encryption = widget.client.encryption;
    if (encryption == null) return;
    setState(() => _working = true);
    try {
      final userId = widget.client.userID;
      if (userId != null) {
        await widget.client.updateUserDeviceKeys(additionalUsers: {userId});
      }
      await encryption.ssss.maybeRequestAll();
      if (await encryption.keyManager.isCached()) {
        unawaited(encryption.keyManager.loadAllKeys().catchError((_) {}));
      }
      if (!mounted) return;
      _info(context.l10n.syncKeysRequested);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.actionFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showRecoveryKey(String key) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.recoveryKeyTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.det.inkSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.det.line),
              ),
              child: SelectableText(
                key,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              context.l10n.recoveryKeyBody,
              style: TextStyle(
                color: context.det.textDim,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: key));
              if (context.mounted) {
                DetToast.show(context, context.l10n.copied);
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text(context.l10n.copy),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.savedIt),
          ),
        ],
      ),
    );
  }

  Future<String?> _promptKeyFilePassphrase(String title) async {
    final controller = TextEditingController();
    final passphrase = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.det.surface,
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(
            labelText: dialogContext.l10n.keyFilePassphrase,
            hintText: dialogContext.l10n.keyFilePassphraseHint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(dialogContext.l10n.cancel),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text;
              if (value.isEmpty) return;
              Navigator.pop(dialogContext, value);
            },
            child: Text(dialogContext.l10n.continueLabel),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (passphrase == null || passphrase.isEmpty) return null;
    return passphrase;
  }

  Future<void> _exportRoomKeys() async {
    if (_working) return;
    final passphrase = await _promptKeyFilePassphrase(
      context.l10n.exportRoomKeys,
    );
    if (passphrase == null || !mounted) return;
    setState(() => _working = true);
    try {
      final result = await exportClientRoomKeys(widget.client, passphrase);
      if (!mounted) return;
      if (result.count == 0) {
        _info(context.l10n.noRoomKeysToExport);
        return;
      }
      final saved = await saveAttachment('det-room-keys.txt', result.bytes);
      if (!mounted) return;
      _info(
        kIsWeb
            ? context.l10n.exportKeysDone(result.count)
            : '${context.l10n.exportKeysDone(result.count)} ($saved)',
      );
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.actionFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _importRoomKeys() async {
    if (_working) return;
    XFile? picked;
    try {
      picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Matrix key file',
            extensions: ['txt', 'key'],
            mimeTypes: ['text/plain'],
          ),
        ],
      );
    } on Object catch (e, s) {
      DetErrorLog.warn('security_page:479', e, s);
      return;
    }
    if (picked == null || !mounted) return;
    final passphrase = await _promptKeyFilePassphrase(
      context.l10n.importRoomKeys,
    );
    if (passphrase == null || !mounted) return;

    setState(() => _working = true);
    try {
      final bytes = await picked.readAsBytes();
      final count = await importClientRoomKeys(
        widget.client,
        bytes,
        passphrase,
      );
      if (!mounted) return;
      _info(context.l10n.importKeysDone(count));
    } on FormatException {
      if (!mounted) return;
      _fail(context.l10n.invalidKeyFileOrPassphrase);
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.actionFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<String?> _promptPassword() async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.uiaTitle),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.pop(context, value),
          decoration: InputDecoration(labelText: context.l10n.accountPassword),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.continueLabel),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (password == null || password.isEmpty) return null;
    return password;
  }

  Future<void> _renameDevice(String deviceId, String currentName) async {
    final controller = TextEditingController(text: currentName);
    final nextName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.renameDevice),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: context.l10n.deviceNameLabel),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    if (nextName == null || nextName.isEmpty || nextName == currentName) return;

    setState(() => _working = true);
    try {
      await widget.client.updateDevice(deviceId, displayName: nextName);
      if (!mounted) return;
      _info(context.l10n.deviceRenamed);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.saveFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _deleteDevice(String deviceId, String label) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.deleteDeviceTitle),
        content: Text(context.l10n.deleteDeviceBody(label)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.det.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.deleteDevice),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _working = true);
    try {
      try {
        await widget.client.deleteDevice(deviceId);
      } on MatrixException catch (error) {
        if (!error.requireAdditionalAuthentication || error.session == null) {
          rethrow;
        }
        if (!mounted) return;
        final password = await _promptPassword();
        if (password == null) return;
        await widget.client.deleteDevice(
          deviceId,
          auth: AuthenticationData(
            type: AuthenticationTypes.password,
            session: error.session,
            additionalFields: {
              'identifier': {
                'type': AuthenticationIdentifierTypes.userId,
                'user': widget.client.userID,
              },
              'password': password,
            },
          ),
        );
      }
      if (!mounted) return;
      _info(context.l10n.deviceDeleted);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.actionFailed('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _verifyDevice(DeviceKeys device) async {
    final encryption = widget.client.encryption;
    final userId = widget.client.userID;
    final deviceId = device.deviceId;
    if (encryption == null || userId == null || deviceId == null) return;

    setState(() => _working = true);
    try {
      await widget.client.updateUserDeviceKeys(additionalUsers: {userId});
      final latestDevice =
          widget.client.userDeviceKeys[userId]?.deviceKeys[deviceId] ?? device;
      final request = await latestDevice.startVerification();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(request: request),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.cannotVerify('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _verifyWithOtherDevice() async {
    final userId = widget.client.userID;
    if (widget.client.encryption == null || userId == null) return;

    setState(() => _working = true);
    try {
      await widget.client.updateUserDeviceKeys(additionalUsers: {userId});
      final keys = widget.client.userDeviceKeys[userId];
      if (keys == null) {
        throw Exception('No device keys loaded for $userId');
      }
      final request = await keys.startVerification();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(request: request),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.cannotVerify('$error'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _fullscreenDialog({required String title, required Widget child}) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(title),
        content: child,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
  }

  void _info(String message) {
    DetToast.show(context, message);
  }

  void _fail(String message) {
    _fullscreenDialog(title: context.l10n.errorTitle, child: Text(message));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final encryption = widget.client.encryption;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.securityTitle),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: context.det.line),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (encryption == null)
                  _Banner(
                    icon: Icons.lock_outline,
                    color: context.det.danger,
                    title: context.l10n.encryptionUnavailableTitle,
                    detail: context.l10n.encryptionUnavailableBody,
                  )
                else
                  _Banner(
                    icon: Icons.enhanced_encryption_outlined,
                    color: context.det.accent,
                    title: context.l10n.encryptionOnTitle,
                    detail: context.l10n.encryptionOnBody,
                  ),
                const SizedBox(height: 18),
                if (_loading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (_error != null) ...[
                  _Banner(
                    icon: Icons.error_outline,
                    color: context.det.danger,
                    title: context.l10n.identityLoadFailed,
                    detail: '$_error',
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh, size: 17),
                      label: Text(context.l10n.retry),
                    ),
                  ),
                ] else if (_state != null && encryption != null) ...[
                  _StatusRow(
                    label: context.l10n.keyBackup,
                    ok: _state!.keyBackupEnabled,
                  ),
                  _StatusRow(
                    label: context.l10n.crossSigning,
                    ok: _state!.crossSigningEnabled,
                  ),
                  _StatusRow(
                    label: context.l10n.thisDeviceConnected,
                    ok: _state!.connected,
                  ),
                  const SizedBox(height: 16),
                  if (!_state!.initialized)
                    FilledButton(
                      onPressed: _working ? null : _createIdentity,
                      child: Text(context.l10n.createIdentity),
                    )
                  else if (!_state!.connected) ...[
                    FilledButton(
                      onPressed: _working ? null : _restoreIdentity,
                      child: Text(context.l10n.restoreIdentity),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _working ? null : _verifyWithOtherDevice,
                      icon: const Icon(Icons.verified_user_outlined, size: 17),
                      label: Text(context.l10n.verifyWithOtherDevice),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _working ? null : _syncKeysFromDevices,
                      icon: const Icon(Icons.sync_outlined, size: 17),
                      label: Text(context.l10n.syncKeysFromDevices),
                    ),
                  ] else
                    Row(
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          color: context.det.accent,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.l10n.identityReady,
                            style: textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: _working ? null : _restoreIdentity,
                          child: Text(context.l10n.reconnect),
                        ),
                      ],
                    ),
                  if (_state!.initialized) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _working ? null : _resetIdentity,
                        style: TextButton.styleFrom(
                          foregroundColor: context.det.danger,
                        ),
                        child: Text(context.l10n.resetIdentity),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    context.l10n.roomKeysBackupFile,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _working ? null : _exportRoomKeys,
                        icon: const Icon(
                          Icons.file_download_outlined,
                          size: 17,
                        ),
                        label: Text(context.l10n.exportRoomKeys),
                      ),
                      OutlinedButton.icon(
                        onPressed: _working ? null : _importRoomKeys,
                        icon: const Icon(Icons.file_upload_outlined, size: 17),
                        label: Text(context.l10n.importRoomKeys),
                      ),
                    ],
                  ),
                ],
                if (!_loading && _error == null) ...[
                  const SizedBox(height: 26),
                  Text(context.l10n.thisDevice, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(
                    widget.client.deviceID ?? context.l10n.unknownDevice,
                    style: textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(context.l10n.devices, style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  ..._devices(context, textTheme),
                ],
                const SizedBox(height: 24),
                if (AppSettingsScope.maybeOf(context) case final settings?) ...[
                  Text(
                    context.l10n.privacySettings,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Material(
                    color: context.det.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: context.det.line),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: Text(context.l10n.sendTypingIndicators),
                          subtitle: Text(
                            context.l10n.sendTypingIndicatorsHint,
                            style: textTheme.labelSmall,
                          ),
                          value: settings.sendTypingIndicators,
                          onChanged: settings.setSendTypingIndicators,
                        ),
                        Divider(height: 1, color: context.det.line),
                        SwitchListTile(
                          title: Text(context.l10n.sendPublicReceipts),
                          subtitle: Text(
                            context.l10n.sendPublicReceiptsHint,
                            style: textTheme.labelSmall,
                          ),
                          value: settings.sendPublicReceipts,
                          onChanged: settings.setSendPublicReceipts,
                        ),
                        Divider(height: 1, color: context.det.line),
                        SwitchListTile(
                          title: Text(context.l10n.hideMembershipEvents),
                          subtitle: Text(
                            context.l10n.hideMembershipEventsHint,
                            style: textTheme.labelSmall,
                          ),
                          value: settings.hideMembershipEvents,
                          onChanged: settings.setHideMembershipEvents,
                        ),
                        Divider(height: 1, color: context.det.line),
                        SwitchListTile(
                          title: Text(context.l10n.showLinkPreviews),
                          subtitle: Text(
                            context.l10n.showLinkPreviewsHint,
                            style: textTheme.labelSmall,
                          ),
                          value: settings.showLinkPreviews,
                          onChanged: settings.setShowLinkPreviews,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
                ListenableBuilder(
                  listenable: AppLockService.instance,
                  builder: (context, _) {
                    final enabled = AppLockService.instance.enabled;
                    return Material(
                      color: context.det.surface,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: context.det.line),
                      ),
                      child: ListTile(
                        leading: Icon(
                          enabled
                              ? Icons.lock_outline
                              : Icons.lock_open_outlined,
                          color: context.det.accent,
                        ),
                        title: Text(context.l10n.appLock),
                        subtitle: Text(
                          enabled
                              ? context.l10n.appLockEnabled
                              : context.l10n.appLockDisabled,
                          style: textTheme.labelSmall?.copyWith(
                            color: enabled
                                ? context.det.accent
                                : context.det.textDim,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: context.det.textDim,
                        ),
                        onTap: () => showAppLockSettingsSheet(context),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Material(
                  color: context.det.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: context.det.line),
                  ),
                  child: ListTile(
                    leading: Icon(
                      Icons.person_off_outlined,
                      color: context.det.accent,
                    ),
                    title: Text(context.l10n.ignoredUsers),
                    subtitle: Text(
                      '${widget.client.ignoredUsers.length}',
                      style: textTheme.labelSmall,
                    ),
                    trailing: Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: context.det.textDim,
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => IgnoredUsersPage(client: widget.client),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  context.l10n.recoveryKeyFootnote,
                  style: textTheme.labelSmall?.copyWith(height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _devices(BuildContext context, TextTheme textTheme) {
    final userId = widget.client.userID;
    if (userId == null) return const [];
    final keyMap =
        widget.client.userDeviceKeys[userId]?.deviceKeys ??
        const <String, DeviceKeys>{};
    final byId = <String, ({Device? meta, DeviceKeys? keys})>{};
    for (final dev in _serverDevices) {
      byId[dev.deviceId] = (meta: dev, keys: keyMap[dev.deviceId]);
    }
    for (final entry in keyMap.entries) {
      byId.putIfAbsent(entry.key, () => (meta: null, keys: entry.value));
    }
    if (byId.isEmpty) {
      return [Text(context.l10n.devicesNotLoaded, style: textTheme.bodySmall)];
    }

    final entries = byId.entries.toList()
      ..sort((a, b) {
        final aSelf = a.key == widget.client.deviceID;
        final bSelf = b.key == widget.client.deviceID;
        if (aSelf != bSelf) return aSelf ? -1 : 1;
        final aTs = a.value.meta?.lastSeenTs ?? 0;
        final bTs = b.value.meta?.lastSeenTs ?? 0;
        if (aTs != bTs) return bTs.compareTo(aTs);
        return a.key.compareTo(b.key);
      });

    final locale = Localizations.localeOf(context).toString();
    final palette = context.det;

    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.line),
        ),
        child: Column(
          children: [
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0) Divider(height: 1, color: palette.line),
              Builder(
                builder: (context) {
                  final deviceId = entries[i].key;
                  final meta = entries[i].value.meta;
                  final keys = entries[i].value.keys;
                  final isSelf = deviceId == widget.client.deviceID;
                  final verified = isSelf
                      ? (_state?.connected ?? false)
                      : (keys?.verified ?? false);
                  final displayName =
                      meta?.displayName?.trim().isNotEmpty == true
                      ? meta!.displayName!.trim()
                      : (keys?.unsigned?['device_display_name'] as String?) ??
                            deviceId;
                  final lastSeen = meta?.lastSeenTs != null
                      ? formatStamp(
                          DateTime.fromMillisecondsSinceEpoch(
                            meta!.lastSeenTs!,
                          ),
                          locale,
                        )
                      : null;
                  final narrow = MediaQuery.sizeOf(context).width < 520;
                  final idAndIp = <String>[
                    deviceId,
                    if (meta?.lastSeenIp != null &&
                        meta!.lastSeenIp!.isNotEmpty)
                      meta.lastSeenIp!,
                  ].join(' · ');
                  final lastSeenLabel = lastSeen != null
                      ? context.l10n.lastSeen(lastSeen)
                      : null;
                  final details = lastSeenLabel == null
                      ? idAndIp
                      : narrow
                      ? '$idAndIp\n$lastSeenLabel'
                      : '$idAndIp · $lastSeenLabel';

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          verified
                              ? Icons.verified_outlined
                              : Icons.devices_other_outlined,
                          size: 18,
                          color: verified ? palette.accent : palette.textDim,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: textTheme.bodyMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                details,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (isSelf)
                          _Tag(text: context.l10n.thisMachine)
                        else if (keys != null && !verified)
                          TextButton(
                            onPressed: _working
                                ? null
                                : () => _verifyDevice(keys),
                            child: Text(context.l10n.verify),
                          )
                        else if (verified)
                          _Tag(text: context.l10n.trusted),
                        PopupMenuButton<String>(
                          enabled: !_working,
                          icon: Icon(
                            Icons.more_vert,
                            size: 18,
                            color: palette.textDim,
                          ),
                          onSelected: (action) {
                            if (action == 'rename') {
                              _renameDevice(deviceId, displayName);
                            } else if (action == 'delete') {
                              _deleteDevice(deviceId, displayName);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(context.l10n.renameDevice),
                            ),
                            if (!isSelf)
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(
                                  context.l10n.deleteDevice,
                                  style: TextStyle(color: palette.danger),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    ];
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.radio_button_unchecked,
            size: 18,
            color: ok ? context.det.accent : context.det.textDim,
          ),
          const SizedBox(width: 10),
          Text(label),
          const Spacer(),
          Text(
            ok ? context.l10n.enabled : context.l10n.disabled,
            style: TextStyle(
              fontSize: 12,
              color: ok ? context.det.accent : context.det.textDim,
            ),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: TextStyle(
                    color: context.det.textDim,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.det.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.det.line),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: context.det.textDim),
      ),
    );
  }
}
