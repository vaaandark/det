import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'error_log.dart';

class Account {
  const Account({
    required this.id,
    required this.userId,
    required this.homeserver,
  });

  final String id;
  final String userId;
  final String homeserver;

  bool get registered => userId.isNotEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'userId': userId,
    'homeserver': homeserver,
  };

  factory Account.fromJson(Map<String, Object?> json) => Account(
    id: json['id'] as String,
    userId: json['userId'] as String? ?? '',
    homeserver: json['homeserver'] as String? ?? '',
  );
}

/// Persists the list of local sessions. Each account gets its own SDK database
/// (see [DetClient]), so switching is just opening a different client.
class AccountManager {
  AccountManager({required this.accounts, this.activeId});

  final List<Account> accounts;
  String? activeId;

  static const String _accountsKey = 'accounts.v1';
  static const String _activeKey = 'accounts.active';

  static Future<AccountManager> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_accountsKey);
      final accounts = <Account>[];
      if (raw != null) {
        for (final item in jsonDecode(raw) as List<Object?>) {
          if (item is Map) {
            accounts.add(Account.fromJson(Map<String, Object?>.from(item)));
          }
        }
      }
      final manager = AccountManager(
        accounts: accounts,
        activeId: prefs.getString(_activeKey),
      );
      if (manager._deduplicate()) {
        await manager._persist();
      }
      return manager;
    } on Object catch (e, s) {
      DetErrorLog.warn('AccountManager.load', e, s);
      return AccountManager(accounts: []);
    }
  }

  static int _lastIdMicros = 0;

  String newId() {
    var stamp = DateTime.now().microsecondsSinceEpoch;
    if (stamp <= _lastIdMicros) {
      stamp = _lastIdMicros + 1;
    }
    while (accounts.any((a) => a.id == 'a${stamp.toRadixString(36)}')) {
      stamp++;
    }
    _lastIdMicros = stamp;
    return 'a${stamp.toRadixString(36)}';
  }

  Account? byId(String? id) {
    if (id == null) return null;
    for (final account in accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  void upsert(Account account) {
    final index = accounts.indexWhere((item) => item.id == account.id);
    if (index == -1) {
      accounts.add(account);
    } else {
      accounts[index] = account;
    }
    activeId = account.id;
    _deduplicate(preferredId: account.id);
    _persist();
  }

  /// Collapses duplicate `(userId, homeserver)` entries that could have been
  /// created by earlier builds sharing a single sqlite file, preserving
  /// `'default'` (or [preferredId]) so the active session is never lost.
  bool _deduplicate({String? preferredId}) {
    final byIdentity = <String, List<Account>>{};
    for (final account in accounts) {
      if (!account.registered) continue;
      final key =
          '${account.userId.toLowerCase()}|${account.homeserver.toLowerCase()}';
      byIdentity.putIfAbsent(key, () => <Account>[]).add(account);
    }
    final dropIds = <String>{};
    final remapped = <String, String>{};
    for (final group in byIdentity.values) {
      if (group.length <= 1) continue;
      final keeper = group.firstWhere(
        (a) => a.id == 'default',
        orElse: () => group.firstWhere(
          (a) => a.id == preferredId,
          orElse: () => group.first,
        ),
      );
      for (final other in group) {
        if (other.id != keeper.id) {
          dropIds.add(other.id);
          remapped[other.id] = keeper.id;
        }
      }
    }
    if (dropIds.isEmpty) return false;
    accounts.removeWhere((a) => dropIds.contains(a.id));
    if (activeId != null && remapped.containsKey(activeId)) {
      activeId = remapped[activeId];
    }
    return true;
  }

  void remove(String id) {
    accounts.removeWhere((account) => account.id == id);
    if (activeId == id) {
      activeId = accounts.isEmpty ? null : accounts.last.id;
    }
    _persist();
  }

  void setActive(String id) {
    activeId = id;
    _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _accountsKey,
        jsonEncode([for (final account in accounts) account.toJson()]),
      );
      final active = activeId;
      if (active == null) {
        await prefs.remove(_activeKey);
      } else {
        await prefs.setString(_activeKey, active);
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('AccountManager.persist', e, s);
    }
  }
}
