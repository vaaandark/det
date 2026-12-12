import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_updater.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/det_mark.dart';
import '../../ui/markdown_text.dart';
import '../../ui/theme.dart';

import '../../core/error_log.dart';

enum _UpdatePhase {
  idle,
  downloading,
  verifying,
  extracting,
  installing,
  restarting,
  savedDesktop,
  needsPermission,
  failed,
}

/// Interactive in-app update dialog displaying release notes, download progress,
/// SHA-256 verification status, Android APK install, and Windows/Linux
/// one-click extract-and-restart self-update.
class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.info,
    this.settings,
    this.canSelfUpdateOverride,
  });

  final AppUpdateInfo info;
  final AppSettings? settings;
  final bool? canSelfUpdateOverride;

  static Future<void> show(
    BuildContext context, {
    required AppUpdateInfo info,
    AppSettings? settings,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AppUpdateDialog(info: info, settings: settings),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _received = 0;
  int _total = 0;
  String? _savedPath;
  String? _downloadedApkPath;
  String? _errorMessage;
  bool _cancelled = false;
  bool _canSelfUpdateDesktop = false;
  bool _awaitingInstallPermission = false;

  AppUpdateInfo get _info => widget.info;

  bool get _canDirectDownload => !kIsWeb && _info.platformAsset != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final override = widget.canSelfUpdateOverride;
    if (override != null) {
      _canSelfUpdateDesktop = override;
    } else if (_canDirectDownload && AppUpdater.isDesktop) {
      AppUpdater.canSelfUpdateDesktop().then((ok) {
        if (mounted && ok != _canSelfUpdateDesktop) {
          setState(() => _canSelfUpdateDesktop = ok);
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingInstallPermission &&
        _downloadedApkPath != null) {
      _awaitingInstallPermission = false;
      unawaited(_installCachedApk());
    }
  }

  @override
  void didUpdateWidget(covariant AppUpdateDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.canSelfUpdateOverride != oldWidget.canSelfUpdateOverride &&
        widget.canSelfUpdateOverride != null) {
      _canSelfUpdateDesktop = widget.canSelfUpdateOverride!;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelled = true;
    super.dispose();
  }

  Future<void> _installCachedApk() async {
    final path = _downloadedApkPath;
    if (path == null || !mounted) return;
    setState(() {
      _phase = _UpdatePhase.installing;
      _errorMessage = null;
    });
    try {
      await AppUpdater.installAndroidApk(path);
      if (mounted) {
        setState(() => _phase = _UpdatePhase.idle);
      }
    } on InstallPermissionRequiredException {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.needsPermission);
    } catch (error) {
      if (!mounted) return;
      // Clear cached path if the file disappeared so the next tap re-downloads.
      _downloadedApkPath = null;
      setState(() {
        _phase = _UpdatePhase.failed;
        _errorMessage = '$error';
      });
    }
  }

  Future<void> _startDownload() async {
    if (!_canDirectDownload) {
      await _openReleasePage();
      return;
    }
    if (AppUpdater.isAndroid && _downloadedApkPath != null) {
      await _installCachedApk();
      return;
    }
    _cancelled = false;
    final selfUpdate = _canSelfUpdateDesktop && AppUpdater.isDesktop;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _received = 0;
      _total = _info.platformAsset?.size ?? 0;
      _errorMessage = null;
      _savedPath = null;
    });

    try {
      final downloaded = await AppUpdater.downloadAndVerify(
        _info,
        useTempDir: selfUpdate,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            if (total > 0) _total = total;
          });
        },
        onVerifying: () {
          if (!mounted) return;
          setState(() => _phase = _UpdatePhase.verifying);
        },
        isCancelled: () => _cancelled,
      );
      if (!mounted || _cancelled) return;

      if (AppUpdater.isAndroid) {
        _downloadedApkPath = downloaded.filePath;
        await _installCachedApk();
      } else if (selfUpdate) {
        await AppUpdater.installDesktopUpdateAndRestart(
          downloaded.filePath,
          onExtracting: () {
            if (mounted) setState(() => _phase = _UpdatePhase.extracting);
          },
          onRestarting: () {
            if (mounted) setState(() => _phase = _UpdatePhase.restarting);
          },
        );
      } else {
        setState(() {
          _phase = _UpdatePhase.savedDesktop;
          _savedPath = downloaded.filePath;
        });
      }
    } on InstallPermissionRequiredException {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.needsPermission);
    } on UpdateChecksumMismatchException {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.failed;
        _errorMessage = context.l10n.updateChecksumMismatch;
      });
    } catch (error) {
      if (!mounted || _cancelled) return;
      setState(() {
        _phase = _UpdatePhase.failed;
        _errorMessage = '$error';
      });
    }
  }

  Future<void> _openReleasePage() async {
    try {
      await launchUrl(_info.htmlUrl, mode: LaunchMode.externalApplication);
    } on Object catch (e, s) {
      DetErrorLog.warn('update_dialog:219', e, s);
    }
  }

  String _progressText() {
    if (_total > 0) {
      final pct = ((_received / _total) * 100).clamp(0, 100).toStringAsFixed(0);
      return '$pct% · ${AppUpdater.formatBytes(_received)} / ${AppUpdater.formatBytes(_total)}';
    }
    return AppUpdater.formatBytes(_received);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final assetSize = _info.platformAsset?.size ?? 0;
    final busy =
        _phase == _UpdatePhase.downloading ||
        _phase == _UpdatePhase.verifying ||
        _phase == _UpdatePhase.extracting ||
        _phase == _UpdatePhase.installing ||
        _phase == _UpdatePhase.restarting;

    return AlertDialog(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: palette.line),
      ),
      title: Row(
        children: [
          const DetMark(size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.updateAvailableTitle(_info.latestTag),
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  assetSize > 0
                      ? '${l10n.updateCurrentToLatest(_info.currentVersion, _info.latestTag)} · ${AppUpdater.formatBytes(assetSize)}'
                      : l10n.updateCurrentToLatest(
                          _info.currentVersion,
                          _info.latestTag,
                        ),
                  style: textTheme.labelSmall?.copyWith(color: palette.accent),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 340),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_info.releaseNotes.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.inkSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.line),
                  ),
                  child: MarkdownText(
                    text: _info.releaseNotes,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.text,
                      height: 1.45,
                    ),
                    linkColor: palette.secondary,
                    mentionColor: palette.accent,
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (_phase == _UpdatePhase.downloading) ...[
                LinearProgressIndicator(
                  value: _total > 0
                      ? (_received / _total).clamp(0.0, 1.0)
                      : null,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.updateDownloading(_progressText()),
                  style: textTheme.labelSmall,
                ),
              ] else if (_phase == _UpdatePhase.verifying) ...[
                LinearProgressIndicator(
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(l10n.updateVerifying, style: textTheme.labelSmall),
              ] else if (_phase == _UpdatePhase.extracting) ...[
                LinearProgressIndicator(
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(l10n.updateExtracting, style: textTheme.labelSmall),
              ] else if (_phase == _UpdatePhase.installing) ...[
                LinearProgressIndicator(
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(l10n.updateInstalling, style: textTheme.labelSmall),
              ] else if (_phase == _UpdatePhase.restarting) ...[
                LinearProgressIndicator(
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(l10n.updateRestarting, style: textTheme.labelSmall),
              ] else if (_phase == _UpdatePhase.needsPermission) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: palette.accent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.updateInstallPermissionTitle,
                        style: textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.updateInstallPermissionBody,
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ] else if (_phase == _UpdatePhase.savedDesktop &&
                  _savedPath != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: palette.accent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: SelectableText(
                    l10n.updateSavedTo(_savedPath!),
                    style: textTheme.bodySmall,
                  ),
                ),
              ] else if (_phase == _UpdatePhase.failed &&
                  _errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.danger.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: palette.danger.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: textTheme.bodySmall?.copyWith(color: palette.danger),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (!busy && widget.settings != null)
          TextButton(
            onPressed: () {
              widget.settings?.setSkippedUpdateTag(_info.latestTag);
              Navigator.pop(context);
            },
            child: Text(l10n.updateSkipVersion),
          ),
        if (_phase != _UpdatePhase.restarting)
          TextButton(
            onPressed: () {
              _cancelled = true;
              Navigator.pop(context);
            },
            child: Text(busy ? l10n.cancel : l10n.updateLater),
          ),
        if (_phase == _UpdatePhase.savedDesktop && _savedPath != null)
          FilledButton(
            onPressed: () => AppUpdater.revealDownloadedFile(_savedPath!),
            child: Text(l10n.updateOpenFolder),
          )
        else if (_phase == _UpdatePhase.needsPermission)
          FilledButton(
            onPressed: () async {
              _awaitingInstallPermission = true;
              await AppUpdater.openInstallUnknownAppsSettings();
              if (mounted && _phase == _UpdatePhase.needsPermission) {
                setState(() => _phase = _UpdatePhase.idle);
              }
            },
            child: Text(l10n.updateOpenSettings),
          )
        else if (!busy)
          FilledButton(
            onPressed: _startDownload,
            child: Text(
              AppUpdater.isAndroid
                  ? l10n.updateNowInstall
                  : (_canDirectDownload && _canSelfUpdateDesktop)
                  ? l10n.updateAndRestart
                  : _canDirectDownload
                  ? l10n.updateDownloadPackage
                  : l10n.updateOpenReleasePage,
            ),
          ),
      ],
    );
  }
}
