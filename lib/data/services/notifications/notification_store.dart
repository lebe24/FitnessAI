import 'package:fitness/domain/models/app_notification.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Keeps the inbox on the phone, so it opens instantly and works offline.
abstract class NotificationStore {
  Future<List<AppNotification>> all();
  Future<void> putAll(Iterable<AppNotification> items);
  Future<void> remove(Iterable<String> ids);
  Future<NotificationSettings> settings();
  Future<void> saveSettings(NotificationSettings settings);

  /// Server messages removed here that the server has not yet confirmed.
  Future<Set<String>> tombstones();
  Future<void> saveTombstones(Set<String> ids);

  /// True the first time [key] is claimed on this phone, false after that.
  Future<bool> claimOnce(String key);
}

class HiveNotificationStore implements NotificationStore {
  static const String _box = 'notifications';
  static const String _settingsBox = 'app_settings';
  static const String _settingsKey = 'notification_settings';
  static const String _tombstonesKey = 'notification_tombstones';
  static const String _onceKey = 'notification_once';

  Future<Box<Map>> _open() => Hive.openBox<Map>(_box);

  @override
  Future<List<AppNotification>> all() async {
    try {
      final box = await _open();
      return box.values.map(AppNotification.fromMap).whereType<AppNotification>().toList();
    } catch (e) {
      debugPrint('HiveNotificationStore: read failed: $e');
      return const [];
    }
  }

  @override
  Future<void> putAll(Iterable<AppNotification> items) async {
    try {
      final box = await _open();
      await box.putAll({for (final n in items) n.id: n.toMap()});
    } catch (e) {
      debugPrint('HiveNotificationStore: write failed: $e');
    }
  }

  @override
  Future<void> remove(Iterable<String> ids) async {
    try {
      final box = await _open();
      await box.deleteAll(ids);
    } catch (e) {
      debugPrint('HiveNotificationStore: delete failed: $e');
    }
  }

  @override
  Future<NotificationSettings> settings() async {
    try {
      final box = await Hive.openBox(_settingsBox);
      final raw = box.get(_settingsKey);
      return raw is Map ? NotificationSettings.fromMap(raw) : const NotificationSettings();
    } catch (e) {
      debugPrint('HiveNotificationStore: settings read failed: $e');
      return const NotificationSettings();
    }
  }

  @override
  Future<void> saveSettings(NotificationSettings settings) async {
    try {
      final box = await Hive.openBox(_settingsBox);
      await box.put(_settingsKey, settings.toMap());
    } catch (e) {
      debugPrint('HiveNotificationStore: settings write failed: $e');
    }
  }

  @override
  Future<Set<String>> tombstones() async {
    try {
      final box = await Hive.openBox(_settingsBox);
      final raw = box.get(_tombstonesKey);
      return raw is List ? raw.whereType<String>().toSet() : <String>{};
    } catch (e) {
      debugPrint('HiveNotificationStore: tombstones read failed: $e');
      return <String>{};
    }
  }

  @override
  Future<void> saveTombstones(Set<String> ids) async {
    try {
      final box = await Hive.openBox(_settingsBox);
      await box.put(_tombstonesKey, ids.toList());
    } catch (e) {
      debugPrint('HiveNotificationStore: tombstones write failed: $e');
    }
  }

  @override
  Future<bool> claimOnce(String key) async {
    try {
      final box = await Hive.openBox(_settingsBox);
      final raw = box.get(_onceKey);
      final claimed = raw is List ? raw.whereType<String>().toSet() : <String>{};
      if (!claimed.add(key)) return false;
      await box.put(_onceKey, claimed.toList());
      return true;
    } catch (e) {
      // Unsure whether it was shown: better to skip it than to repeat it.
      debugPrint('HiveNotificationStore: once read failed: $e');
      return false;
    }
  }
}
