import 'package:fitness/data/services/notifications/notice_rules.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late MemoryStore store;
  late FakeCloud cloud;
  late FakeAlerts alerts;
  late DateTime now;
  late NotificationCenter center;

  setUp(() {
    store = MemoryStore();
    cloud = FakeCloud();
    alerts = FakeAlerts();
    now = DateTime(2026, 12, 10, 9);
    center = NotificationCenter(store: store, cloud: cloud, alerts: alerts, clock: () => now);
  });
  tearDown(() => center.dispose());

  final later = DateTime(2026, 12, 12, 10);

  NoticePlan plan(List<AppNotification> notices, {Set<String> alerts = const {}}) =>
      NoticePlan('trial-', notices, alerts: alerts);

  group('notices made on the phone', () {
    test('a notice due later waits, with its phone alert, and appears when due', () async {
      await center.apply(plan([notice('trial-a', at: later, kind: NotificationKind.trial)],
          alerts: {'trial-a'}));
      expect(center.items, isEmpty);
      expect(center.unread, 0);
      expect(alerts.scheduled, {'trial-a': later});
      expect(store.saved.keys, ['trial-a']);

      now = later.add(const Duration(minutes: 1));
      expect(center.items.map((n) => n.id), ['trial-a']);
      expect(center.unread, 1);
    });

    test('a waiting notice no longer planned is withdrawn with its alert', () async {
      await center.apply(plan([notice('trial-a', at: later)], alerts: {'trial-a'}));
      await center.apply(plan([]));
      expect(store.saved, isEmpty);
      expect(alerts.scheduled, isEmpty);
      expect(alerts.cancelled, ['trial-a']);
    });

    test('a delivered notice is never withdrawn and keeps its read state', () async {
      await center.apply(plan([notice('trial-a', at: now, title: 'First')]));
      await center.markRead('trial-a');
      await center.apply(plan([notice('trial-a', at: now, title: 'Second')]));
      await center.apply(plan([]));
      expect(center.items.single.title, 'First');
      expect(center.items.single.read, isTrue);
    });

    test('other families are left alone', () async {
      await center.apply(NoticePlan('streak-', [notice('streak-x', at: later)]));
      await center.apply(plan([]));
      expect(store.saved.keys, ['streak-x']);
    });

    test('no phone alert for trial notices when trial alerts are off', () async {
      await center.updateSettings(const NotificationSettings(trialAlerts: false));
      await center.apply(plan([notice('trial-a', at: later, kind: NotificationKind.trial)],
          alerts: {'trial-a'}));
      expect(alerts.scheduled, isEmpty);
      expect(store.saved.keys, ['trial-a']);
    });

    test('turning trial alerts off cancels the waiting ones but keeps the notices', () async {
      await center.apply(plan([notice('trial-a', at: later, kind: NotificationKind.trial)],
          alerts: {'trial-a'}));
      await center.updateSettings(const NotificationSettings(trialAlerts: false));
      expect(alerts.scheduled, isEmpty);
      expect(store.saved.keys, ['trial-a']);
      expect(store.savedSettings.trialAlerts, isFalse);
    });

    test('add skips a notice that is already there', () async {
      await center.add(notice('report-1', at: now, title: 'Ready'));
      await center.markRead('report-1');
      await center.add(notice('report-1', at: now, title: 'Ready again'));
      expect(center.items.single.title, 'Ready');
      expect(center.unread, 0);
    });
  });

  group('once-only notices', () {
    test('offered once: removing it does not bring it back', () async {
      await center.addOnce(notice('offer-trial', at: now));
      expect(center.items.map((n) => n.id), ['offer-trial']);
      await center.remove('offer-trial');
      await center.addOnce(notice('offer-trial', at: now));
      expect(center.items, isEmpty);
    });

    test('discard takes it away without counting as the user removing it', () async {
      await center.addOnce(notice('offer-trial', at: now));
      await center.discard('offer-trial');
      await center.discard('not-there');
      expect(center.items, isEmpty);
      expect(store.saved, isEmpty);
    });
  });

  group('reading and removing', () {
    test('newest first; mark all read; the count follows', () async {
      await center.add(notice('a', at: now.subtract(const Duration(hours: 2))));
      await center.add(notice('b', at: now));
      expect(center.items.map((n) => n.id), ['b', 'a']);
      expect(center.unread, 2);
      await center.markAllRead();
      expect(center.unread, 0);
      expect(store.saved.values.every((n) => n.read), isTrue);
      expect(cloud.markedAll, 0, reason: 'nothing here came from the server');
    });

    test('reading a server message tells the server; a phone notice does not', () async {
      await center.add(notice('local', at: now));
      cloud.inbox = [notice('srv', at: now, cloud: true)];
      await center.sync();
      await center.markRead('local');
      await center.markRead('srv');
      await pumpEventQueue();
      expect(cloud.markedRead, [
        ['srv'],
      ]);
    });

    test('a removed server message is removed on the server too', () async {
      cloud.inbox = [notice('srv', at: now, cloud: true)];
      await center.sync();
      await center.remove('srv');
      expect(cloud.removed, ['srv']);
      expect(store.savedTombstones, isEmpty);
      expect(center.items, isEmpty);
    });

    test('removed offline, it does not come back on the next sync', () async {
      cloud.inbox = [notice('srv', at: now, cloud: true)];
      await center.sync();
      cloud.offline = true;
      await center.remove('srv');
      expect(store.savedTombstones, {'srv'});

      cloud.offline = false;
      await center.sync();
      await pumpEventQueue();
      expect(center.items, isEmpty);
      expect(cloud.removed, ['srv']);
    });
  });

  group('sync', () {
    test('server messages are added and kept when offline', () async {
      cloud.inbox = [notice('srv', at: now, cloud: true, title: 'From the team')];
      await center.sync();
      cloud.offline = true;
      await center.sync();
      expect(center.items.single.title, 'From the team');
      expect(store.saved['srv']!.cloud, isTrue);
    });

    test('read here while offline: stays read and the server is told again', () async {
      cloud.inbox = [notice('srv', at: now, cloud: true)];
      await center.sync();
      cloud.offline = true;
      await center.markRead('srv');
      cloud.offline = false;
      await center.sync();
      await pumpEventQueue();
      expect(center.items.single.read, isTrue);
      expect(cloud.markedRead.last, ['srv']);
    });

    test('a message removed on another phone goes here too', () async {
      cloud.inbox = [
        notice('new', at: now, cloud: true),
        notice('old', at: now.subtract(const Duration(days: 1)), cloud: true),
      ];
      await center.sync();
      cloud.inbox = [cloud.inbox.last];
      await center.sync();
      expect(center.items.map((n) => n.id), ['old']);
    });

    test('older messages past the server window are kept', () async {
      cloud.inbox = [notice('older', at: now.subtract(const Duration(days: 3)), cloud: true)];
      await center.sync();
      cloud.inbox = [notice('newer', at: now, cloud: true)];
      await center.sync();
      expect(center.items.map((n) => n.id), ['newer', 'older']);
    });
  });

  test('old notices are pruned on load', () async {
    store.saved['ancient'] = notice('ancient', at: now.subtract(const Duration(days: 91)));
    store.saved['recent'] = notice('recent', at: now.subtract(const Duration(days: 5)));
    await center.load();
    expect(center.items.map((n) => n.id), ['recent']);
    expect(store.saved.keys, ['recent']);
  });

  test('signing out empties the inbox and withdraws the alerts', () async {
    await center.apply(plan([notice('trial-a', at: later)], alerts: {'trial-a'}));
    await center.add(notice('b', at: now));
    store.savedTombstones = {'x'};
    await center.clear();
    expect(center.items, isEmpty);
    expect(store.saved, isEmpty);
    expect(store.savedTombstones, isEmpty);
    expect(alerts.scheduled, isEmpty);
  });

  test('settings are loaded from the store', () async {
    store.savedSettings = const NotificationSettings(streakAlerts: false, reminderHour: 7);
    await center.load();
    expect(center.settings.streakAlerts, isFalse);
    expect(center.settings.reminderLabel, '7:30 AM');
  });

  test('notices survive a round trip through the store format', () {
    final n = AppNotification(
      id: 'x', kind: NotificationKind.billing, title: 'T', body: 'B',
      at: DateTime(2026, 12, 10, 9, 30), read: true, action: '/billing', cloud: true,
    );
    final back = AppNotification.fromMap(n.toMap())!;
    expect((back.id, back.kind, back.at, back.read, back.action, back.cloud),
        (n.id, n.kind, n.at, n.read, n.action, n.cloud));
    expect(AppNotification.fromMap({'id': 1}), isNull);
  });

  test('server messages are read as UTC', () {
    final n = AppNotification.fromServer({
      'id': 'a', 'kind': 'coach', 'title': 'T', 'body': 'B',
      'created_at': '2026-12-10T08:00:00', 'read': false, 'action': null,
    })!;
    expect(n.at, DateTime.utc(2026, 12, 10, 8).toLocal());
    expect((n.kind, n.cloud), (NotificationKind.coach, true));
    expect(AppNotification.fromServer({'id': 'a', 'kind': 'nope', 'title': 'T', 'body': 'B',
        'created_at': '2026-12-10T08:00:00Z'})!.kind, NotificationKind.team);
  });
}
