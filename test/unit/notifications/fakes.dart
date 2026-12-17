import 'package:fitness/data/services/notifications/notification_cloud.dart';
import 'package:fitness/data/services/notifications/notification_store.dart';
import 'package:fitness/data/services/notifications/phone_alerts.dart';
import 'package:fitness/domain/models/app_notification.dart';

class MemoryStore implements NotificationStore {
  final Map<String, AppNotification> saved = {};
  NotificationSettings savedSettings = const NotificationSettings();
  Set<String> savedTombstones = {};

  @override
  Future<List<AppNotification>> all() async => saved.values.toList();
  @override
  Future<void> putAll(Iterable<AppNotification> items) async {
    for (final n in items) {
      saved[n.id] = n;
    }
  }

  @override
  Future<void> remove(Iterable<String> ids) async => ids.forEach(saved.remove);
  @override
  Future<NotificationSettings> settings() async => savedSettings;
  @override
  Future<void> saveSettings(NotificationSettings settings) async => savedSettings = settings;
  @override
  Future<Set<String>> tombstones() async => {...savedTombstones};
  @override
  Future<void> saveTombstones(Set<String> ids) async => savedTombstones = {...ids};

  final Set<String> claimed = {};
  @override
  Future<bool> claimOnce(String key) async => claimed.add(key);
}

class FakeCloud implements NotificationCloud {
  List<AppNotification> inbox = [];
  bool offline = false;
  final List<List<String>> markedRead = [];
  int markedAll = 0;
  final List<String> removed = [];

  void _check() {
    if (offline) throw Exception('offline');
  }

  @override
  Future<List<AppNotification>> fetch() async {
    _check();
    return inbox;
  }

  @override
  Future<void> markRead(List<String> ids) async {
    _check();
    markedRead.add(ids);
  }

  @override
  Future<void> markAllRead() async {
    _check();
    markedAll++;
  }

  @override
  Future<void> remove(String id) async {
    _check();
    removed.add(id);
    inbox = inbox.where((n) => n.id != id).toList();
  }
}

class FakeAlerts implements PhoneAlerts {
  bool on = true;
  final Map<String, DateTime> scheduled = {};
  final List<String> cancelled = [];

  @override
  Future<bool> allowed() async => on;
  @override
  Future<void> schedule(String id, String title, String body, DateTime at) async => scheduled[id] = at;
  @override
  Future<void> cancel(Iterable<String> ids) async {
    for (final id in ids) {
      scheduled.remove(id);
      cancelled.add(id);
    }
  }
}

AppNotification notice(
  String id, {
  required DateTime at,
  NotificationKind kind = NotificationKind.team,
  bool read = false,
  bool cloud = false,
  String title = 'Title',
  String body = 'Body',
  String? action,
}) =>
    AppNotification(
      id: id,
      kind: kind,
      title: title,
      body: body,
      at: at,
      read: read,
      cloud: cloud,
      action: action,
    );
