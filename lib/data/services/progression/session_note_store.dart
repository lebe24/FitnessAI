import 'dart:convert';

import 'package:fitness/domain/progression/session_note.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// The notes written after sessions. Kept on this phone.
abstract class SessionNoteStore {
  Future<SessionNote?> load(String key);

  /// An empty note removes what was there.
  Future<void> save(SessionNote note);

  /// Newest first.
  Future<List<SessionNote>> recent({int limit = 5});
}

class HiveSessionNoteStore implements SessionNoteStore {
  static const _boxName = 'session_notes';

  Future<Box> _box() => Hive.openBox(_boxName);

  static SessionNote? _read(Object? raw) {
    if (raw is! String) return null;
    try {
      return SessionNote.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('SessionNoteStore: note unreadable — $e');
      return null;
    }
  }

  @override
  Future<SessionNote?> load(String key) async => _read((await _box()).get(key));

  @override
  Future<void> save(SessionNote note) async {
    final box = await _box();
    if (note.isEmpty) {
      await box.delete(note.key);
    } else {
      await box.put(note.key, jsonEncode(note.toJson()));
    }
    await box.flush();
  }

  @override
  Future<List<SessionNote>> recent({int limit = 5}) async {
    final box = await _box();
    final notes = [for (final raw in box.values) _read(raw)].nonNulls.toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    return notes.take(limit).toList();
  }
}
