import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/theme.dart';
import 'verification_page.dart';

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
  Object? _error;
  bool _loading = true;
  bool _working = false;
  StreamSubscription<UiaRequest<dynamic>>? _uiaSub;

  @override
  void initState() {
    super.initState();
    _uiaSub = widget.client.onUiaRequest.stream.listen(_handleUia);
    _load();
  }

  @override
  void dispose() {
    _uiaSub?.cancel();
    super.dispose();
  }

  /// Bootstrapping cross-signing may ask for the account password.
  Future<void> _handleUia(UiaRequest<dynamic> uia) async {
    final l10n = context.l10n;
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
      final state = await widget.client.getCryptoIdentityState().timeout(
        const Duration(seconds: 30),
      );
      if (!mounted) return;
      setState(() {
        _state = state;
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
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.det.surface,
        title: Text(context.l10n.restoreIdentity),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(
            labelText: context.l10n.recoveryKeyField,
            hintText: context.l10n.recoveryKeyHint,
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
    );
    disposeControllerLater(controller);
    if (key == null || key.isEmpty) return;

    setState(() => _working = true);
    try {
      await widget.client.restoreCryptoIdentity(key);
      if (!mounted) return;
      _info(context.l10n.identityRestored);
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail(context.l10n.restoreFailed('$error'));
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
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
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

  Future<void> _verifyDevice(DeviceKeys device) async {
    final encryption = widget.client.encryption;
    final userId = widget.client.userID;
    final deviceId = device.deviceId;
    if (encryption == null || userId == null || deviceId == null) return;

    setState(() => _working = true);
    try {
      final request = KeyVerification(
        encryption: encryption,
        userId: userId,
        deviceId: deviceId,
      );
      await request.start();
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
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _fail(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    _fullscreenDialog(title: context.l10n.errorTitle, child: Text(message));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final encryption = widget.client.encryption;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.securityTitle)),
      body: ListView(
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
          else if (_error != null)
            _Banner(
              icon: Icons.error_outline,
              color: context.det.danger,
              title: context.l10n.identityLoadFailed,
              detail: '$_error',
            )
          else if (_state != null && encryption != null) ...[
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
            else if (!_state!.connected)
              FilledButton(
                onPressed: _working ? null : _restoreIdentity,
                child: Text(context.l10n.restoreIdentity),
              )
            else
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
                    onPressed: _restoreIdentity,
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
            const SizedBox(height: 26),
            Text(context.l10n.thisDevice, style: textTheme.titleMedium),
            const SizedBox(height: 8),
            SelectableText(
              widget.client.deviceID ?? context.l10n.unknownDevice,
              style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 24),
            Text(context.l10n.devices, style: textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._devices(context, textTheme),
          ],
          const SizedBox(height: 26),
          Text(
            context.l10n.recoveryKeyFootnote,
            style: textTheme.labelSmall?.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }

  List<Widget> _devices(BuildContext context, TextTheme textTheme) {
    final userId = widget.client.userID;
    if (userId == null) return const [];
    final devices =
        widget.client.userDeviceKeys[userId]?.deviceKeys.values.toList() ??
        <DeviceKeys>[];
    if (devices.isEmpty) {
      return [Text(context.l10n.devicesNotLoaded, style: textTheme.bodySmall)];
    }
    devices.sort((a, b) {
      final aSelf = a.deviceId == widget.client.deviceID;
      final bSelf = b.deviceId == widget.client.deviceID;
      if (aSelf != bSelf) return aSelf ? -1 : 1;
      return (a.deviceId ?? '').compareTo(b.deviceId ?? '');
    });

    return [
      for (final device in devices)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(
                device.verified
                    ? Icons.verified_outlined
                    : Icons.devices_other_outlined,
                size: 18,
                color: device.verified
                    ? context.det.accent
                    : context.det.textDim,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (device.unsigned?['device_display_name'] as String?) ??
                          device.deviceId ??
                          context.l10n.unknownDevice,
                      style: textTheme.bodyMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      device.deviceId ?? '',
                      style: textTheme.labelSmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              if (device.deviceId == widget.client.deviceID)
                _Tag(text: context.l10n.thisMachine)
              else if (!device.verified)
                TextButton(
                  onPressed: _working ? null : () => _verifyDevice(device),
                  child: Text(context.l10n.verify),
                )
              else
                _Tag(text: context.l10n.trusted),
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
