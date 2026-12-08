import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import '../../ui/det_mark.dart';
import '../../ui/theme.dart';

/// Drives a single in-flight SAS verification, incoming or outgoing.
class VerificationPage extends StatefulWidget {
  const VerificationPage({super.key, required this.request});

  final KeyVerification request;

  @override
  State<VerificationPage> createState() => _VerificationPageState();
}

class _VerificationPageState extends State<VerificationPage> {
  KeyVerification get _request => widget.request;

  @override
  void initState() {
    super.initState();
    _request.onUpdate = _onUpdate;
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _request.onUpdate = null;
    if (!_request.isDone) {
      _request.cancel();
    }
    super.dispose();
  }

  Future<void> _accept() async {
    await _request.acceptVerification();
  }

  Future<void> _reject() async {
    await _request.rejectVerification();
  }

  Future<void> _chooseSas() async {
    await _request.continueVerification(EventTypes.Sas);
  }

  Future<void> _confirmSas() async {
    await _request.acceptSas();
  }

  Future<void> _mismatch() async {
    await _request.rejectSas();
  }

  @override
  Widget build(BuildContext context) {
    final device = _request.deviceId ?? '对方的设备';
    return Scaffold(
      appBar: AppBar(title: const Text('设备验证')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: DetMark(size: 48)),
                  const SizedBox(height: 20),
                  Text(
                    '验证 $device',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 18),
                  ..._body(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    switch (_request.state) {
      case KeyVerificationState.askAccept:
        return [
          Text(
            '另一台设备想验证你的身份。只有在你亲自发起或确认过的情况下才继续。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(onPressed: _accept, child: const Text('开始验证')),
          const SizedBox(height: 10),
          TextButton(onPressed: _reject, child: const Text('拒绝')),
        ];

      case KeyVerificationState.askChoice:
        return [
          Text(
            '选择验证方式。表情比较最直观：两台设备会显示同一组表情。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(onPressed: _chooseSas, child: const Text('表情比较')),
          const SizedBox(height: 10),
          TextButton(onPressed: _request.cancel, child: const Text('取消')),
        ];

      case KeyVerificationState.waitingAccept:
        return [
          const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '等待对方确认…',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          TextButton(onPressed: _request.cancel, child: const Text('取消')),
        ];

      case KeyVerificationState.askSas:
      case KeyVerificationState.waitingSas:
        final emojis = _request.sasEmojis;
        final waiting = _request.state == KeyVerificationState.waitingSas;
        return [
          Text(
            '两台设备应该显示同样的表情，顺序也要一致：',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          if (emojis.isEmpty)
            const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final emoji in emojis)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(emoji.emoji, style: const TextStyle(fontSize: 30)),
                      const SizedBox(height: 2),
                      Text(emoji.name, style: textTheme.labelSmall),
                    ],
                  ),
              ],
            ),
          const SizedBox(height: 22),
          if (waiting)
            Text(
              '等待对方确认…',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall,
            )
          else ...[
            FilledButton(
              onPressed: emojis.isEmpty ? null : _confirmSas,
              child: const Text('它们一致'),
            ),
            const SizedBox(height: 10),
            TextButton(onPressed: _mismatch, child: const Text('不一致')),
          ],
        ];

      case KeyVerificationState.done:
        return [
          const Center(
            child: Icon(
              Icons.verified_user_outlined,
              size: 52,
              color: DetColors.accent,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '验证成功，对方设备已加入信任列表。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ];

      case KeyVerificationState.error:
        return [
          const Center(
            child: Icon(Icons.error_outline, size: 48, color: DetColors.danger),
          ),
          const SizedBox(height: 14),
          Text(
            _request.canceledReason ?? '验证失败，请重试。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ];

      default:
        return [
          Text('当前状态：${_request.state.name}', style: textTheme.bodySmall),
          const SizedBox(height: 20),
          TextButton(onPressed: _request.cancel, child: const Text('取消')),
        ];
    }
  }
}
