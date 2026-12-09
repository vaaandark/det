import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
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
    final device = _request.deviceId ?? context.l10n.otherDevice;
    final isOtherUser =
        _request.userId.isNotEmpty && _request.userId != _request.client.userID;
    final heading = isOtherUser
        ? context.l10n.verifyUserTitle(_request.userId)
        : context.l10n.verifyDevice(device);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.verificationTitle)),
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
                    heading,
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
            context.l10n.verifyIntro,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _accept,
            child: Text(context.l10n.startVerification),
          ),
          const SizedBox(height: 10),
          TextButton(onPressed: _reject, child: Text(context.l10n.decline)),
        ];

      case KeyVerificationState.askChoice:
        return [
          Text(
            context.l10n.chooseMethod,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _chooseSas,
            child: Text(context.l10n.compareEmoji),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _request.cancel,
            child: Text(context.l10n.cancel),
          ),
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
            context.l10n.waitingForOther,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: _request.cancel,
            child: Text(context.l10n.cancel),
          ),
        ];

      case KeyVerificationState.askSas:
      case KeyVerificationState.waitingSas:
        final emojis = _request.sasEmojis;
        final waiting = _request.state == KeyVerificationState.waitingSas;
        return [
          Text(
            context.l10n.sameEmojiHint,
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
              context.l10n.waitingForOther,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall,
            )
          else ...[
            FilledButton(
              onPressed: emojis.isEmpty ? null : _confirmSas,
              child: Text(context.l10n.theyMatch),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _mismatch,
              child: Text(context.l10n.theyDiffer),
            ),
          ],
        ];

      case KeyVerificationState.done:
        return [
          Center(
            child: Icon(
              Icons.verified_user_outlined,
              size: 52,
              color: context.det.accent,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.verifiedOk,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.done),
          ),
        ];

      case KeyVerificationState.error:
        return [
          Center(
            child: Icon(
              Icons.error_outline,
              size: 48,
              color: context.det.danger,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _request.canceledReason ?? context.l10n.verificationFailed,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.close),
          ),
        ];

      default:
        return [
          Text(
            context.l10n.currentState(_request.state.name),
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: _request.cancel,
            child: Text(context.l10n.cancel),
          ),
        ];
    }
  }
}
