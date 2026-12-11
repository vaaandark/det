import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../core/notifications.dart';
import '../../l10n/l10n.dart';
import '../../ui/adaptive_overlay.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../settings/verification_page.dart';

/// Shows a member profile & E2EE verification sheet with live device key
/// status, cross-user SAS verification, DM shortcut, and ignore toggle.
Future<void> showMemberProfileSheet({
  required BuildContext context,
  required Room room,
  required User member,
  VoidCallback? onChanged,
}) {
  return showAdaptiveSheet<void>(
    context: context,
    desktopMaxWidth: 400,
    builder: (sheet) =>
        _MemberProfileSheet(room: room, member: member, onChanged: onChanged),
  );
}

class _MemberProfileSheet extends StatefulWidget {
  const _MemberProfileSheet({
    required this.room,
    required this.member,
    this.onChanged,
  });

  final Room room;
  final User member;
  final VoidCallback? onChanged;

  @override
  State<_MemberProfileSheet> createState() => _MemberProfileSheetState();
}

class _MemberProfileSheetState extends State<_MemberProfileSheet> {
  bool _loadingKeys = false;
  bool _busy = false;

  Client get _client => widget.room.client;
  User get _member => widget.member;
  bool get _isSelf => _member.id == _client.userID;

  @override
  void initState() {
    super.initState();
    _refreshKeys();
  }

  Future<void> _refreshKeys() async {
    if (_client.encryption == null) return;
    setState(() => _loadingKeys = true);
    try {
      await _client.updateUserDeviceKeys(additionalUsers: {_member.id});
    } catch (_) {
      // Best-effort refresh; cached keys still render below.
    } finally {
      if (mounted) setState(() => _loadingKeys = false);
    }
  }

  Future<void> _verifyUser() async {
    if (_busy || _client.encryption == null) return;
    setState(() => _busy = true);
    try {
      await _client.updateUserDeviceKeys(additionalUsers: {_member.id});
      final keys = _client.userDeviceKeys[_member.id];
      if (keys == null) {
        throw Exception('No device keys available for ${_member.id}');
      }
      final verification = await keys.startVerification();
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pop();
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => VerificationPage(request: verification),
        ),
      );
      widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startDm() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final dmId = await _client.startDirectChat(_member.id);
      await _client.oneShotSync();
      if (!mounted) return;
      Navigator.pop(context);
      DetNotifications.onOpenRoom?.call(dmId.toString());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleIgnore() async {
    if (_busy) return;
    final ignored = _client.ignoredUsers.contains(_member.id);
    setState(() => _busy = true);
    try {
      if (ignored) {
        await _client.unignoreUser(_member.id);
      } else {
        await _client.ignoreUser(_member.id);
      }
      await _client.oneShotSync();
      if (!mounted) return;
      widget.onChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ignored ? context.l10n.userUnignored : context.l10n.userIgnored,
          ),
        ),
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.det;
    final textTheme = Theme.of(context).textTheme;
    final name = _member.calcDisplayname();
    final ignored = _client.ignoredUsers.contains(_member.id);
    final keys = _client.userDeviceKeys[_member.id];
    final verifiedStatus = keys?.verified ?? UserVerifiedStatus.unknown;
    final isVerified = verifiedStatus == UserVerifiedStatus.verified;
    final deviceCount = keys?.deviceKeys.length ?? 0;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, isDesktopUi(context) ? 18 : 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                UserAvatar(
                  client: _client,
                  userId: _member.id,
                  displayName: name,
                  avatarUrl: _member.avatarUrl,
                  size: 52,
                  radius: 14,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      InkWell(
                        onTap: () async {
                          HapticFeedback.selectionClick();
                          final messenger = ScaffoldMessenger.of(context);
                          final copiedText = context.l10n.copied;
                          await Clipboard.setData(
                            ClipboardData(text: _member.id),
                          );
                          messenger.showSnackBar(
                            SnackBar(content: Text(copiedText)),
                          );
                        },
                        child: Text(
                          _member.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (isDesktopUi(context))
                  IconButton(
                    tooltip: context.l10n.close,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 18),
                    color: palette.textDim,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (_client.encryption != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.inkSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.line),
                ),
                child: Row(
                  children: [
                    Icon(
                      isVerified
                          ? Icons.verified_user_outlined
                          : Icons.shield_outlined,
                      size: 18,
                      color: isVerified ? palette.accent : palette.textDim,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isVerified
                                ? context.l10n.userVerified
                                : context.l10n.userUnverified,
                            style: textTheme.labelLarge?.copyWith(
                              color: isVerified ? palette.accent : palette.text,
                            ),
                          ),
                          if (deviceCount > 0)
                            Text(
                              context.l10n.userDevicesCount(deviceCount),
                              style: textTheme.labelSmall,
                            ),
                        ],
                      ),
                    ),
                    if (_loadingKeys)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
              ),
            ],
            if (!_isSelf) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: palette.line),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(Icons.chat_bubble_outline, color: palette.accent),
                title: Text(context.l10n.startDirectChat),
                enabled: !_busy,
                onTap: _startDm,
              ),
              if (_client.encryption != null)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(
                    Icons.verified_user_outlined,
                    color: palette.accent,
                  ),
                  title: Text(context.l10n.verifyUser),
                  enabled: !_busy,
                  onTap: _verifyUser,
                ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(Icons.person_off_outlined, color: palette.danger),
                title: Text(
                  ignored ? context.l10n.unignoreUser : context.l10n.ignoreUser,
                ),
                enabled: !_busy,
                onTap: _toggleIgnore,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
