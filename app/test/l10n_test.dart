import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Set<String> _keys(String path) {
  final json =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  return json.keys.where((key) => !key.startsWith('@')).toSet();
}

void main() {
  test('every locale has the same message keys', () {
    final en = _keys('lib/l10n/app_en.arb');
    final zh = _keys('lib/l10n/app_zh.arb');

    expect(en.difference(zh), isEmpty, reason: 'missing in zh');
    expect(zh.difference(en), isEmpty, reason: 'missing in en');
  });

  test('placeholders survive translation', () {
    final en = jsonDecode(
      File('lib/l10n/app_en.arb').readAsStringSync(),
    ) as Map<String, dynamic>;
    final zh = jsonDecode(
      File('lib/l10n/app_zh.arb').readAsStringSync(),
    ) as Map<String, dynamic>;

    for (final entry in en.entries) {
      if (entry.key.startsWith('@') || entry.value is! String) continue;
      final placeholders = RegExp(r'\{(\w+)\}')
          .allMatches(entry.value as String);
      for (final match in placeholders) {
        final name = match.group(1);
        expect(
          (zh[entry.key] as String?)?.contains('{$name}'),
          isTrue,
          reason: '${entry.key} lost placeholder $name in zh',
        );
      }
    }
  });
}
