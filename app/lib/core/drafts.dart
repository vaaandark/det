import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_log.dart';

/// Persists unsent composer text per room so users can leave a conversation
/// and come back without losing half-written messages (matching Element X).
///
/// Notifies listeners immediately on every change so the room list can display
/// a `Draft: …` preview without waiting for disk I/O.
class RoomDrafts extends ChangeNotifier {
  RoomDrafts._();

  static final RoomDrafts instance = RoomDrafts._();

  static const String _storageKey = 'composer.roomDrafts.v1';

  final Map<String, String> _drafts = <String, String>{};
  bool _loaded = false;
  Timer? _persistTimer;

  bool get isLoaded => _loaded;

  /// Loads persisted drafts once at app startup (safe to call repeatedly).
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        var changed = false;
        for (final entry in decoded.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is String && value is String && value.trim().isNotEmpty) {
            _drafts[key] = value;
            changed = true;
          }
        }
        if (changed) notifyListeners();
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('DraftStore.load', e, s);
    }
  }

  String _key(String? userId, String roomId) =>
      userId == null || userId.isEmpty ? roomId : '$userId|$roomId';

  /// Returns the saved draft for [roomId], or `null` when empty.
  String? get(String roomId, {String? userId}) {
    final value = _drafts[_key(userId, roomId)] ?? _drafts[roomId];
    if (value == null || value.trim().isEmpty) return null;
    return value;
  }

  /// Updates or clears the draft for [roomId].
  void set(String roomId, String text, {String? userId}) {
    final key = _key(userId, roomId);
    final trimmed = text.trim();
    final previous = _drafts[key];
    if (trimmed.isEmpty) {
      if (previous == null && !_drafts.containsKey(roomId)) return;
      _drafts.remove(key);
      _drafts.remove(roomId);
    } else {
      if (previous == text) return;
      _drafts[key] = text;
    }
    notifyListeners();
    _schedulePersist();
  }

  void clear(String roomId, {String? userId}) =>
      set(roomId, '', userId: userId);

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 350), _flush);
  }

  /// Writes the current draft map to [SharedPreferences] immediately.
  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await _flush();
  }

  Future<void> _flush() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_drafts.isEmpty) {
        await prefs.remove(_storageKey);
      } else {
        await prefs.setString(_storageKey, jsonEncode(_drafts));
      }
    } on Object catch (e, s) {
      DetErrorLog.warn('DraftStore.persist', e, s);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _persistTimer?.cancel();
    _persistTimer = null;
    _drafts.clear();
    _loaded = false;
  }
}
