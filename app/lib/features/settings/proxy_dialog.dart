import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/network_monitor.dart';
import '../../core/proxy_config.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

/// Shows the outbound HTTP(S) proxy configuration dialog.
///
/// [probeUri] is the endpoint probed when the user clicks "Test connection"
/// (typically the active homeserver or `https://matrix.org`).
Future<void> showProxySettingsDialog({
  required BuildContext context,
  required AppSettings settings,
  Uri? probeUri,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) =>
        _ProxySettingsDialog(settings: settings, probeUri: probeUri),
  );
}

class _ProxySettingsDialog extends StatefulWidget {
  const _ProxySettingsDialog({required this.settings, this.probeUri});

  final AppSettings settings;
  final Uri? probeUri;

  @override
  State<_ProxySettingsDialog> createState() => _ProxySettingsDialogState();
}

class _ProxySettingsDialogState extends State<_ProxySettingsDialog> {
  late ProxyMode _mode;
  late final TextEditingController _address;
  late final TextEditingController _bypass;

  String? _systemProxy;
  bool _loadingSystem = true;
  bool _testing = false;
  ProxyTestResult? _testResult;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _mode = widget.settings.proxyMode;
    _address = TextEditingController(text: widget.settings.proxyAddress);
    _bypass = TextEditingController(text: widget.settings.proxyBypass);
    _detectSystem();
  }

  @override
  void dispose() {
    _address.dispose();
    _bypass.dispose();
    super.dispose();
  }

  Future<void> _detectSystem() async {
    final detected = await DetProxy.detectSystemProxySummary();
    if (!mounted) return;
    setState(() {
      _systemProxy = detected;
      _loadingSystem = false;
    });
  }

  String? _validateCustom(BuildContext context) {
    if (_mode != ProxyMode.custom) return null;
    final parsed = parseProxyAddress(_address.text);
    if (parsed == null) return context.l10n.proxyInvalidAddress;
    if (parsed.isSocks) return context.l10n.proxySocksUnsupported;
    return null;
  }

  Future<void> _testConnection() async {
    final err = _validateCustom(context);
    if (err != null) {
      setState(() {
        _validationError = err;
        _testResult = null;
      });
      return;
    }
    setState(() {
      _validationError = null;
      _testing = true;
      _testResult = null;
    });
    final target = widget.probeUri ?? Uri.https('matrix.org', '/');
    final result = await DetProxy.testConnection(
      target,
      mode: _mode,
      address: _address.text.trim(),
      bypass: _bypass.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = result;
    });
  }

  Future<void> _save() async {
    final err = _validateCustom(context);
    if (err != null) {
      setState(() => _validationError = err);
      return;
    }
    await widget.settings.setProxy(
      mode: _mode,
      address: _address.text.trim(),
      bypass: _bypass.text.trim(),
    );
    await DetProxy.apply(widget.settings);
    unawaited(DetNetworkController.instance.reconnectNow());
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final savedText = context.l10n.proxySaved;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(savedText)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final l10n = context.l10n;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.lan_outlined, size: 20, color: palette.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(l10n.proxySettings)),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.proxyMode, style: textTheme.labelMedium),
              const SizedBox(height: 8),
              SegmentedButton<ProxyMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ProxyMode.system,
                    label: Text(l10n.proxyModeSystem),
                  ),
                  ButtonSegment(
                    value: ProxyMode.direct,
                    label: Text(l10n.proxyModeDirect),
                  ),
                  ButtonSegment(
                    value: ProxyMode.custom,
                    label: Text(l10n.proxyModeCustom),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (values) {
                  setState(() {
                    _mode = values.first;
                    _validationError = null;
                    _testResult = null;
                  });
                },
              ),
              if (_mode == ProxyMode.system) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: palette.inkSoft,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: palette.line),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _systemProxy != null
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        size: 16,
                        color: _systemProxy != null
                            ? palette.accent
                            : palette.textDim,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _loadingSystem
                              ? '…'
                              : _systemProxy != null
                              ? l10n.proxySystemDetected(_systemProxy!)
                              : l10n.proxySystemNone,
                          style: textTheme.bodySmall?.copyWith(
                            color: palette.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_mode == ProxyMode.custom) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _address,
                  autocorrect: false,
                  onChanged: (_) {
                    if (_validationError != null) {
                      setState(() => _validationError = null);
                    }
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.proxyAddress,
                    hintText: l10n.proxyAddressHint,
                    errorText: _validationError,
                    prefixIcon: const Icon(Icons.http, size: 19),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _bypass,
                  autocorrect: false,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.proxyBypass,
                    hintText: l10n.proxyBypassHint,
                    prefixIcon: const Icon(Icons.alt_route, size: 18),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _testConnection,
                    icon: _testing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.speed_outlined, size: 16),
                    label: Text(
                      _testing ? l10n.proxyTesting : l10n.proxyTestConnection,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_testResult != null)
                    Expanded(
                      child: Text(
                        _testResult!.ok
                            ? l10n.proxyTestSuccess(_testResult!.latencyMs ?? 0)
                            : l10n.proxyTestFailed(_testResult!.error ?? ''),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: _testResult!.ok
                              ? palette.accent
                              : palette.danger,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.save)),
      ],
    );
  }
}
