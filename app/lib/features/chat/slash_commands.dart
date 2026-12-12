import 'package:matrix/matrix.dart';

import '../../core/message_outbox.dart';
import '../../core/notifications.dart';
import '../../core/sliding_sync.dart';
import '../../l10n/app_localizations.dart';

class SlashCommandSpec {
  const SlashCommandSpec({
    required this.name,
    required this.usage,
    required this.summary,
  });

  final String name;
  final String usage;
  final String summary;
}

const List<SlashCommandSpec> kSlashCommands = [
  SlashCommandSpec(
    name: 'me',
    usage: '/me <action>',
    summary: 'Send an action emote',
  ),
  SlashCommandSpec(
    name: 'shrug',
    usage: '/shrug [message]',
    summary: 'Append shrug emoticon',
  ),
  SlashCommandSpec(
    name: 'tableflip',
    usage: '/tableflip [message]',
    summary: 'Append tableflip emoticon',
  ),
  SlashCommandSpec(
    name: 'unflip',
    usage: '/unflip [message]',
    summary: 'Append unflip emoticon',
  ),
  SlashCommandSpec(
    name: 'spoiler',
    usage: '/spoiler <text>',
    summary: 'Send hidden spoiler text',
  ),
  SlashCommandSpec(
    name: 'nick',
    usage: '/nick <name>',
    summary: 'Change your display name',
  ),
  SlashCommandSpec(
    name: 'topic',
    usage: '/topic <text>',
    summary: 'Set room topic',
  ),
  SlashCommandSpec(
    name: 'join',
    usage: '/join <#room:server>',
    summary: 'Join a room by alias or ID',
  ),
  SlashCommandSpec(
    name: 'invite',
    usage: '/invite <@user:server>',
    summary: 'Invite a user to this room',
  ),
  SlashCommandSpec(
    name: 'kick',
    usage: '/kick <@user:server> [reason]',
    summary: 'Remove a member from this room',
  ),
  SlashCommandSpec(
    name: 'ban',
    usage: '/ban <@user:server> [reason]',
    summary: 'Ban a member from this room',
  ),
  SlashCommandSpec(
    name: 'unban',
    usage: '/unban <@user:server>',
    summary: 'Unban a member from this room',
  ),
  SlashCommandSpec(
    name: 'ignore',
    usage: '/ignore <@user:server>',
    summary: 'Hide messages from a user',
  ),
  SlashCommandSpec(
    name: 'unignore',
    usage: '/unignore <@user:server>',
    summary: 'Stop ignoring a user',
  ),
  SlashCommandSpec(
    name: 'leave',
    usage: '/leave',
    summary: 'Leave the current room',
  ),
];

class ParsedSlashCommand {
  const ParsedSlashCommand({required this.name, required this.args});

  final String name;
  final String args;
}

/// Parses a leading `/command [args]` string.
/// Returns `null` if [input] is not a command or starts with `//` (escaped).
ParsedSlashCommand? parseSlashCommand(String input) {
  final trimmed = input.trim();
  if (!trimmed.startsWith('/') || trimmed.startsWith('//')) return null;
  if (trimmed.length < 2) return null;
  final space = trimmed.indexOf(RegExp(r'\s'));
  if (space < 0) {
    return ParsedSlashCommand(
      name: trimmed.substring(1).toLowerCase(),
      args: '',
    );
  }
  return ParsedSlashCommand(
    name: trimmed.substring(1, space).toLowerCase(),
    args: trimmed.substring(space).trim(),
  );
}

/// Strips one leading `/` when the user escapes a slash with `//...`.
String unescapeSlash(String input) {
  final trimmed = input.trim();
  return trimmed.startsWith('//') ? trimmed.substring(1) : trimmed;
}

class SlashCommandOutcome {
  const SlashCommandOutcome({this.message, this.leftRoom = false});

  final String? message;
  final bool leftRoom;
}

String _resolveUserId(Client client, String raw) {
  final target = raw.trim();
  if (target.startsWith('@')) return target;
  final domain = client.userID?.domain ?? '';
  return domain.isEmpty ? target : '@$target:$domain';
}

({String target, String? reason}) _splitTargetAndReason(String args) {
  final space = args.indexOf(RegExp(r'\s'));
  if (space < 0) return (target: args.trim(), reason: null);
  final reason = args.substring(space).trim();
  return (
    target: args.substring(0, space).trim(),
    reason: reason.isEmpty ? null : reason,
  );
}

