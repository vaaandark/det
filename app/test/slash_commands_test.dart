import 'package:det/features/chat/composer_autocomplete.dart';
import 'package:det/features/chat/slash_commands.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('slash command parser', () {
    test('parses command name and arguments', () {
      final parsed = parseSlashCommand('/me waves hello');
      expect(parsed, isNotNull);
      expect(parsed!.name, 'me');
      expect(parsed.args, 'waves hello');

      final noArgs = parseSlashCommand('/LEAVE');
      expect(noArgs, isNotNull);
      expect(noArgs!.name, 'leave');
      expect(noArgs.args, isEmpty);
    });

    test('ignores normal text and escaped double slashes', () {
      expect(parseSlashCommand('hello /me'), isNull);
      expect(parseSlashCommand('//me literal'), isNull);
      expect(unescapeSlash('//me literal'), '/me literal');
      expect(unescapeSlash('hello'), 'hello');
    });
  });

  group('composer autocomplete detection', () {
    test('detects slash command only at message start without spaces', () {
      final t = detectAutocompleteTrigger('/sh', 3);
      expect(t, isNotNull);
      expect(t!.kind, AutocompleteTriggerKind.command);
      expect(t.query, 'sh');

      expect(detectAutocompleteTrigger('/shrug hi', 9), isNull);
      expect(detectAutocompleteTrigger('//sh', 4), isNull);
      expect(detectAutocompleteTrigger('hi /sh', 6), isNull);
    });

    test('detects @mention, #room, and :emoji tokens', () {
      final mention = detectAutocompleteTrigger('hello @ali', 10);
      expect(mention?.kind, AutocompleteTriggerKind.mention);
      expect(mention?.start, 6);
      expect(mention?.query, 'ali');

      final room = detectAutocompleteTrigger('see #gen', 8);
      expect(room?.kind, AutocompleteTriggerKind.room);
      expect(room?.query, 'gen');

      final emoji = detectAutocompleteTrigger('nice :smi', 9);
      expect(emoji?.kind, AutocompleteTriggerKind.emoji);
      expect(emoji?.query, 'smi');

      // Single colon alone should not pop up emoji autocomplete.
      expect(detectAutocompleteTrigger('time: ', 5), isNull);
      expect(detectAutocompleteTrigger('done :smile:', 12), isNull);
    });

    test('applyAutocomplete replaces only the triggered token range', () {
      const value = TextEditingValue(
        text: 'hello @ali world',
        selection: TextSelection.collapsed(offset: 10),
      );
      final trigger = detectAutocompleteTrigger(value.text, 10)!;
      final applied = applyAutocomplete(value, trigger, '@alice:example.org ');
      expect(applied.text, 'hello @alice:example.org  world');
      expect(applied.selection.baseOffset, 25);
    });
  });
}
