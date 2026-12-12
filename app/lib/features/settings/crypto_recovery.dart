import 'dart:async';

import 'package:matrix/encryption/ssss.dart';
import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/matrix.dart';

import '../../l10n/app_localizations.dart';

import '../../core/error_log.dart';

final RegExp _invisibleChars = RegExp(
  r'[\u200B\u200C\u200D\u2060\uFEFF\u00A0]',
);

/// Cleans common copy-paste artifacts (zero-width chars, BOM, surrounding
/// quotes, hyphens/newlines inside a 48-char `Es...` recovery key) while
/// leaving arbitrary passphrases untouched.
String sanitizeRecoveryKeyInput(String raw) {
  var cleaned = raw.replaceAll(_invisibleChars, '').trim();
  if (cleaned.length >= 2 &&
      ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
          (cleaned.startsWith("'") && cleaned.endsWith("'")))) {
    cleaned = cleaned.substring(1, cleaned.length - 1).trim();
  }
  final compact = cleaned.replaceAll(RegExp(r'[\s\-]+'), '');
  if (compact.length == 48 && compact.startsWith('Es')) {
    return compact;
  }
  return cleaned;
}

/// Fetches fresh `m.secret_storage.default_key` and `m.secret_storage.key.*`
/// entries from the homeserver so recovery works even if another device
/// created or rotated SSSS before this client finished syncing.
Future<void> refreshSecretStorageAccountData(Client client) async {
  final userId = client.userID;
  if (userId == null) return;

  Future<void> fetchType(String type) async {
    try {
      final content = await client.getAccountData(userId, type);
      client.accountData[type] = BasicEvent(type: type, content: content);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    } on Object catch (e, s) {
      DetErrorLog.warn('crypto_recovery:43', e, s);
      // Best-effort refresh; fall back to cached account data.
    }
  }

  await fetchType(EventTypes.SecretStorageDefaultKey);
  final defaultKeyId = client.encryption?.ssss.defaultKeyId;
  if (defaultKeyId != null && defaultKeyId.isNotEmpty) {
    await fetchType(EventTypes.secretStorageKey(defaultKeyId));
  }
  for (final type in const [
    EventTypes.MegolmBackup,
    EventTypes.CrossSigningMasterKey,
    EventTypes.CrossSigningSelfSigning,
    EventTypes.CrossSigningUserSigning,
  ]) {
    await fetchType(type);
  }
}

/// Lists valid SSSS key IDs in `client.accountData`, prioritizing
/// `defaultKeyId`.
List<String> candidateSsssKeyIds(Client client) {
  final ssss = client.encryption?.ssss;
  if (ssss == null) return const [];
  const prefix = 'm.secret_storage.key.';
  final ids = <String>[];
  final defaultId = ssss.defaultKeyId;
  if (defaultId != null && defaultId.isNotEmpty && ssss.isKeyValid(defaultId)) {
    ids.add(defaultId);
  }
  for (final type in client.accountData.keys) {
    if (!type.startsWith(prefix)) continue;
    final id = type.substring(prefix.length);
    if (id.isNotEmpty && !ids.contains(id) && ssss.isKeyValid(id)) {
      ids.add(id);
    }
  }
  return ids;
}

/// Restores crypto identity using [rawInput] (recovery key or passphrase),
/// sanitizing copy-paste noise, refreshing SSSS account data from the server,
/// trying all valid SSSS keys if multiple exist, and pulling backed-up room
/// keys once unlocked.
Future<void> restoreCryptoIdentitySmart(Client client, String rawInput) async {
  final cleaned = sanitizeRecoveryKeyInput(rawInput);
  if (cleaned.isEmpty) {
    throw InvalidPassphraseException('Nothing specified');
  }

  await refreshSecretStorageAccountData(client);

  final keyIds = candidateSsssKeyIds(client);
  String? usedKeyId;
  if (keyIds.length <= 1) {
    usedKeyId = keyIds.isEmpty ? null : keyIds.first;
    await client.restoreCryptoIdentity(cleaned, keyIdentifier: usedKeyId);
  } else {
    Object? firstError;
    var restored = false;
    for (final keyId in keyIds) {
      try {
        await client.restoreCryptoIdentity(cleaned, keyIdentifier: keyId);
        usedKeyId = keyId;
        restored = true;
        break;
      } on InvalidPassphraseException catch (err) {
        firstError ??= err;
      }
    }
    if (!restored && firstError != null) {
      throw firstError;
    }
  }

  // Pull backed-up Megolm keys right away so historical encrypted messages
  // decrypt immediately without waiting for manual retries.
  final keyManager = client.encryption?.keyManager;
  if (keyManager != null) {
    unawaited(keyManager.loadAllKeys().catchError((_) {}));
  }

  // Set up / restore MSC3814 Dehydrated Device (best-effort; silently skipped
  // if the homeserver does not implement dehydrated devices).
  unawaited(
    Future<void>(() async {
      final ssss = client.encryption?.ssss.open(usedKeyId);
      if (ssss == null) return;
      await ssss.unlock(keyOrPassphrase: cleaned);
      await client.dehydratedDeviceSetup(ssss);
    }).catchError((_) {}),
  );
}

/// Converts [error] (especially `InvalidPassphraseException`, whose upstream
/// class omits `toString()`) into an actionable localized message.
String formatRecoveryError(Object error, AppLocalizations l10n) {
  if (error is InvalidPassphraseException) {
    final cause = error.cause.toLowerCase();
    if (cause.contains('parity') ||
        cause.contains('prefix') ||
        cause.contains('length')) {
      return l10n.recoveryKeyFormatError;
    }
    if (cause.contains('does not have a passphrase')) {
      return l10n.recoveryKeyNoPassphraseError;
    }
    if (cause.contains('inalid key') || cause.contains('invalid key')) {
      return l10n.recoveryKeyMismatchError;
    }
    return l10n.restoreFailed(error.cause);
  }
  return l10n.restoreFailed('$error');
}
