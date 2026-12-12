import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';

import '../../core/qr_scanner.dart';
import '../../l10n/l10n.dart';
import '../../ui/det_mark.dart';
import '../../ui/qr_code.dart';
import '../../ui/theme.dart';
import 'crypto_recovery.dart';

import '../../core/error_log.dart';

/// Drives a single in-flight Matrix SAS verification, incoming or outgoing.
class VerificationPage extends StatefulWidget {
  const VerificationPage({super.key, required this.request});

  final KeyVerification request;

  @override
  State<VerificationPage> createState() => _VerificationPageState();
}

class _VerificationPageState extends State<VerificationPage> {
  final TextEditingController _ssssController = TextEditingController();
  bool _busy = false;
  bool _obscureSsss = false;
  bool _requestedSecrets = false;
  bool _vibratedSuccess = false;
  String? _inlineError;

  KeyVerification get _request => widget.request;

  @override
  void initState() {
    super.initState();
    _request.onUpdate = _onUpdate;
  }

  void _onUpdate() {
    if (!mounted) return;
    final succeeded =
        _request.state == KeyVerificationState.done ||
        _request.state == KeyVerificationState.showQRSuccess;
    if (succeeded && !_vibratedSuccess) {
      _vibratedSuccess = true;
      HapticFeedback.mediumImpact();
    }
    if (!_requestedSecrets &&
        succeeded &&
        _request.userId == _request.client.userID) {
      _requestedSecrets = true;
      final encryption = _request.client.encryption;
      if (encryption != null) {
        unawaited(encryption.ssss.maybeRequestAll().catchError((_) {}));
      }
    }
    setState(() {
      _busy = false;
      _inlineError = null;
    });
  }

