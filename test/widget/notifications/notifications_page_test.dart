import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/features/notifications/views/notification_bell.dart';
import 'package:fitness/ui/features/notifications/views/notification_settings_page.dart';
import 'package:fitness/ui/features/notifications/views/notifications_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../unit/notifications/fakes.dart';

void main() {
  late MemoryStore store;
  late FakeCloud cloud;
  late FakeAlerts alerts;
  late NotificationCenter center;
  final now = DateTime.now();

  setUp(() {
    store = MemoryStore();
    cloud = FakeCloud();
    alerts = FakeAlerts();
    center = NotificationCenter(store: store, cloud: cloud, alerts: alerts);
  });
  tearDown(() => center.dispose());

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> seed() async {
    await center.add(notice('trial', at: now, kind: NotificationKind.trial,
        title: 'Your trial ends in 2 days', action: '/billing'));
    await center.add(notice('coach', at: now.subtract(const Duration(minutes: 5)),
        kind: NotificationKind.coach, title: 'Deload week'));
    await center.add(notice('team', at: now.subtract(const Duration(days: 1)),
        kind: NotificationKind.team, title: 'New: form reports', read: true));
  }

  group('bell', () {
    testWidgets('shows the unread count and swings when it goes up', (t) async {
      var taps = 0;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: NotificationBell(center: center, onTap: () => taps++))),
      ));
      expect(find.bySemanticsLabel('Notifications'), findsOneWidget);
      expect(find.text('1'), findsNothing);

      await center.add(notice('a', at: now));
      await settle(t);
      expect(find.text('1'), findsOneWidget);
      expect(find.bySemanticsLabel('Notifications, 1 unread'), findsOneWidget);

      for (var i = 0; i < 10; i++) {
        await center.add(notice('n$i', at: now));
      }
      await settle(t);
      expect(find.text('9+'), findsOneWidget);

      await t.tap(find.byKey(const Key('notification-bell')));
      expect(taps, 1);
    });
  });

  group('inbox', () {
    Future<List<AppNotification>> show(WidgetTester t) async {
      final opened = <AppNotification>[];
      await t.pumpWidget(MaterialApp(
        home: NotificationsPage(
          center: center,
          onAction: (_, n) async => opened.add(n),
        ),
      ));
      await settle(t);
      return opened;
    }

    testWidgets('grouped by day, newest first, with the unread count', (t) async {
      await seed();
      await show(t);
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('YESTERDAY'), findsOneWidget);
      expect(find.text('2 unread'), findsOneWidget);
      final trial = t.getTopLeft(find.text('Your trial ends in 2 days')).dy;
      final coach = t.getTopLeft(find.text('Deload week')).dy;
      expect(trial, lessThan(coach));
      expect(find.text('Open Billing'), findsOneWidget);
    });

    testWidgets('a filter chip shows only its kind', (t) async {
      await seed();
      await show(t);
      await t.tap(find.text('Billing'));
      await settle(t);
      expect(find.text('Your trial ends in 2 days'), findsOneWidget);
      expect(find.text('Deload week'), findsNothing);

      await t.tap(find.text('BeFit team'));
      await settle(t);
      expect(find.text('New: form reports'), findsOneWidget);
      expect(find.text('Your trial ends in 2 days'), findsNothing);
    });

    testWidgets('mark all read clears the count', (t) async {
      await seed();
      await show(t);
      await t.tap(find.text('Mark all read'));
      await settle(t);
      expect(center.unread, 0);
      expect(find.text('All read'), findsOneWidget);
    });

    testWidgets('tapping a notice marks it read and opens its action', (t) async {
      await seed();
      final opened = await show(t);
      await t.tap(find.text('Your trial ends in 2 days'));
      await settle(t);
      expect(opened.map((n) => n.id), ['trial']);
      expect(center.unread, 1);
    });

    testWidgets('swiping a notice removes it', (t) async {
      await seed();
      await show(t);
      await t.drag(find.byKey(const ValueKey('notification-coach')), const Offset(-600, 0));
      await settle(t);
      expect(find.text('Deload week'), findsNothing);
      expect(store.saved.containsKey('coach'), isFalse);
      expect(find.text('Notification removed'), findsOneWidget);
    });

    testWidgets('the trial offer has a Start free trial button', (t) async {
      await center.add(notice('offer-trial', at: now, kind: NotificationKind.trial,
          title: 'Your 7-day free trial is waiting', action: '/start-trial'));
      final opened = await show(t);
      expect(find.text('Start free trial'), findsOneWidget);
      await t.tap(find.text('Start free trial'));
      await settle(t);
      expect(opened.single.action, '/start-trial');
    });

    testWidgets('empty inbox says what will show up', (t) async {
      await show(t);
      expect(find.text("You're all caught up"), findsOneWidget);
      expect(find.textContaining('Trial reminders, streak nudges'), findsOneWidget);
      expect(find.text('Mark all read'), findsNothing);
    });

    testWidgets('an empty filter is named', (t) async {
      await seed();
      await show(t);
      await t.tap(find.text('Streak'));
      await settle(t);
      expect(find.text('Nothing in Streak yet'), findsOneWidget);
    });

    testWidgets('server messages are fetched when it opens', (t) async {
      cloud.inbox = [notice('srv', at: now, cloud: true, title: 'Hello from BeFit')];
      await show(t);
      expect(find.text('Hello from BeFit'), findsOneWidget);
    });
  });

  group('settings', () {
    Future<List<String>> show(WidgetTester t) async {
      final opened = <String>[];
      await t.pumpWidget(MaterialApp(
        home: NotificationSettingsPage(
          center: center,
          openSystemSettings: () async => opened.add('settings'),
        ),
      ));
      await settle(t);
      return opened;
    }

    testWidgets('the switches save the settings', (t) async {
      await show(t);
      expect(find.text('6:30 PM'), findsOneWidget);
      await t.tap(find.descendant(of: find.byKey(const Key('toggle-streak')), matching: find.byType(Switch)));
      await settle(t);
      expect(store.savedSettings.streakAlerts, isFalse);
      await t.tap(find.descendant(of: find.byKey(const Key('toggle-trial')), matching: find.byType(Switch)));
      await settle(t);
      expect(store.savedSettings.trialAlerts, isFalse);
    });

    testWidgets('when iOS blocks notifications it says so and links to Settings', (t) async {
      alerts.on = false;
      final opened = await show(t);
      expect(find.byKey(const Key('notifications-off-banner')), findsOneWidget);
      await t.tap(find.text('Open Settings'));
      expect(opened, ['settings']);
    });

    testWidgets('no banner when notifications are allowed', (t) async {
      await show(t);
      expect(find.byKey(const Key('notifications-off-banner')), findsNothing);
      expect(find.text('Always on'), findsNWidgets(3));
    });
  });
}
