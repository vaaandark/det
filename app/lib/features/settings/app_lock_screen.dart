import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_lock.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/controllers.dart';
import '../../ui/det_mark.dart';
import '../../ui/theme.dart';
import '../../ui/toast.dart';

/// Wraps the application tree and renders a full-screen PIN / Biometric lock
/// screen whenever [AppLockService.instance] is locked.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLockService.instance.ensureLoaded();
    AppLockService.instance.addListener(_onLockChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppLockService.instance.removeListener(_onLockChanged);
    super.dispose();
  }

  void _onLockChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      AppLockService.instance.onAppBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      AppLockService.instance.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = AppLockService.instance.locked;
    return Stack(
      children: [
        widget.child,
        if (locked) const Positioned.fill(child: _PinUnlockOverlay()),
      ],
    );
  }
}

class _PinUnlockOverlay extends StatefulWidget {
  const _PinUnlockOverlay();

  @override
  State<_PinUnlockOverlay> createState() => _PinUnlockOverlayState();
}

class _PinUnlockOverlayState extends State<_PinUnlockOverlay> {
  final FocusNode _keyFocus = FocusNode();
  String _pin = '';
  bool _error = false;
  bool _biometricAvailable = false;
  bool _promptedOnce = false;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _checkBiometrics();
    _syncCooldownTimer();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _keyFocus.dispose();
    super.dispose();
  }

  void _syncCooldownTimer() {
    _cooldownTimer?.cancel();
    if (!AppLockService.instance.isLockedOut()) return;
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (!AppLockService.instance.isLockedOut()) {
        timer.cancel();
      }
      setState(() {});
    });
  }

  Future<void> _checkBiometrics() async {
    final service = AppLockService.instance;
    if (!service.biometricsEnabled) return;
    final available = await service.canAuthenticateBiometrics();
    if (!mounted) return;
    setState(() => _biometricAvailable = available);
    if (available && !_promptedOnce) {
      _promptedOnce = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _triggerBiometrics();
      });
    }
  }

  Future<void> _triggerBiometrics() async {
    await AppLockService.instance.authenticateBiometrics(
      title: context.l10n.appLockBiometricPrompt,
      cancelLabel: context.l10n.cancel,
    );
  }

  void _addDigit(String digit) {
    if (_pin.length >= 6 || AppLockService.instance.isLockedOut()) return;
    HapticFeedback.selectionClick();
    final next = '$_pin$digit';
    setState(() {
      _pin = next;
      _error = false;
    });
    if (next.length >= 4 &&
        AppLockService.instance.unlockWithPin(
          next,
          recordFailure: next.length == 6,
        )) {
      HapticFeedback.lightImpact();
      return;
    }
    if (next.length == 6) {
      HapticFeedback.heavyImpact();
      _syncCooldownTimer();
      setState(() {
        _error = true;
        _pin = '';
      });
    }
  }

  void _backspace() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = false;
    });
  }

  void _submit() {
    if (_pin.length < 4 || AppLockService.instance.isLockedOut()) return;
    if (!AppLockService.instance.unlockWithPin(_pin)) {
      HapticFeedback.heavyImpact();
      _syncCooldownTimer();
      setState(() {
        _error = true;
        _pin = '';
      });
    } else {
      HapticFeedback.lightImpact();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: palette.ink,
      child: KeyboardListener(
        focusNode: _keyFocus,
        autofocus: true,
        onKeyEvent: (event) {
          if (event is! KeyDownEvent) return;
          final char = event.character;
          if (char != null && RegExp(r'^[0-9]$').hasMatch(char)) {
            _addDigit(char);
          } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
            _backspace();
          } else if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) {
            _submit();
          }
        },
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const DetMark(size: 52),
                    const SizedBox(height: 16),
                    Text(
                      context.l10n.appLockEnterPin,
                      style: textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    _PinDots(length: _pin.length, error: _error),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 20,
                      child: () {
                        final remaining = AppLockService.instance
                            .remainingLockout();
                        if (remaining > Duration.zero) {
                          return Text(
                            '${context.l10n.appLockWrongPin} (${remaining.inSeconds + 1}s)',
                            style: textTheme.labelSmall?.copyWith(
                              color: palette.danger,
                            ),
                          );
                        }
                        if (_error) {
                          return Text(
                            context.l10n.appLockWrongPin,
                            style: textTheme.labelSmall?.copyWith(
                              color: palette.danger,
                            ),
                          );
                        }
                        return null;
                      }(),
                    ),
                    const SizedBox(height: 14),
                    _NumericPad(
                      onDigit: _addDigit,
                      onBackspace: _backspace,
                      leadingAction: _biometricAvailable
                          ? IconButton(
                              onPressed: _triggerBiometrics,
                              tooltip: context.l10n.appLockUseBiometrics,
                              icon: Icon(
                                Icons.fingerprint,
                                size: 28,
                                color: palette.accent,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(height: 14),
                    Visibility(
                      visible: _pin.length >= 4,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: FilledButton(
                        onPressed: _pin.length >= 4 ? _submit : null,
                        child: Text(context.l10n.ok),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the App Lock configuration sheet (PIN setup/change/disable,
/// biometrics toggle, auto-lock timeout).
Future<void> showAppLockSettingsSheet(BuildContext context) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 420,
    showDragHandle: true,
    builder: (_) => const _AppLockSettingsSheet(),
  );
}

class _AppLockSettingsSheet extends StatefulWidget {
  const _AppLockSettingsSheet();

  @override
  State<_AppLockSettingsSheet> createState() => _AppLockSettingsSheetState();
}

class _AppLockSettingsSheetState extends State<_AppLockSettingsSheet> {
  bool _canBiometrics = false;

  @override
  void initState() {
    super.initState();
    AppLockService.instance.canAuthenticateBiometrics().then((ok) {
      if (mounted) setState(() => _canBiometrics = ok);
    });
  }

  Future<bool> _verifyCurrentPin() async {
    final pin = await _promptPinDialog(
      context,
      title: context.l10n.appLockEnterPin,
    );
    if (pin == null) return false;
    if (!AppLockService.instance.verifyPin(pin)) {
      if (mounted) {
        DetToast.show(context, context.l10n.appLockWrongPin);
      }
      return false;
    }
    return true;
  }

  Future<void> _setupOrChangePin({required bool changing}) async {
    if (changing) {
      final verified = await _verifyCurrentPin();
      if (!verified || !mounted) return;
    }
    final first = await _promptPinDialog(
      context,
      title: context.l10n.appLockCreatePin,
    );
    if (first == null || !mounted) return;
    final confirm = await _promptPinDialog(
      context,
      title: context.l10n.appLockConfirmPin,
    );
    if (confirm == null || !mounted) return;
    if (first != confirm) {
      DetToast.show(context, context.l10n.appLockPinMismatch);
      return;
    }
    await AppLockService.instance.setPin(first);
    if (mounted) setState(() {});
  }

  Future<void> _disableLock() async {
    final verified = await _verifyCurrentPin();
    if (!verified || !mounted) return;
    await AppLockService.instance.disable();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final service = AppLockService.instance;
    final enabled = service.enabled;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, isDesktopUi(context) ? 16 : 4, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.l10n.appLock, style: textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(context.l10n.appLockSubtitle, style: textTheme.bodySmall),
            const SizedBox(height: 16),
            if (!enabled)
              FilledButton.icon(
                onPressed: () => _setupOrChangePin(changing: false),
                icon: const Icon(Icons.lock_outline, size: 18),
                label: Text(context.l10n.appLockSetPin),
              )
            else ...[
              if (_canBiometrics)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.appLockBiometrics),
                  value: service.biometricsEnabled,
                  onChanged: (value) async {
                    await service.setBiometricsEnabled(value);
                    if (mounted) setState(() {});
                  },
                ),
              const SizedBox(height: 4),
              Text(context.l10n.appLockTimeout, style: textTheme.labelSmall),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 6),
                  ),
                  textStyle: WidgetStatePropertyAll(
                    textTheme.labelMedium?.copyWith(fontSize: 12.5),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text(
                      context.l10n.appLockImmediate,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 60,
                    label: Text(
                      context.l10n.appLock1Min,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 300,
                    label: Text(
                      context.l10n.appLock5Min,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {service.timeoutSeconds},
                onSelectionChanged: (values) async {
                  await service.setTimeoutSeconds(values.first);
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => _setupOrChangePin(changing: true),
                icon: const Icon(Icons.pin_outlined, size: 17),
                label: Text(context.l10n.appLockChangePin),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _disableLock,
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.danger,
                  side: BorderSide(
                    color: palette.danger.withValues(alpha: 0.45),
                  ),
                ),
                icon: const Icon(Icons.lock_open_outlined, size: 17),
                label: Text(context.l10n.appLockDisable),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<String?> _promptPinDialog(
  BuildContext context, {
  required String title,
}) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onSubmitted: (value) {
          if (value.length >= 4) Navigator.pop(dialog, value);
        },
        decoration: const InputDecoration(hintText: '••••'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(dialog.l10n.cancel),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, value, _) => FilledButton(
            onPressed: value.text.length >= 4
                ? () => Navigator.pop(dialog, value.text)
                : null,
            child: Text(dialog.l10n.ok),
          ),
        ),
      ],
    ),
  );
  disposeControllerLater(controller);
  return result;
}

class _PinDots extends StatelessWidget {
  const _PinDots({required this.length, required this.error});

  final int length;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 6; i++)
          Container(
            width: 13,
            height: 13,
            margin: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < length
                  ? (error ? palette.danger : palette.accent)
                  : Colors.transparent,
              border: Border.all(
                color: error
                    ? palette.danger
                    : i < length
                    ? palette.accent
                    : palette.line,
                width: 1.6,
              ),
            ),
          ),
      ],
    );
  }
}

class _NumericPad extends StatelessWidget {
  const _NumericPad({
    required this.onDigit,
    required this.onBackspace,
    this.leadingAction,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final Widget? leadingAction;

  Widget _digitButton(BuildContext context, String digit) {
    final palette = context.det;
    return Material(
      color: palette.surface,
      shape: CircleBorder(side: BorderSide(color: palette.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onDigit(digit),
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 64,
          height: 64,
          child: Center(
            child: Text(
              digit,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ]) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [for (final digit in row) _digitButton(context, digit)],
          ),
          const SizedBox(height: 12),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            SizedBox(
              width: 64,
              height: 64,
              child: Center(child: leadingAction),
            ),
            _digitButton(context, '0'),
            SizedBox(
              width: 64,
              height: 64,
              child: Center(
                child: IconButton(
                  tooltip: context.l10n.backspace,
                  onPressed: onBackspace,
                  icon: Icon(
                    Icons.backspace_outlined,
                    size: 22,
                    color: palette.textDim,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
