import 'package:fitness/data/services/notifications/notice_rules.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The trial ends on Dec 14 at 18:00, so Apple's cut-off is Dec 13 at 18:00.
  final end = DateTime(2026, 12, 14, 18);
  BillingFacts trial({bool willRenew = true, String? price = r'$9.99'}) =>
      BillingFacts(inTrial: true, willRenew: willRenew, endsAt: end, price: price);

  group('trial reminders', () {
    test('two reminders are set when the trial is still days away', () {
      final now = DateTime(2026, 12, 8, 9);
      final plan = billingNotices(trial(), now);
      expect(plan.notices.map((n) => (n.id, n.at)), [
        ('trial-ending-2026-12-14', DateTime(2026, 12, 12, 10)),
        ('trial-last-call-2026-12-14', DateTime(2026, 12, 13, 10)),
      ]);
      expect(plan.alerts, {'trial-ending-2026-12-14', 'trial-last-call-2026-12-14'});
      expect(plan.notices.first.title, 'Your trial ends in 2 days');
      expect(plan.notices.first.body, contains(r'Dec 14 at $9.99'));
      expect(plan.notices.last.body, contains('Cancel by 6:00 PM on Dec 13'));
      expect(plan.notices.every((n) => n.action == '/billing'), isTrue);
    });

    test('the day-before reminder is moved ahead of an early cut-off', () {
      // Ends at 08:00, so the cut-off is 08:00 the day before: 10:00 is too late.
      final early = BillingFacts(inTrial: true, willRenew: true, endsAt: DateTime(2026, 12, 14, 8));
      final plan = billingNotices(early, DateTime(2026, 12, 8));
      expect(plan.notices.last.at, DateTime(2026, 12, 13, 7));
      expect(plan.notices.last.body, isNot(contains(' at ')));
    });

    test('a first reminder whose time has passed is given now, with the days left', () {
      final now = DateTime(2026, 12, 13, 9);
      final plan = billingNotices(trial(), now);
      expect(plan.notices.first.at, now);
      expect(plan.notices.first.title, 'Your trial ends tomorrow');
      expect(plan.alerts, contains('trial-last-call-2026-12-14'));
      expect(plan.alerts, isNot(contains('trial-ending-2026-12-14')));
    });

    test('after the last call has passed only the catch-up notice is left', () {
      final plan = billingNotices(trial(), DateTime(2026, 12, 14, 12));
      expect(plan.notices.map((n) => n.id), ['trial-ending-2026-12-14']);
      expect(plan.notices.single.title, 'Your trial ends today');
      expect(plan.notices.single.body, contains('may not stop this one'));
      expect(plan.alerts, isEmpty);
    });

    test('a cancelled trial says so and sets no reminders', () {
      final plan = billingNotices(trial(willRenew: false), DateTime(2026, 12, 8));
      expect(plan.notices.map((n) => n.id), ['trial-cancelled-2026-12-14']);
      expect(plan.notices.single.body, contains('will not be charged'));
      expect(plan.alerts, isEmpty);
    });

    test('nothing once the trial is over', () {
      expect(billingNotices(trial(), DateTime(2026, 12, 15)).notices, isEmpty);
    });
  });

  group('billing', () {
    test('a cancelled paid plan says when Pro ends', () {
      final f = BillingFacts(paying: true, willRenew: false, endsAt: end);
      expect(billingNotices(f, DateTime(2026, 12, 1)).notices.single.title, 'Pro ends on Dec 14');
    });

    test('a renewing paid plan has nothing to say', () {
      final f = BillingFacts(paying: true, willRenew: true, endsAt: end);
      expect(billingNotices(f, DateTime(2026, 12, 1)).notices, isEmpty);
    });

    test('a failed payment is reported once per problem', () {
      final f = BillingFacts(paying: true, willRenew: true, endsAt: end,
          billingIssueAt: DateTime(2026, 12, 2, 4));
      final n = billingNotices(f, DateTime(2026, 12, 3)).notices.single;
      expect(n.id, 'billing-issue-2026-12-02');
      expect(n.kind, NotificationKind.billing);
    });
  });

  group('streak', () {
    final mon = DateTime(2026, 12, 14);
    final days = {
      mon: 'Upper body',
      DateTime(2026, 12, 16): 'Lower body',
      DateTime(2026, 12, 18): 'Full body',
    };
    NoticePlan plan({
      DateTime? now,
      Set<DateTime> done = const {},
      int streak = 4,
      NotificationSettings settings = const NotificationSettings(),
    }) =>
        streakNotices(
          streak: streak,
          completedDates: done,
          trainingDays: days,
          settings: settings,
          now: now ?? DateTime(2026, 12, 14, 9),
        );

    test('a reminder at the reminder time on each training day of the week', () {
      final p = plan();
      expect(p.notices.map((n) => (n.id, n.at)), [
        ('streak-day-2026-12-14', DateTime(2026, 12, 14, 18, 30)),
        ('streak-day-2026-12-16', DateTime(2026, 12, 16, 18, 30)),
        ('streak-day-2026-12-18', DateTime(2026, 12, 18, 18, 30)),
      ]);
      expect(p.alerts.length, 3);
      expect(p.notices.first.body, 'Log Upper body today to make it 5 days.');
      expect(p.notices[1].title, 'Lower body is on today');
    });

    test('no reminder for a day already trained, or one whose time has passed', () {
      expect(plan(done: {DateTime(2026, 12, 14, 7, 12)}).notices.map((n) => n.id),
          isNot(contains('streak-day-2026-12-14')));
      expect(plan(now: DateTime(2026, 12, 14, 19)).notices.map((n) => n.id),
          isNot(contains('streak-day-2026-12-14')));
    });

    test('a milestone is marked on the day it is reached', () {
      final p = plan(streak: 7, done: {mon});
      expect(p.notices.last.id, 'streak-milestone-7');
      expect(p.notices.last.title, '7-day streak');
      expect(p.alerts, isNot(contains('streak-milestone-7')));
      expect(plan(streak: 7).notices.map((n) => n.id), isNot(contains('streak-milestone-7')));
      expect(plan(streak: 8, done: {mon}).notices.where((n) => n.id.contains('milestone')), isEmpty);
    });

    test('nothing when streak reminders are off', () {
      expect(plan(streak: 7, done: {mon}, settings: const NotificationSettings(streakAlerts: false)).notices,
          isEmpty);
    });

    test('the reminder time follows the setting', () {
      final p = plan(settings: const NotificationSettings(reminderHour: 7, reminderMinute: 5),
          now: DateTime(2026, 12, 14, 6));
      expect(p.notices.first.at, DateTime(2026, 12, 14, 7, 5));
    });
  });

  group('free trial offer after onboarding', () {
    final now = DateTime(2026, 12, 17, 9);
    AppNotification? offer({bool free = true, bool eligible = true, String? label = '7-day'}) =>
        trialOfferNotice(free: free, eligible: eligible, trialLabel: label,
            trialPhrase: label == null ? null : '7 days', now: now);

    test('a free user who can get the trial is told, with a button that starts it', () {
      final n = offer()!;
      expect(n.id, trialOfferId);
      expect(n.title, 'Your 7-day free trial is waiting');
      expect(n.body, contains('free for 7 days'));
      expect(n.action, '/start-trial');
      expect(n.at, now);
    });

    test('nothing for Pro users, used-up trials, or a store with no trial', () {
      expect(offer(free: false), isNull);
      expect(offer(eligible: false), isNull);
      expect(offer(label: null), isNull);
    });
  });
}
