import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/qr_code.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';
import '../chat/photo_picker.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.client});

  final Client client;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  CachedProfileInformation? _profile;
  List<ThirdPartyIdentifier> _threePids = const [];
  bool _loading = true;
  bool _busy = false;

  Client get _client => widget.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _client.getUserProfile(_client.userID!),
        _client.getAccount3PIDs().catchError((_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0] as CachedProfileInformation?;
        _threePids = (results[1] as List<ThirdPartyIdentifier>?) ?? const [];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _removeThreePid(ThirdPartyIdentifier item) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _client.delete3pidFromAccount(item.address, item.medium);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.contactAddressRemoved)),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _name {
    final name = _profile?.displayname?.trim();
    if (name != null && name.isNotEmpty) return name;
    return _client.userID?.localpart ?? _client.userID ?? '';
  }

  Future<void> _editName() async {
    final controller = TextEditingController(text: _name);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.displayName),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: context.l10n.displayName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    final name = value?.trim() ?? '';
    if (name.isEmpty || name == _name) return;
    await _save(
      () => _client.setProfileField(_client.userID!, 'displayname', {
        'displayname': name,
      }),
    );
  }

  Future<void> _changeAvatar() async {
    final PickedPhoto? picked;
    try {
      picked = await pickSinglePhoto();
    } catch (_) {
      return;
    }
    if (picked == null) return;
    final file = MatrixImageFile(
      bytes: picked.bytes,
      name: picked.name,
      mimeType: picked.mimeType,
    );
    await _save(() => _client.setAvatar(file));
  }

  Future<void> _changePassword() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    var logoutOthers = false;
    String? errorText;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(dialogContext.l10n.changePassword),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: current,
                    obscureText: true,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: dialogContext.l10n.currentPassword,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: next,
                    obscureText: true,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: dialogContext.l10n.newPassword,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirm,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: dialogContext.l10n.confirmPassword,
                      errorText: errorText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: logoutOthers,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      dialogContext.l10n.logoutOtherDevices,
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                    onChanged: (v) =>
                        setDialogState(() => logoutOthers = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(dialogContext.l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (current.text.isEmpty || next.text.isEmpty) return;
                if (next.text != confirm.text) {
                  setDialogState(
                    () => errorText = dialogContext.l10n.passwordsDoNotMatch,
                  );
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: Text(dialogContext.l10n.save),
            ),
          ],
        ),
      ),
    );
    final oldPassword = current.text;
    final newPassword = next.text;
    disposeControllerLater(current);
    disposeControllerLater(next);
    disposeControllerLater(confirm);
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await _client.changePassword(
        newPassword,
        oldPassword: oldPassword,
        logoutDevices: logoutOthers,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.passwordChanged)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.passwordChangeFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deactivateAccount() async {
    final userId = _client.userID;
    if (userId == null) return;
    final passwordCtrl = TextEditingController();
    var erase = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(dialogContext.l10n.deactivateAccountTitle),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dialogContext.l10n.deactivateAccountBody(userId),
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordCtrl,
                  obscureText: true,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: dialogContext.l10n.currentPassword,
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: erase,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    dialogContext.l10n.eraseAccountData,
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                  onChanged: (v) => setDialogState(() => erase = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(dialogContext.l10n.cancel),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: dialogContext.det.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                if (passwordCtrl.text.isEmpty) return;
                Navigator.pop(dialogContext, true);
              },
              child: Text(dialogContext.l10n.deactivateAccount),
            ),
          ],
        ),
      ),
    );
    final password = passwordCtrl.text;
    disposeControllerLater(passwordCtrl);
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      try {
        await _client.deactivateAccount(
          erase: erase,
          auth: AuthenticationPassword(
            identifier: AuthenticationUserIdentifier(user: userId),
            password: password,
          ),
        );
      } on MatrixException catch (err) {
        if (!err.requireAdditionalAuthentication || err.session == null) {
          rethrow;
        }
        await _client.deactivateAccount(
          erase: erase,
          auth: AuthenticationPassword(
            identifier: AuthenticationUserIdentifier(user: userId),
            password: password,
            session: err.session,
          ),
        );
      }
      await _client.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.accountDeactivated)));
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.profileSaved)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.profileSaveFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.det;
    final userId = _client.userID ?? '';

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.profile),
        actions: [
          if (userId.isNotEmpty)
            IconButton(
              onPressed: () => showQrCodeSheet(
                context: context,
                title: _name,
                subtitle: context.l10n.profileQrSubtitle,
                link: 'https://matrix.to/#/${Uri.encodeComponent(userId)}',
              ),
              tooltip: context.l10n.qrCode,
              icon: const Icon(Icons.qr_code_2, size: 22),
            ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
      ),
      body: _loading
          ? const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: palette.line),
                        ),
                        child: Column(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                UserAvatar(
                                  client: _client,
                                  userId: userId,
                                  displayName: _name,
                                  avatarUrl: _profile?.avatarUrl,
                                  size: 88,
                                  radius: 24,
                                ),
                                Positioned(
                                  right: -4,
                                  bottom: -4,
                                  child: Tooltip(
                                    message: context.l10n.changeAvatar,
                                    child: Material(
                                      color: palette.accent,
                                      shape: CircleBorder(
                                        side: BorderSide(
                                          color: palette.surface,
                                          width: 2.5,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: _busy ? null : _changeAvatar,
                                        child: SizedBox(
                                          width: 30,
                                          height: 30,
                                          child: Icon(
                                            Icons.photo_camera_outlined,
                                            size: 15,
                                            color: palette.accentInk,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Text(_name, style: textTheme.titleLarge),
                            const SizedBox(height: 4),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: userId.isEmpty
                                  ? null
                                  : () async {
                                      HapticFeedback.selectionClick();
                                      await Clipboard.setData(
                                        ClipboardData(text: userId),
                                      );
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(context.l10n.copied),
                                        ),
                                      );
                                    },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        userId,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelSmall,
                                      ),
                                    ),
                                    if (userId.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.copy_rounded,
                                        size: 12,
                                        color: palette.textDim,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            if (_client.deviceID != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                _client.deviceID!,
                                style: textTheme.labelSmall?.copyWith(
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: palette.line),
                        ),
                        child: Column(
                          children: [
                            ListTile(
                              leading: Icon(
                                Icons.badge_outlined,
                                color: palette.accent,
                              ),
                              title: Text(context.l10n.displayName),
                              subtitle: Text(_name),
                              trailing: Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: palette.textDim,
                              ),
                              onTap: _busy ? null : _editName,
                            ),
                            Divider(height: 1, color: palette.line),
                            ListTile(
                              leading: Icon(
                                Icons.password_outlined,
                                color: palette.accent,
                              ),
                              title: Text(context.l10n.changePassword),
                              trailing: Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: palette.textDim,
                              ),
                              onTap: _busy ? null : _changePassword,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          context.l10n.contactAddresses,
                          style: textTheme.titleSmall,
                        ),
                      ),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: palette.line),
                        ),
                        child: _threePids.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  context.l10n.noContactAddresses,
                                  style: textTheme.bodySmall,
                                ),
                              )
                            : Column(
                                children: [
                                  for (
                                    var i = 0;
                                    i < _threePids.length;
                                    i++
                                  ) ...[
                                    if (i > 0)
                                      Divider(height: 1, color: palette.line),
                                    ListTile(
                                      leading: Icon(
                                        _threePids[i].medium ==
                                                ThirdPartyIdentifierMedium.email
                                            ? Icons.email_outlined
                                            : Icons.phone_outlined,
                                        size: 19,
                                        color: palette.accent,
                                      ),
                                      title: Text(_threePids[i].address),
                                      subtitle: Text(_threePids[i].medium.name),
                                      trailing: IconButton(
                                        tooltip:
                                            context.l10n.removeContactAddress,
                                        icon: Icon(
                                          Icons.link_off,
                                          size: 18,
                                          color: palette.danger,
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _removeThreePid(
                                                _threePids[i],
                                              ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      const SizedBox(height: 16),
                      Material(
                        color: palette.surface,
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: palette.danger.withValues(alpha: 0.35),
                          ),
                        ),
                        child: ListTile(
                          leading: Icon(
                            Icons.delete_forever_outlined,
                            color: palette.danger,
                          ),
                          title: Text(
                            context.l10n.deactivateAccount,
                            style: TextStyle(color: palette.danger),
                          ),
                          onTap: _busy ? null : _deactivateAccount,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
