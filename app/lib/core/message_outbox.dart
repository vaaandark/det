import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_log.dart';

/// Persisted outgoing Matrix transaction entry guaranteeing idempotent retries.
class OutboxEntry {
  const OutboxEntry({
    required this.txid,
    required this.roomId,
    required this.fingerprint,
    required this.createdAtMs,
    this.attempts = 1,
  });

  final String txid;
  final String roomId;
  final String fingerprint;
  final int createdAtMs;
  final int attempts;

  OutboxEntry copyWith({int? attempts}) => OutboxEntry(
    txid: txid,
    roomId: roomId,
    fingerprint: fingerprint,
    createdAtMs: createdAtMs,
    attempts: attempts ?? this.attempts,
  );

  Map<String, Object?> toJson() => {
    'txid': txid,
    'roomId': roomId,
    'fingerprint': fingerprint,
    'createdAtMs': createdAtMs,
    'attempts': attempts,
  };

  factory OutboxEntry.fromJson(Map<String, Object?> json) => OutboxEntry(
    txid: json['txid'] is String ? json['txid'] as String : '',
    roomId: json['roomId'] is String ? json['roomId'] as String : '',
    fingerprint: json['fingerprint'] is String
        ? json['fingerprint'] as String
        : '',
    createdAtMs: json['createdAtMs'] is num
        ? (json['createdAtMs'] as num).toInt()
        : 0,
    attempts: json['attempts'] is num ? (json['attempts'] as num).toInt() : 1,
  );
}

/// Explicit Matrix `txid` manager and idempotent send outbox.
///
/// Every outgoing message, attachment, reaction, location, or redaction
/// receives a client-managed `txid` (`det_tx_<ts>_<rand>`) before touching the
/// network:
/// - **In-flight deduplication**: concurrent duplicate taps for the same
///   `(roomId, payload)` coalesce onto the same `Future` / `txid`.
/// - **Failure persistence**: if a request fails (timeout, disconnect, crash),
///   its `txid` stays bound to `(roomId, fingerprint)` in [SharedPreferences]
///   for [entryTtl] so retrying reuses the **exact same `txid`**. Matrix
///   `PUT /_matrix/client/v3/rooms/{roomId}/send/{type}/{txnId}` then
///   guarantees at-most-once delivery even if the server had already processed
///   the earlier attempt before the connection dropped.
class MessageOutbox {
  MessageOutbox._();

  static final MessageOutbox instance = MessageOutbox._();

  static const String _prefsKey = 'det.outbox.v1';

  /// Pending failed `txid` bindings expire after 24 hours so repeated fresh
  /// messages with identical text ("ok") sent later get new `txid`s.
  static const Duration entryTtl = Duration(hours: 24);

  final Map<String, OutboxEntry> _pendingByKey = <String, OutboxEntry>{};
  final Map<String, Future<EventId?>> _inFlight = <String, Future<EventId?>>{};
  bool _loaded = false;
  int _seq = 0;

