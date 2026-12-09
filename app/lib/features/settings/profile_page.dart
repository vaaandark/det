import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.client});

  final Client client;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  CachedProfileInformation? _profile;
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
      final profile = await _client.getUserProfile(_client.userID!);
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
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
    final XFile? picked;
    try {
      picked = await openFile();
    } catch (_) {
      return;
    }
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    final file = await MatrixImageFile.create(
      bytes: bytes,
      name: picked.name,
      mimeType: picked.mimeType,
    );
    await _save(() => _client.setAvatar(file));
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
                child: ListView(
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
                                right: 0,
                                bottom: 0,
                                child: IconButton.filled(
                                  onPressed: _busy ? null : _changeAvatar,
                                  tooltip: context.l10n.changeAvatar,
                                  style: IconButton.styleFrom(
                                    backgroundColor: palette.accent,
                                    foregroundColor: palette.accentInk,
                                    minimumSize: const Size(32, 32),
                                  ),
                                  icon: const Icon(
                                    Icons.photo_camera_outlined,
                                    size: 16,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text(_name, style: textTheme.titleLarge),
                          const SizedBox(height: 4),
                          SelectableText(userId, style: textTheme.labelSmall),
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
                    Container(
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: palette.line),
                      ),
                      child: ListTile(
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
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
