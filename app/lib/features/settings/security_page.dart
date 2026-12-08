import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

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
    if (!uia.nextStages.contains(AuthenticationTypes.password)) {
      uia.cancel(Exception('不支持的验证方式：${uia.nextStages.join(', ')}'));
      return;
    }

    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: const Text('确认密码'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: '账号密码'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (password == null || password.isEmpty) {
      uia.cancel(Exception('用户取消了身份验证'));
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
        backgroundColor: DetColors.surface,
        title: const Text('创建加密身份'),
        content: const Text(
          '会生成交叉签名密钥和密钥备份，并返回一串恢复密钥。\n\n'
          '恢复密钥只显示一次：它可以在新设备上解锁历史消息，丢失后无法找回。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('创建'),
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
      _fail('创建失败：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _resetIdentity() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: const Text('重置加密身份？'),
        content: const Text(
          '会丢弃当前的交叉签名和密钥备份，生成新的恢复密钥。\n\n'
          '旧密钥加密的历史消息将无法再解密。只有丢失恢复密钥时才这样做。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DetColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('重置'),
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
      _fail('重置失败：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restoreIdentity() async {
    final controller = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: const Text('用恢复密钥连接'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: '恢复密钥或口令',
            hintText: '例如 4个字符一组的长串',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (key == null || key.isEmpty) return;

    setState(() => _working = true);
    try {
      await widget.client.restoreCryptoIdentity(key);
      if (!mounted) return;
      _info('已恢复加密身份');
      await _load();
    } catch (error) {
      if (!mounted) return;
      _fail('恢复失败：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showRecoveryKey(String key) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: const Text('恢复密钥'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: DetColors.inkSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: DetColors.line),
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
            const Text(
              '抄下来，或者存进密码管理器。关闭后就不会再显示。',
              style: TextStyle(
                color: DetColors.textDim,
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
                    .showSnackBar(const SnackBar(content: Text('已复制')));
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('复制'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('我已保存'),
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
      _fail('无法开始验证：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _fullscreenDialog({required String title, required Widget child}) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: DetColors.surface,
        title: Text(title),
        content: child,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('好'),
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
    _fullscreenDialog(title: '出错了', child: Text(message));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final encryption = widget.client.encryption;

    return Scaffold(
      appBar: AppBar(title: const Text('安全与加密')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          if (encryption == null)
            _Banner(
              icon: Icons.lock_outline,
              color: DetColors.danger,
              title: '加密引擎不可用',
              detail: '当前平台没有加载 vodozemac，加密房间无法解密或发送。',
            )
          else
            _Banner(
              icon: Icons.enhanced_encryption_outlined,
              color: DetColors.accent,
              title: '端到端加密已启用',
              detail: '本设备会自动为加密房间加解密消息。',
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
              color: DetColors.danger,
              title: '读取加密身份失败',
              detail: '$_error',
            )
          else if (_state != null && encryption != null) ...[
            _StatusRow(label: '密钥备份', ok: _state!.keyBackupEnabled),
            _StatusRow(label: '交叉签名', ok: _state!.crossSigningEnabled),
            _StatusRow(label: '本设备已连接', ok: _state!.connected),
            const SizedBox(height: 16),
            if (!_state!.initialized)
              FilledButton(
                onPressed: _working ? null : _createIdentity,
                child: const Text('创建加密身份'),
              )
            else if (!_state!.connected)
              FilledButton(
                onPressed: _working ? null : _restoreIdentity,
                child: const Text('用恢复密钥连接'),
              )
            else
              Row(
                children: [
                  const Icon(
                    Icons.verified_user_outlined,
                    color: DetColors.accent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text('加密身份已就绪', style: textTheme.bodySmall)),
                  TextButton(
                    onPressed: _restoreIdentity,
                    child: const Text('重新连接'),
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
                    foregroundColor: DetColors.danger,
                  ),
                  child: const Text('重置加密身份'),
                ),
              ),
            ],
            const SizedBox(height: 26),
            Text('本设备', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            SelectableText(
              widget.client.deviceID ?? '未知设备',
              style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 24),
            Text('设备', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            ..._devices(textTheme),
          ],
          const SizedBox(height: 26),
          Text(
            '恢复密钥只用于本机解锁密钥备份，不会上传到服务器。'
            '验证另一台设备后，两台设备才会互相信任。',
            style: textTheme.labelSmall?.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }

  List<Widget> _devices(TextTheme textTheme) {
    final userId = widget.client.userID;
    if (userId == null) return const [];
    final devices =
        widget.client.userDeviceKeys[userId]?.deviceKeys.values.toList() ??
        <DeviceKeys>[];
    if (devices.isEmpty) {
      return [Text('还没有拿到设备列表，等一次同步后再回来。', style: textTheme.bodySmall)];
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
                color: device.verified ? DetColors.accent : DetColors.textDim,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (device.unsigned?['device_display_name'] as String?) ??
                          device.deviceId ??
                          '未知设备',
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
                const _Tag(text: '本机')
              else if (!device.verified)
                TextButton(
                  onPressed: _working ? null : () => _verifyDevice(device),
                  child: const Text('验证'),
                )
              else
                const _Tag(text: '已信任'),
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
            color: ok ? DetColors.accent : DetColors.textDim,
          ),
          const SizedBox(width: 10),
          Text(label),
          const Spacer(),
          Text(
            ok ? '已启用' : '未启用',
            style: TextStyle(
              fontSize: 12,
              color: ok ? DetColors.accent : DetColors.textDim,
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
                  style: const TextStyle(
                    color: DetColors.textDim,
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
        color: DetColors.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DetColors.line),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, color: DetColors.textDim),
      ),
    );
  }
}
