import 'dart:async';

import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/notifications/notice_rules.dart';
import 'package:fitness/data/services/notifications/notification_cloud.dart';
import 'package:fitness/data/services/notifications/notification_store.dart';
import 'package:fitness/data/services/notifications/phone_alerts.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:flutter/foundation.dart';

/// The inbox behind the Home bell (designs 44, 45, 45b, 46).
///
/// Holds notices made on the phone and messages from the server in one list,
/// keeps the unread count, and sets or withdraws the phone alerts for notices
/// that are due later.
class NotificationCenter extends ChangeNotifier {
  final NotificationStore store;
  final NotificationCloud cloud;
  final PhoneAlerts alerts;
  final DateTime Function() clock;

  /// How many delivered notices are kept, and for how long.
  static const int keep = 150;
  static const Duration keepFor = Duration(days: 90);

  NotificationCenter({
    required this.store,
    required this.cloud,
    required this.alerts,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final Map<String, AppNotification> _byId = {};
  NotificationSettings _settings = const NotificationSettings();
  Future<void>? _loading;
  Timer? _dueTimer;
  bool _disposed = false;

  NotificationSettings get settings => _settings;

  /// Delivered notices, newest first. Ones waiting for a later time are left out.
  List<AppNotification> get items {
    final now = clock();
    return _byId.values.where((n) => n.isDue(now)).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
  }

  int get unread {
    final now = clock();
    return _byId.values.where((n) => !n.read && n.isDue(now)).length;
  }

  /// Reads the saved inbox once; later calls wait for the same read.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _settings = await store.settings();
    for (final n in await store.all()) {
      _byId[n.id] = n;
    }
    await _prune();
    _changed();
  }

  // ── Notices made on the phone ──────────────────────────────────────────────

  /// Brings one source's notices up to date (see [NoticePlan]).
  Future<void> apply(NoticePlan plan) async {
    await load();
    final now = clock();
    final wanted = {for (final n in plan.notices) n.id};
    final withdrawn = _byId.values
        .where((n) => n.id.startsWith(plan.family) && !n.isDue(now) && !wanted.contains(n.id))
        .map((n) => n.id)
        .toList();
    for (final id in withdrawn) {
      _byId.remove(id);
    }
    if (withdrawn.isNotEmpty) {
      await store.remove(withdrawn);
      await alerts.cancel(withdrawn);
    }

    final changed = <AppNotification>[];
    for (final n in plan.notices) {
      final old = _byId[n.id];
      // Delivered already: it stays as it was, read or not.
      if (old != null && old.isDue(now)) continue;
      _byId[n.id] = n;
      changed.add(n);
      if (n.isDue(now)) continue;
      if (plan.alerts.contains(n.id) && _alertsOn(n.kind)) {
        await alerts.schedule(n.id, n.title, n.body, n.at);
      } else {
        await alerts.cancel([n.id]);
      }
    }
    if (changed.isNotEmpty) await store.putAll(changed);
    if (changed.isNotEmpty || withdrawn.isNotEmpty) _changed();
  }

  /// Adds one notice unless it is already there (a report that finished, say).
  Future<void> add(AppNotification n) async {
    await load();
    final old = _byId[n.id];
    if (old != null && old.isDue(clock())) return;
    _byId[n.id] = n;
    await store.putAll([n]);
    await _prune();
    _changed();
  }

  /// Adds a notice only the first time it is ever offered on this phone, so
  /// one the user removed does not come back.
  Future<void> addOnce(AppNotification n) async {
    await load();
    if (_byId.containsKey(n.id)) return;
    if (!await store.claimOnce(n.id)) return;
    await add(n);
  }

  bool _alertsOn(NotificationKind kind) => switch (kind) {
        NotificationKind.trial || NotificationKind.billing => _settings.trialAlerts,
        NotificationKind.streak => _settings.streakAlerts,
        _ => true,
      };

  // ── Messages from the server ───────────────────────────────────────────────

  /// Fetches the team and coach messages. Keeps what it has when offline.
  Future<void> sync() async {
    await load();
    final List<AppNotification> remote;
    try {
      remote = await cloud.fetch();
    } catch (e) {
      debugPrint('NotificationCenter.sync: $e');
      return;
    }
    final removed = await store.tombstones();
    final seen = <String>{};
    final readHere = <String>[];
    final changed = <AppNotification>[];
    for (final r in remote) {
      seen.add(r.id);
      if (removed.contains(r.id)) continue;
      final local = _byId[r.id];
      // Read here but not yet on the server (it was offline): say so again.
      if (local != null && local.read && !r.read) readHere.add(r.id);
      final merged = r.copyWith(read: r.read || (local?.read ?? false));
      _byId[r.id] = merged;
      changed.add(merged);
    }

    // Gone from the server (removed on another phone): gone here too. Only
    // within the window the server sent, as it sends the newest 50.
    if (remote.isNotEmpty) {
      final oldest = remote.map((r) => r.at).reduce((a, b) => a.isBefore(b) ? a : b);
      final gone = _byId.values
          .where((n) => n.cloud && !seen.contains(n.id) && !n.at.isBefore(oldest))
          .map((n) => n.id)
          .toList();
      for (final id in gone) {
        _byId.remove(id);
      }
      if (gone.isNotEmpty) await store.remove(gone);
    }

    await store.putAll(changed);
    _retryLater(() => cloud.markRead(readHere), readHere.isNotEmpty);
    final stillThere = removed.intersection(seen);
    for (final id in stillThere) {
      _retryLater(() => cloud.remove(id), true);
    }
    if (stillThere.length != removed.length) await store.saveTombstones(stillThere);
    await _prune();
    _changed();
  }

  void _retryLater(Future<void> Function() call, bool when) {
    if (!when) return;
    unawaited(call().catchError((Object e) => debugPrint('NotificationCenter: $e')));
  }

  // ── What the user does ─────────────────────────────────────────────────────

  Future<void> markRead(String id) async {
    final n = _byId[id];
    if (n == null || n.read) return;
    _byId[id] = n.copyWith(read: true);
    await store.putAll([_byId[id]!]);
    _changed();
    _retryLater(() => cloud.markRead([id]), n.cloud);
  }

  Future<void> markAllRead() async {
    final now = clock();
    final unreadNow = _byId.values.where((n) => !n.read && n.isDue(now)).toList();
    if (unreadNow.isEmpty) return;
    final updated = [for (final n in unreadNow) n.copyWith(read: true)];
    for (final n in updated) {
      _byId[n.id] = n;
    }
    await store.putAll(updated);
    Analytics.track(AnalyticsEvents.notificationsMarkedRead, {'count': updated.length});
    _changed();
    _retryLater(cloud.markAllRead, unreadNow.any((n) => n.cloud));
  }

  Future<void> remove(String id) async {
    final n = _byId.remove(id);
    if (n == null) return;
    await store.remove([id]);
    Analytics.track(AnalyticsEvents.notificationRemoved, {'kind': n.kind.name});
    _changed();
    if (!n.cloud) return;
    // Remembered until the server confirms, so it cannot come back on the next sync.
    final removed = await store.tombstones();
    await store.saveTombstones({...removed, id});
    try {
      await cloud.remove(id);
      await store.saveTombstones((await store.tombstones())..remove(id));
    } catch (e) {
      debugPrint('NotificationCenter.remove: $e');
    }
  }

  /// Takes away a phone notice that no longer applies (the trial offer, once
  /// the trial has started). Not the user's doing, so not counted as a removal.
  Future<void> discard(String id) async {
    await load();
    if (_byId.remove(id) == null) return;
    await store.remove([id]);
    await alerts.cancel([id]);
    _changed();
  }

  Future<void> updateSettings(NotificationSettings next) async {
    await load();
    final before = _settings;
    _settings = next;
    await store.saveSettings(next);
    // Alerts turned off: the notices stay in the inbox, the lock screen alerts go.
    final now = clock();
    if (before.trialAlerts && !next.trialAlerts) {
      await alerts.cancel(_byId.values
          .where((n) => !n.isDue(now) && n.kind == NotificationKind.trial)
          .map((n) => n.id));
    }
    _changed();
  }

  /// Empties the inbox and withdraws its alerts, for when the user signs out:
  /// the next account must not see this one's messages.
  Future<void> clear() async {
    await load();
    final ids = _byId.keys.toList();
    final waiting = _byId.values.where((n) => !n.isDue(clock())).map((n) => n.id).toList();
    _byId.clear();
    await store.remove(ids);
    await store.saveTombstones(const {});
    await alerts.cancel(waiting);
    _changed();
  }

  // ── Housekeeping ───────────────────────────────────────────────────────────

  Future<void> _prune() async {
    final now = clock();
    final delivered = _byId.values.where((n) => n.isDue(now)).toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final old = [
      for (var i = 0; i < delivered.length; i++)
        if (i >= keep || now.difference(delivered[i].at) > keepFor) delivered[i].id,
    ];
    if (old.isEmpty) return;
    for (final id in old) {
      _byId.remove(id);
    }
    await store.remove(old);
  }

  /// Tells listeners, and again when the next waiting notice falls due, so the
  /// bell's count goes up while the app is open.
  void _changed() {
    if (_disposed) return;
    notifyListeners();
    _dueTimer?.cancel();
    final now = clock();
    final next = _byId.values
        .where((n) => !n.isDue(now))
        .map((n) => n.at)
        .fold<DateTime?>(null, (a, b) => a == null || b.isBefore(a) ? b : a);
    if (next == null) return;
    final wait = next.difference(now) + const Duration(seconds: 1);
    // A timer for days ahead is pointless: the app is reopened long before.
    if (wait < const Duration(hours: 12)) _dueTimer = Timer(wait, _changed);
  }

  @override
  void dispose() {
    _disposed = true;
    _dueTimer?.cancel();
    super.dispose();
  }
}
