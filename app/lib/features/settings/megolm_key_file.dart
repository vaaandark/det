import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import '../../core/error_log.dart';

const _kHeader = '-----BEGIN MEGOLM SESSION DATA-----';
const _kFooter = '-----END MEGOLM SESSION DATA-----';
const _kVersion = 1;
const _kDefaultIterations = 100000;

typedef AesCtrFn = Uint8List Function({
  required List<int> input,
  required List<int> key,
  required List<int> iv,
});

Uint8List _defaultAesCtr({
  required List<int> input,
  required List<int> key,
  required List<int> iv,
}) => vod.CryptoUtils.aesCtr(input: input, key: key, iv: iv);

Uint8List _deriveKeySync(
  ({Uint8List password, Uint8List salt, int iterations}) args,
) {
  final hmac = Hmac(sha512, args.password);
  // Matrix Megolm key export derives 64 bytes (512 bits) via PBKDF2-HMAC-SHA512,
  // which equals exactly 1 SHA-512 block (block counter = 0x00000001).
  final first = Uint8List(args.salt.length + 4)
    ..setAll(0, args.salt)
    ..[args.salt.length + 3] = 1;
  var u = Uint8List.fromList(hmac.convert(first).bytes);
  final out = Uint8List.fromList(u);
  for (var i = 1; i < args.iterations; i++) {
    u = Uint8List.fromList(hmac.convert(u).bytes);
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out;
}

Uint8List _randomBytes(int length) {
  final rng = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String _wrapBase64(String b64) {
  final buf = StringBuffer();
  for (var i = 0; i < b64.length; i += 64) {
    final end = (i + 64 < b64.length) ? i + 64 : b64.length;
    buf.writeln(b64.substring(i, end));
  }
  return buf.toString().trimRight();
}

/// Encrypts a list of standard Matrix Megolm session JSON maps into the
/// Element / Cinny / Matrix spec v1 armored key file format.
Future<String> encryptMegolmKeyFile(
  List<Map<String, Object?>> sessions,
  String passphrase, {
  int iterations = _kDefaultIterations,
  AesCtrFn aesCtr = _defaultAesCtr,
}) async {
  final salt = _randomBytes(16);
  final iv = _randomBytes(16);
  // Matrix spec requires clearing bit 63 of the IV.
  iv[8] &= 0x7f;

  final derived = await compute(_deriveKeySync, (
    password: Uint8List.fromList(utf8.encode(passphrase)),
    salt: salt,
    iterations: iterations,
  ));
  final aesKey = derived.sublist(0, 32);
  final hmacKey = derived.sublist(32, 64);

  final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(sessions)));
  final ciphertext = aesCtr(input: plaintext, key: aesKey, iv: iv);

  final headerAndCipher = BytesBuilder(copy: false)
    ..addByte(_kVersion)
    ..add(salt)
    ..add(iv)
    ..addByte((iterations >> 24) & 0xff)
    ..addByte((iterations >> 16) & 0xff)
    ..addByte((iterations >> 8) & 0xff)
    ..addByte(iterations & 0xff)
    ..add(ciphertext);
  final bodyBytes = headerAndCipher.toBytes();
  final mac = Hmac(sha256, hmacKey).convert(bodyBytes).bytes;

  final full = BytesBuilder(copy: false)
    ..add(bodyBytes)
    ..add(mac);
  final armored = _wrapBase64(base64.encode(full.toBytes()));
  return '$_kHeader\n$armored\n$_kFooter\n';
}

/// Decrypts an Element / Cinny / Matrix spec v1 armored Megolm key file and
/// returns the decoded list of session JSON maps. Throws [FormatException] on
/// malformed data or wrong passphrase.
Future<List<Map<String, Object?>>> decryptMegolmKeyFile(
  String armored,
  String passphrase, {
  AesCtrFn aesCtr = _defaultAesCtr,
}) async {
  final start = armored.indexOf(_kHeader);
  final end = armored.indexOf(_kFooter);
  if (start < 0 || end < 0 || end <= start) {
    throw const FormatException('Missing Megolm armor header/footer');
  }
  final b64 = armored
      .substring(start + _kHeader.length, end)
      .replaceAll(RegExp(r'\s+'), '');
  final raw = base64.decode(b64);
  // Minimum: 1 (version) + 16 (salt) + 16 (iv) + 4 (iterations) + 32 (mac)
  if (raw.length < 69) {
    throw const FormatException('Key file payload too short');
  }
  if (raw[0] != _kVersion) {
    throw FormatException('Unsupported key file version: ${raw[0]}');
  }

  final salt = Uint8List.sublistView(raw, 1, 17);
  final iv = Uint8List.sublistView(raw, 17, 33);
  final iterations =
      (raw[33] << 24) | (raw[34] << 16) | (raw[35] << 8) | raw[36];
  if (iterations <= 0 || iterations > 5000000) {
    throw FormatException('Invalid PBKDF2 iteration count: $iterations');
  }
  final macOffset = raw.length - 32;
  final bodyBytes = Uint8List.sublistView(raw, 0, macOffset);
  final ciphertext = Uint8List.sublistView(raw, 37, macOffset);
  final expectedMac = Uint8List.sublistView(raw, macOffset);

  final derived = await compute(_deriveKeySync, (
    password: Uint8List.fromList(utf8.encode(passphrase)),
    salt: salt,
    iterations: iterations,
  ));
  final aesKey = derived.sublist(0, 32);
  final hmacKey = derived.sublist(32, 64);

  final actualMac = Hmac(sha256, hmacKey).convert(bodyBytes).bytes;
  if (!_constantTimeEquals(actualMac, expectedMac)) {
    throw const FormatException('Key file MAC verification failed');
  }

  final plaintext = aesCtr(input: ciphertext, key: aesKey, iv: iv);
  final decoded = jsonDecode(utf8.decode(plaintext));
  if (decoded is! List) {
    throw const FormatException('Decrypted payload is not a JSON array');
  }
  return [
    for (final entry in decoded)
      if (entry is Map) Map<String, Object?>.from(entry),
  ];
}