  @override
  void dispose() {
    _request.onUpdate = null;
    _ssssController.dispose();
    if (!_request.isDone) {
      unawaited(_request.cancel('m.user').catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _inlineError = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _inlineError = formatRecoveryError(error, context.l10n));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _accept() => _runAction(_request.acceptVerification);
  Future<void> _reject() => _runAction(_request.rejectVerification);
  Future<void> _chooseSas() =>
      _runAction(() => _request.continueVerification(EventTypes.Sas));

  Future<void> _scanQrToVerify() async {
    if (_busy || !QrScanner.isSupported) return;
    await _runAction(() async {
      final result = await QrScanner.scan();
      if (result == null) return;
      final bytes = result.rawBytes;
      if (bytes == null || bytes.isEmpty) {
        if (mounted) {
          setState(() => _inlineError = context.l10n.invalidQrCode);
        }
        return;
      }
      await _request.continueVerification(
        EventTypes.Reciprocate,
        qrDataRawBytes: bytes,
      );
    });
  }

  Future<void> _confirmSas() => _runAction(_request.acceptSas);
  Future<void> _mismatch() => _runAction(_request.rejectSas);
  Future<void> _cancel() => _runAction(() => _request.cancel('m.user'));

  Future<void> _unlockSsss() async {
    final key = sanitizeRecoveryKeyInput(_ssssController.text);
    if (key.isEmpty) return;
    await _runAction(() => _request.openSSSS(keyOrPassphrase: key));
  }

  Future<void> _skipSsss() => _runAction(() => _request.openSSSS(skip: true));

  List<KeyVerificationEmoji> _safeSasEmojis() {
    try {
      return _request.sasEmojis;
    } on Object catch (e, s) {
      DetErrorLog.warn('verification_page:131', e, s);
      return const [];
    }
  }

  List<int> _safeSasNumbers() {
    try {
      return _request.sasNumbers;
    } on Object catch (e, s) {
      DetErrorLog.warn('verification_page:139', e, s);
      return const [];
    }
  }

  Uint8List? _safeQrBytes() {
    try {
      final raw = _request.qrCode?.qrDataRawBytes;
      if (raw == null || raw.isEmpty) return null;
      return Uint8List.fromList(raw);
    } on Object catch (e, s) {
      DetErrorLog.warn('verification_page:149', e, s);
      return null;
    }
  }

  String _errorMessage(BuildContext context) {
    final l10n = context.l10n;
    switch (_request.canceledCode) {
      case 'm.user':
        return l10n.verifyCancelledByOther;
      case 'm.timeout':
        return l10n.verifyTimedOut;
      case 'm.accepted':
        return l10n.verifyAcceptedElsewhere;
      case 'm.mismatched_sas':
        return l10n.verifySasMismatch;
    }
    final reason = _request.canceledReason?.trim();
    if (reason != null && reason.isNotEmpty) return reason;
    final code = _request.canceledCode?.trim();
    if (code != null && code.isNotEmpty) return code;
    return l10n.verificationFailed;
  }

  @override
  Widget build(BuildContext context) {
    final rawDevice = _request.deviceId;
    final device = (rawDevice == null || rawDevice.isEmpty || rawDevice == '*')
        ? context.l10n.otherDevice
        : rawDevice;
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
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                  if (_inlineError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: context.det.danger.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: context.det.danger.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Text(
                        _inlineError!,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: context.det.danger),
                      ),
                    ),
                  ],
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
            onPressed: _busy ? null : _accept,
            child: Text(context.l10n.startVerification),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _busy ? null : _reject,
            child: Text(context.l10n.decline),
          ),
        ];

      case KeyVerificationState.askSSSS:
        return [
          Text(
            context.l10n.verifyUnlockSsssTitle,
            textAlign: TextAlign.center,
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.verifyUnlockSsssBody,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ssssController,
            enabled: !_busy,
            obscureText: _obscureSsss,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            minLines: 1,
            maxLines: _obscureSsss ? 1 : 3,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
            decoration: InputDecoration(
              labelText: context.l10n.recoveryKeyField,
              hintText: context.l10n.recoveryKeyHint,
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscureSsss = !_obscureSsss),
                icon: Icon(
                  _obscureSsss
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 19,
                ),
              ),
            ),
            onSubmitted: (_) => _unlockSsss(),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _unlockSsss,
            child: Text(context.l10n.verifyUnlockContinue),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: _busy ? null : _skipSsss,
            child: Text(context.l10n.verifySkipSsss),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: _busy ? null : _cancel,
            child: Text(context.l10n.cancel),
          ),
        ];

      case KeyVerificationState.askChoice:
        final qrBytes = _safeQrBytes();
        final canScanQr =
            QrScanner.isSupported &&
            _request.possibleMethods.contains(EventTypes.Reciprocate);
        return [
          Text(
            qrBytes != null
                ? context.l10n.scanToVerifyHint
                : context.l10n.chooseMethod,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          if (qrBytes != null) ...[
            const SizedBox(height: 18),
            Center(child: QrCodeView.bytes(bytes: qrBytes, size: 220)),
          ],
          const SizedBox(height: 22),
          if (canScanQr) ...[
            FilledButton.icon(
              onPressed: _busy ? null : _scanQrToVerify,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: Text(context.l10n.scanQrCode),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _busy ? null : _chooseSas,
              child: Text(context.l10n.compareEmoji),
            ),
          ] else
            FilledButton(
              onPressed: _busy ? null : _chooseSas,
              child: Text(context.l10n.compareEmoji),
            ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _busy ? null : _cancel,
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
            onPressed: _busy ? null : _cancel,
            child: Text(context.l10n.cancel),
          ),
        ];

      case KeyVerificationState.askSas:
      case KeyVerificationState.waitingSas:
        final emojis = _safeSasEmojis();
        final numbers = emojis.isEmpty ? _safeSasNumbers() : const <int>[];
        final hasSymbols = emojis.isNotEmpty || numbers.isNotEmpty;
        final waiting = _request.state == KeyVerificationState.waitingSas;
        return [
          Text(
            context.l10n.sameEmojiHint,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          if (!hasSymbols)
            const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (emojis.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final emoji in emojis)
                  SizedBox(
                    width: 78,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          emoji.emoji,
                          style: DetTheme.emojiTextStyle(34, height: 1.15),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          emoji.name,
                          textAlign: TextAlign.center,
                          style: textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: context.det.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: context.det.line),
              ),
              child: Text(
                numbers.join('   '),
                textAlign: TextAlign.center,
                style: textTheme.titleLarge?.copyWith(
                  fontFamily: 'monospace',
                  letterSpacing: 1.5,
                ),
              ),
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
              onPressed: (!hasSymbols || _busy) ? null : _confirmSas,
              child: Text(context.l10n.theyMatch),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _busy ? null : _mismatch,
              child: Text(context.l10n.theyDiffer),
            ),
          ],
        ];

      case KeyVerificationState.done:
      case KeyVerificationState.showQRSuccess:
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
            _errorMessage(context),
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.close),
          ),
        ];

      case KeyVerificationState.confirmQRScan:
        return [
          Text(
            context.l10n.confirmQrScanHint,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _runAction(_request.acceptQRScanConfirmation),
            child: Text(context.l10n.theyMatch),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _busy ? null : _cancel,
            child: Text(context.l10n.cancel),
          ),
        ];
    }
  }
}
