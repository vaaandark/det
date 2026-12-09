import 'dart:convert';

import 'package:det/core/accounts.dart';
import 'package:det/core/det_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('account json round-trip', () {
    const account = Account(
      id: 'a1',
      userId: '@alice:example.org',
      homeserver: 'https://matrix.example.org',
    );
    final restored = Account.fromJson(account.toJson());
    expect(restored.id, account.id);
    expect(restored.userId, account.userId);
    expect(restored.homeserver, account.homeserver);
    expect(restored.registered, isTrue);
  });

  test('manager upsert, switch and remove', () {
    final manager = AccountManager(accounts: []);
    const alice = Account(id: 'a1', userId: '@alice:a', homeserver: 'a');
    const bob = Account(id: 'a2', userId: '@bob:b', homeserver: 'b');

    manager.upsert(alice);
    manager.upsert(bob);
    expect(manager.accounts, hasLength(2));
    expect(manager.activeId, 'a2');

    expect(manager.byId('a1')?.userId, alice.userId);
    expect(manager.byId('missing'), isNull);

    // Re-upserting the same id replaces instead of duplicating.
    manager.upsert(
      const Account(id: 'a1', userId: '@alice:a', homeserver: 'new'),
    );
    expect(manager.accounts, hasLength(2));
    expect(manager.byId('a1')?.homeserver, 'new');

    manager.remove('a2');
    expect(manager.accounts, hasLength(1));
    expect(manager.activeId, 'a1');

    manager.remove('a1');
    expect(manager.accounts, isEmpty);
    expect(manager.activeId, isNull);
  });

  test('new ids are distinct', () {
    final manager = AccountManager(accounts: []);
    expect(manager.newId(), isNot(manager.newId()));
  });

  test('each account uses an isolated sqlite database name', () {
    expect(DetClient.databaseNameFor('default'), 'det');
    expect(DetClient.databaseNameFor('a123'), 'det_a123');
    expect(
      DetClient.databaseNameFor('a123'),
      isNot(DetClient.databaseNameFor('a456')),
    );
  });

  test(
    'load() heals duplicate userId+homeserver entries and keeps default',
    () async {
      SharedPreferences.setMockInitialValues({
        'accounts.v1': jsonEncode([
          {
            'id': 'default',
            'userId': '@alice:example.org',
            'homeserver': 'https://matrix.example.org',
          },
          {
            'id': 'a1',
            'userId': '@alice:example.org',
            'homeserver': 'https://matrix.example.org',
          },
          {
            'id': 'a2',
            'userId': '@alice:example.org',
            'homeserver': 'https://matrix.example.org',
          },
        ]),
        'accounts.active': 'a2',
      });

      final manager = await AccountManager.load();
      expect(manager.accounts, hasLength(1));
      expect(manager.accounts.single.id, 'default');
      expect(manager.activeId, 'default');
    },
  );
}