/// Exports all local Megolm inbound group sessions from [client] into an
/// encrypted Matrix key file protected by [passphrase].
Future<({Uint8List bytes, int count})> exportClientRoomKeys(
  Client client,
  String passphrase, {
  AesCtrFn aesCtr = _defaultAesCtr,
}) async {
  final encryption = client.encryption;
  if (encryption == null) {
    throw StateError('Encryption is not enabled');
  }
  final stored = await client.database.getAllInboundGroupSessions();
  final exported = <Map<String, Object?>>[];
  for (final item in stored) {
    try {
      final loaded = await encryption.keyManager.loadInboundGroupSession(
        item.roomId,
        item.sessionId,
      );
      final inbound = loaded?.inboundGroupSession;
      if (inbound == null) continue;
      final sessionKey = inbound.exportAtFirstKnownIndex();
      final claimed = <String, String>{};
      if (loaded != null) {
        claimed.addAll(loaded.senderClaimedKeys);
      }
      exported.add({
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'forwarding_curve25519_key_chain':
            loaded?.forwardingCurve25519KeyChain ?? const <String>[],
        'room_id': item.roomId,
        'sender_claimed_keys': claimed,
        'sender_key': item.senderKey,
        'session_id': item.sessionId,
        'session_key': sessionKey,
      });
    } on Object catch (e, s) {
      DetErrorLog.warn('megolm_key_file:209', e, s);
      // Skip corrupted or unreadable individual sessions.
    }
  }
  if (exported.isEmpty) {
    return (bytes: Uint8List(0), count: 0);
  }
  final armored = await encryptMegolmKeyFile(
    exported,
    passphrase,
    aesCtr: aesCtr,
  );
  return (
    bytes: Uint8List.fromList(utf8.encode(armored)),
    count: exported.length,
  );
}

/// Imports Megolm room keys from an encrypted Matrix key file into [client].
Future<int> importClientRoomKeys(
  Client client,
  Uint8List fileBytes,
  String passphrase, {
  AesCtrFn aesCtr = _defaultAesCtr,
}) async {
  final encryption = client.encryption;
  if (encryption == null) {
    throw StateError('Encryption is not enabled');
  }
  final sessions = await decryptMegolmKeyFile(
    utf8.decode(fileBytes),
    passphrase,
    aesCtr: aesCtr,
  );
  var imported = 0;
  for (final item in sessions) {
    final rawAlg = item['algorithm'];
    final rawRoomId = item['room_id'];
    final rawSessionId = item['session_id'];
    final rawSessionKey = item['session_key'];
    final rawSenderKey = item['sender_key'];
    final algorithm = rawAlg is String ? rawAlg : null;
    final roomId = rawRoomId is String ? rawRoomId : null;
    final sessionId = rawSessionId is String ? rawSessionId : null;
    final sessionKey = rawSessionKey is String ? rawSessionKey : null;
    final senderKey = rawSenderKey is String ? rawSenderKey : null;
    if (algorithm != AlgorithmTypes.megolmV1AesSha2 ||
        roomId == null ||
        sessionId == null ||
        sessionKey == null ||
        senderKey == null) {
      continue;
    }
    final rawClaimed = item['sender_claimed_keys'];
    final claimed = <String, String>{};
    if (rawClaimed is Map) {
      for (final e in rawClaimed.entries) {
        if (e.key is String && e.value is String) {
          claimed[e.key as String] = e.value as String;
        }
      }
    }
    final rawChain = item['forwarding_curve25519_key_chain'];
    final chain = rawChain is List
        ? rawChain.whereType<String>().toList()
        : <String>[];
    try {
      await encryption.keyManager.setInboundGroupSession(
        RoomId(roomId),
        sessionId,
        senderKey,
        {
          'algorithm': algorithm,
          'room_id': roomId,
          'session_id': sessionId,
          'session_key': sessionKey,
          'sender_key': senderKey,
          'forwarding_curve25519_key_chain': chain,
        },
        forwarded: true,
        senderClaimedKeys: claimed,
      );
      imported++;
    } on Object catch (e, s) {
      DetErrorLog.warn('megolm_key_file:281', e, s);
      // Skip individual invalid keys without aborting the batch.
    }
  }
  return imported;
}
