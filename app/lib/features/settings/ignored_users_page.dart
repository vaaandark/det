import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/l10n.dart';
import '../../ui/controllers.dart';
import '../../ui/room_avatar.dart';
import '../../ui/theme.dart';

/// Displays and edits the account's `m.ignored_user_list`.
class IgnoredUsersPage extends StatefulWidget {
  const IgnoredUsersPage({super.key, required this.client});

  final Client client;

  @override
  State<IgnoredUsersPage> createState() => _IgnoredUsersPageState();
}

class _IgnoredUsersPageState extends State<IgnoredUsersPage> {
  bool _busy = false;

  Future<void> _add() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.ignoreUser),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
          decoration: InputDecoration(hintText: context.l10n.inviteUserHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(context.l10n.ignoreUser),
          ),
        ],
      ),
    );
    disposeControllerLater(controller);
    var target = value ?? '';
    if (target.isEmpty) return;
    if (!target.startsWith('@')) {
      final domain = widget.client.userID?.domain ?? '';
      if (domain.isNotEmpty) target = '@$target:$domain';
    }
    setState(() => _busy = true);
    try {
      await widget.client.ignoreUser(UserId(target));
      await widget.client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.userIgnored)));
      setState(() {});
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.actionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(UserId userId) async {
    setState(() => _busy = true);
    try {
      await widget.client.unignoreUser(userId);
      await widget.client.oneShotSync();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.userUnignored)));
      setState(() {});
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
    final ignored = widget.client.ignoredUsers..sort();

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.ignoredUsers),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: palette.line),
        ),
        actions: [
          IconButton(
            onPressed: _busy ? null : _add,
            tooltip: context.l10n.ignoreUser,
            icon: const Icon(Icons.person_off_outlined, size: 20),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: RefreshIndicator(
            onRefresh: () async {
              await widget.client.oneShotSync().catchError((_) {});
              if (mounted) setState(() {});
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
              children: [
                Text(context.l10n.ignoredUsersHint, style: textTheme.bodySmall),
                const SizedBox(height: 14),
                if (ignored.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.line),
                    ),
                    child: Center(
                      child: Text(
                        context.l10n.noIgnoredUsers,
                        style: textTheme.bodySmall,
                      ),
                    ),
                  )
                else
                  Material(
                    color: palette.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.line),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < ignored.length; i++) ...[
                            if (i > 0) Divider(height: 1, color: palette.line),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: UserAvatar(
                                client: widget.client,
                                userId: ignored[i],
                                displayName: ignored[i].replaceFirst('@', ''),
                                size: 36,
                                radius: 10,
                              ),
                              title: Text(
                                ignored[i],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _remove(ignored[i]),
                                child: Text(context.l10n.unignoreUser),
                              ),
                            ),
                          ],
                        ],
                      ),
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