/// Executes a parsed Matrix slash command inside [room].
Future<SlashCommandOutcome> executeSlashCommand({
  required Room room,
  required ParsedSlashCommand command,
  required AppLocalizations l10n,
  Event? replyTo,
}) async {
  final client = room.client;
  final args = command.args;

  switch (command.name) {
    case 'me':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/me <action>'));
      }
      await MessageOutbox.instance.sendText(
        room,
        args,
        msgtype: MessageTypes.Emote,
        inReplyTo: replyTo,
        parseCommands: false,
      );
      return const SlashCommandOutcome();

    case 'shrug':
      final body = args.isEmpty ? r'¯\_(ツ)_/¯' : '$args ¯\\_(ツ)_/¯';
      await MessageOutbox.instance.sendText(
        room,
        body,
        inReplyTo: replyTo,
        parseCommands: false,
      );
      return const SlashCommandOutcome();

    case 'tableflip':
      final body = args.isEmpty ? '(╯°□°)╯︵ ┻━┻' : '$args (╯°□°)╯︵ ┻━┻';
      await MessageOutbox.instance.sendText(
        room,
        body,
        inReplyTo: replyTo,
        parseCommands: false,
      );
      return const SlashCommandOutcome();

    case 'unflip':
      final body = args.isEmpty ? '┬─┬ノ( º _ ºノ)' : '$args ┬─┬ノ( º _ ºノ)';
      await MessageOutbox.instance.sendText(
        room,
        body,
        inReplyTo: replyTo,
        parseCommands: false,
      );
      return const SlashCommandOutcome();

    case 'spoiler':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/spoiler <text>'));
      }
      await MessageOutbox.instance.sendText(
        room,
        '||$args||',
        inReplyTo: replyTo,
        parseCommands: false,
      );
      return const SlashCommandOutcome();

    case 'nick':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/nick <name>'));
      }
      await client.setProfileField(client.userID!, 'displayname', {
        'displayname': args,
      });
      return SlashCommandOutcome(message: l10n.profileSaved);

    case 'topic':
      await room.setDescription(args);
      return SlashCommandOutcome(message: l10n.saved);

    case 'join':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/join <#room:server>'));
      }
      final roomId = await client.joinRoom(args.split(RegExp(r'\s')).first);
      await SlidingSyncController.syncOnce(client);
      DetNotifications.onOpenRoom?.call(roomId);
      return const SlashCommandOutcome();

    case 'invite':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/invite <@user:server>'));
      }
      final userId = _resolveUserId(client, args.split(RegExp(r'\s')).first);
      await room.invite(UserId(userId));
      return SlashCommandOutcome(message: l10n.inviteSent);

    case 'kick':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/kick <@user:server> [reason]'));
      }
      final parsed = _splitTargetAndReason(args);
      final userId = _resolveUserId(client, parsed.target);
      await client.kick(room.id, UserId(userId), reason: parsed.reason);
      return SlashCommandOutcome(message: l10n.commandDone);

    case 'ban':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/ban <@user:server> [reason]'));
      }
      final parsed = _splitTargetAndReason(args);
      final userId = _resolveUserId(client, parsed.target);
      await client.ban(room.id, UserId(userId), reason: parsed.reason);
      return SlashCommandOutcome(message: l10n.commandDone);

    case 'unban':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/unban <@user:server>'));
      }
      final userId = _resolveUserId(client, args.split(RegExp(r'\s')).first);
      await client.unban(room.id, UserId(userId));
      return SlashCommandOutcome(message: l10n.commandDone);

    case 'ignore':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/ignore <@user:server>'));
      }
      final userId = _resolveUserId(client, args.split(RegExp(r'\s')).first);
      await client.ignoreUser(UserId(userId));
      return SlashCommandOutcome(message: l10n.userIgnored);

    case 'unignore':
      if (args.isEmpty) {
        throw Exception(l10n.commandUsage('/unignore <@user:server>'));
      }
      final userId = _resolveUserId(client, args.split(RegExp(r'\s')).first);
      await client.unignoreUser(UserId(userId));
      return SlashCommandOutcome(message: l10n.userUnignored);

    case 'leave':
      await room.leave();
      return const SlashCommandOutcome(leftRoom: true);

    default:
      throw Exception(l10n.unknownCommand('/${command.name}'));
  }
}