  /// Generates a globally unique, URL-safe Matrix transaction ID (`txnId`).
  String generateTxid({DateTime? now}) {
    final ts = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch
        .toRadixString(36);
    final rng = Random.secure();
    final rand = List<int>.generate(
      8,
      (_) => rng.nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _seq = (_seq + 1) & 0xffff;
    return 'det_tx_${ts}_${_seq.toRadixString(36)}_$rand';
  }

  /// Stable content fingerprint for binding a failed send to its retry `txid`.
  static String fingerprintFor(String kind, List<String?> parts) {
    final canonical = '$kind|${parts.map((p) => p ?? '').join('\u001f')}';
    return sha256.convert(utf8.encode(canonical)).toString().substring(0, 32);
  }

  static String _entryKey(String roomId, String fingerprint) =>
      '$roomId::$fingerprint';

  /// Loads any persisted failed `txid` entries from disk (once).
  Future<void> ensureLoaded({DateTime? now}) async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final cutoff = (now ?? DateTime.now().toUtc())
          .subtract(entryTtl)
          .millisecondsSinceEpoch;
      var pruned = false;
      for (final item in decoded) {
        if (item is! Map) continue;
        final entry = OutboxEntry.fromJson(Map<String, Object?>.from(item));
        if (entry.txid.isEmpty ||
            entry.roomId.isEmpty ||
            entry.fingerprint.isEmpty ||
            entry.createdAtMs < cutoff) {
          pruned = true;
          continue;
        }
        _pendingByKey[_entryKey(entry.roomId, entry.fingerprint)] = entry;
      }
      if (pruned) {
        await _persist();
      }
    } on Exception catch (e, s) {
      Logs().w('MessageOutbox: failed to load persisted outbox', e, s);
    }
  }

  /// Returns an existing pending `txid` for `(roomId, fingerprint)` if one
  /// failed earlier and has not expired, otherwise creates and persists a new
  /// `txid`.
  Future<String> acquireTxid({
    required String roomId,
    required String fingerprint,
    String? explicitTxid,
    DateTime? now,
  }) async {
    await ensureLoaded(now: now);
    final key = _entryKey(roomId, fingerprint);
    final current = now ?? DateTime.now().toUtc();
    final existing = _pendingByKey[key];
    if (existing != null &&
        current.millisecondsSinceEpoch - existing.createdAtMs <=
            entryTtl.inMilliseconds) {
      final updated = existing.copyWith(attempts: existing.attempts + 1);
      _pendingByKey[key] = updated;
      await _persist();
      return updated.txid;
    }
    final txid = (explicitTxid != null && explicitTxid.isNotEmpty)
        ? explicitTxid
        : generateTxid(now: current);
    _pendingByKey[key] = OutboxEntry(
      txid: txid,
      roomId: roomId,
      fingerprint: fingerprint,
      createdAtMs: current.millisecondsSinceEpoch,
    );
    await _persist();
    return txid;
  }

  /// Marks `(roomId, fingerprint)` as acknowledged by the server and removes
  /// it from persistent pending state.
  Future<void> markSent({
    required String roomId,
    required String fingerprint,
  }) async {
    final removed = _pendingByKey.remove(_entryKey(roomId, fingerprint));
    if (removed != null) {
      await _persist();
    }
  }

  /// Current pending/failed outbox entries (for diagnostics & tests).
  List<OutboxEntry> get pendingEntries =>
      List<OutboxEntry>.unmodifiable(_pendingByKey.values);

  /// Pending `txid` bound to `(roomId, fingerprint)`, if any.
  String? pendingTxidFor(String roomId, String fingerprint) =>
      _pendingByKey[_entryKey(roomId, fingerprint)]?.txid;

  Future<EventId?> _executeIdempotent({
    required String roomId,
    required String fingerprint,
    required Future<EventId?> Function(String txid) action,
    String? explicitTxid,
  }) {
    final key = _entryKey(roomId, fingerprint);
    final existingFlight = _inFlight[key];
    if (existingFlight != null) {
      return existingFlight;
    }

    final future = () async {
      final txid = await acquireTxid(
        roomId: roomId,
        fingerprint: fingerprint,
        explicitTxid: explicitTxid,
      );
      try {
        final eventId = await action(txid);
        // matrix SDK returns null (marking the local event EventStatus.error)
        // when the HTTP PUT fails instead of always throwing. Only clear the
        // persisted txid binding once the homeserver returns a real event_id.
        if (eventId != null && eventId.isNotEmpty && !eventId.startsWith('~')) {
          await markSent(roomId: roomId, fingerprint: fingerprint);
        }
        return eventId;
      } on Object catch (e, s) {
        DetErrorLog.warn('message_outbox:217', e, s);
        // Retain txid binding in _pendingByKey so the next retry reuses it.
        rethrow;
      }
    }();

    _inFlight[key] = future;
    future.whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    return future;
  }

  /// Idempotently sends a text message (or edit / reply / thread reply).
  Future<EventId?> sendText(
    Room room,
    String message, {
    String? txid,
    Event? inReplyTo,
    EventId? editEventId,
    EventId? threadRootEventId,
    EventId? threadLastEventId,
    bool parseCommands = false,
    bool parseMarkdown = true,
    String msgtype = MessageTypes.Text,
  }) {
    final fp = fingerprintFor('text', [
      msgtype,
      message,
      inReplyTo?.eventId,
      editEventId,
      threadRootEventId,
    ]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) async {
        final id = await room.sendTextEvent(
          message,
          txid: resolvedTxid,
          inReplyTo: inReplyTo,
          editEventId: editEventId,
          threadRootEventId: threadRootEventId,
          threadLastEventId: threadLastEventId,
          parseCommands: parseCommands,
          parseMarkdown: parseMarkdown,
          msgtype: msgtype,
        );
        return id == null ? null : EventId(id);
      },
    );
  }

  /// Idempotently sends a raw Matrix event payload with an explicit `txid`.
  Future<EventId?> sendEvent(
    Room room,
    Map<String, Object?> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    EventId? editEventId,
    EventId? threadRootEventId,
    EventId? threadLastEventId,
  }) {
    final fp = fingerprintFor('event', [
      type,
      jsonEncode(content),
      inReplyTo?.eventId,
      editEventId,
      threadRootEventId,
    ]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) => room.sendEvent(
        content,
        type: type,
        txid: resolvedTxid,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
      ),
    );
  }

  /// Idempotently sends a file/image/audio/video attachment with an explicit
  /// `txid`.
  Future<EventId?> sendFile(
    Room room,
    MatrixFile file, {
    String? txid,
    MatrixImageFile? thumbnail,
    Event? inReplyTo,
    EventId? editEventId,
    EventId? threadRootEventId,
    EventId? threadLastEventId,
    int? shrinkImageMaxDimension,
    Map<String, Object?>? extraContent,
  }) {
    final fp = fingerprintFor('file', [
      file.name,
      '${file.bytes.length}',
      file.mimeType,
      inReplyTo?.eventId,
      editEventId,
      threadRootEventId,
    ]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) => room.sendFileEvent(
        file,
        txid: resolvedTxid,
        thumbnail: thumbnail,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        shrinkImageMaxDimension: shrinkImageMaxDimension,
        extraContent: extraContent,
      ),
    );
  }

  /// Idempotently sends a reaction annotation with an explicit `txid`.
  Future<EventId?> sendReaction(
    Room room,
    EventId eventId,
    String key, {
    String? txid,
  }) {
    final fp = fingerprintFor('reaction', [eventId, key]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) =>
          room.sendReaction(eventId, key, txid: resolvedTxid),
    );
  }

  /// Idempotently sends a location event with an explicit `txid`.
  Future<EventId?> sendLocation(
    Room room,
    String body,
    String geoUri, {
    String? txid,
  }) {
    final fp = fingerprintFor('location', [body, geoUri]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) =>
          room.sendLocation(body, geoUri, txid: resolvedTxid),
    );
  }

  /// Idempotently redacts an event with an explicit `txid`.
  Future<EventId?> redactEvent(
    Room room,
    EventId eventId, {
    String? reason,
    String? txid,
  }) {
    final fp = fingerprintFor('redact', [eventId, reason]);
    return _executeIdempotent(
      roomId: room.id,
      fingerprint: fp,
      explicitTxid: txid,
      action: (resolvedTxid) =>
          room.redactEvent(eventId, reason: reason, txid: resolvedTxid),
    );
  }

  /// Retries a failed local [Event], explicitly preserving its original
  /// `transactionId` so the homeserver deduplicates duplicate deliveries.
  Future<EventId?> retryEvent(Event event) {
    final preservedTxid =
        (event.transactionId != null && event.transactionId!.isNotEmpty)
        ? event.transactionId!
        : generateTxid();
    return event.sendAgain(txid: preservedTxid);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode([
        for (final entry in _pendingByKey.values) entry.toJson(),
      ]);
      await prefs.setString(_prefsKey, payload);
    } on Exception catch (e, s) {
      Logs().w('MessageOutbox: failed to persist pending outbox', e, s);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _pendingByKey.clear();
    _inFlight.clear();
    _loaded = false;
    _seq = 0;
  }
}
