import 'package:fitness/domain/models/app_notification.dart';
import 'package:intl/intl.dart';

/// What the inbox should hold for one source right now. Worked out from the
/// source's state alone, so the rules are tested without a phone.
///
/// [family] is the id prefix of the notices that can wait for a later time: one
/// of them still waiting and no longer in [notices] is withdrawn, with its
/// phone alert. Delivered notices are never withdrawn: they happened.
class NoticePlan {
  final String family;
  final List<AppNotification> notices;

  /// Ids in [notices] that should also ring the phone when they are due.
  final Set<String> alerts;

  const NoticePlan(this.family, this.notices, {this.alerts = const {}});
}

String _day(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String _date(DateTime d) => DateFormat('MMM d').format(d);
String _time(DateTime d) => DateFormat('h:mm a').format(d);

DateTime _at(DateTime day, int hour, [int minute = 0]) =>
    DateTime(day.year, day.month, day.day, hour, minute);

// ── Trial and billing ────────────────────────────────────────────────────────

/// The subscription facts the trial and billing notices are made from.
class BillingFacts {
  final bool inTrial;
  final bool paying;

  /// False once the user has cancelled: the period still runs to [endsAt].
  final bool willRenew;
  final DateTime? endsAt;

  /// Localised, for example "$9.99", or null when it is not known.
  final String? price;

  /// When the App Store last failed to charge the user, if it has.
  final DateTime? billingIssueAt;

  const BillingFacts({
    this.inTrial = false,
    this.paying = false,
    this.willRenew = false,
    this.endsAt,
    this.price,
    this.billingIssueAt,
  });
}

/// Trial reminders, trial cancelled, payment failed and "Pro ends on".
///
/// Two trial reminders: 10:00 two days before the end, and the day before,
/// at 10:00 or an hour before Apple's cut-off (24 hours before the end),
/// whichever is first. A reminder whose time has passed is given now instead,
/// once, so someone who opens the app late still hears about it.
NoticePlan billingNotices(BillingFacts f, DateTime now) {
  final notices = <AppNotification>[];
  final alerts = <String>{};
  final end = f.endsAt;
  final price = f.price == null ? '' : ' at ${f.price}';

  if (f.inTrial && end != null && end.isAfter(now)) {
    final cutoff = end.subtract(const Duration(hours: 24));
    if (f.willRenew) {
      final first = _at(end.subtract(const Duration(days: 2)), 10);
      final dayBefore = _at(end.subtract(const Duration(days: 1)), 10);
      final lastCall = dayBefore.isBefore(cutoff.subtract(const Duration(hours: 1)))
          ? dayBefore
          : cutoff.subtract(const Duration(hours: 1));
      final key = _day(end);

      // The first reminder, now if its time has passed.
      final firstAt = first.isAfter(now) ? first : now;
      notices.add(AppNotification(
        id: 'trial-ending-$key',
        kind: NotificationKind.trial,
        title: _endsIn(end, firstAt),
        body: firstAt.isBefore(cutoff)
            ? 'BeFit AI Pro starts on ${_date(end)}$price. '
                'Cancel at least 24 hours before if you do not want it.'
            // Inside Apple's 24 hours: cancelling now may not stop this charge.
            : 'BeFit AI Pro starts at ${_time(end)} on ${_date(end)}$price. Apple needs '
                '24 hours to stop a charge, so cancelling now may not stop this one.',
        at: firstAt,
        action: '/billing',
      ));
      if (first.isAfter(now)) alerts.add('trial-ending-$key');

      if (lastCall.isAfter(now) && lastCall.isAfter(firstAt)) {
        notices.add(AppNotification(
          id: 'trial-last-call-$key',
          kind: NotificationKind.trial,
          title: 'Last day to cancel your trial',
          body: 'Cancel by ${_time(cutoff)} on ${_date(cutoff)} if you do not want '
              'BeFit AI Pro$price. Otherwise it starts on ${_date(end)}.',
          at: lastCall,
          action: '/billing',
        ));
        alerts.add('trial-last-call-$key');
      }
    } else {
      notices.add(AppNotification(
        id: 'trial-cancelled-${_day(end)}',
        kind: NotificationKind.trial,
        title: 'Trial cancelled',
        body: 'You keep Pro until ${_date(end)} and you will not be charged.',
        at: now,
        action: '/billing',
      ));
    }
  }

  if (f.paying && !f.inTrial && !f.willRenew && end != null && end.isAfter(now)) {
    notices.add(AppNotification(
      id: 'pro-ending-${_day(end)}',
      kind: NotificationKind.billing,
      title: 'Pro ends on ${_date(end)}',
      body: 'You cancelled, so you will not be charged again. Everything in Pro stays until then.',
      at: now,
      action: '/billing',
    ));
  }

  final issue = f.billingIssueAt;
  if (issue != null && (f.paying || f.inTrial)) {
    notices.add(AppNotification(
      id: 'billing-issue-${_day(issue)}',
      kind: NotificationKind.billing,
      title: "Your payment didn't go through",
      body: 'The App Store could not charge you for BeFit AI Pro. '
          'Update your payment method in the App Store to keep Pro.',
      at: now,
      action: '/billing',
    ));
  }
  return NoticePlan('trial-', notices, alerts: alerts);
}

/// The id of the "free trial is waiting" notice: one per install.
const trialOfferId = 'offer-trial';

/// After onboarding, a free user who can still get the store's free trial is
/// told it is waiting, with a button that starts it (Apple's own purchase
/// sheet states the terms). Null when there is nothing to offer.
///
/// [trialLabel] and [trialPhrase] are the store's own words, such as "7-day"
/// and "7 days", never written into the app: a trial the store does not offer
/// must not be promised.
AppNotification? trialOfferNotice({
  required bool free,
  required bool eligible,
  required String? trialLabel,
  required String? trialPhrase,
  required DateTime now,
}) {
  if (!free || !eligible || trialLabel == null || trialPhrase == null) return null;
  return AppNotification(
    id: trialOfferId,
    kind: NotificationKind.trial,
    title: 'Your $trialLabel free trial is waiting',
    body: 'Try every Pro feature free for $trialPhrase: the nutrition scanner, body '
        'composition, your AI coach and more. Cancel at least 24 hours before it ends '
        'and you pay nothing.',
    at: now,
    action: '/start-trial',
  );
}

String _endsIn(DateTime end, DateTime at) {
  final days = DateTime(end.year, end.month, end.day)
      .difference(DateTime(at.year, at.month, at.day))
      .inDays;
  if (days <= 0) return 'Your trial ends today';
  if (days == 1) return 'Your trial ends tomorrow';
  return 'Your trial ends in $days days';
}

// ── Streak ───────────────────────────────────────────────────────────────────

/// The same milestones the streak sheet counts towards.
const streakMilestones = [3, 7, 14, 30, 60, 100, 200, 365];

/// Training day reminders for the coming week, and streak milestones.
///
/// [trainingDays] maps a day (midnight) to the name of its workout, for the
/// days the plan has one. A reminder is set for each of those days that has
/// not been trained yet, at the user's reminder time. [streak] is the count of
/// days trained, as the streak sheet shows it.
NoticePlan streakNotices({
  required int streak,
  required Set<DateTime> completedDates,
  required Map<DateTime, String> trainingDays,
  required NotificationSettings settings,
  required DateTime now,
}) {
  if (!settings.streakAlerts) return const NoticePlan('streak-', []);
  final notices = <AppNotification>[];
  final alerts = <String>{};
  final today = DateTime(now.year, now.month, now.day);
  final done = completedDates.map((d) => DateTime(d.year, d.month, d.day)).toSet();

  for (var i = 0; i < 7; i++) {
    final day = DateTime(today.year, today.month, today.day + i);
    final workout = trainingDays[day];
    if (workout == null || done.contains(day)) continue;
    final at = _at(day, settings.reminderHour, settings.reminderMinute);
    if (!at.isAfter(now)) continue;
    final id = 'streak-day-${_day(day)}';
    final next = i == 0 ? streak + 1 : null;
    notices.add(AppNotification(
      id: id,
      kind: NotificationKind.streak,
      title: i == 0 ? "Today's workout is waiting" : '$workout is on today',
      body: next == null
          ? 'Log $workout to keep your streak growing.'
          : 'Log $workout today to make it $next ${next == 1 ? 'day' : 'days'}.',
      at: at,
      action: '/streak',
    ));
    alerts.add(id);
  }

  if (streakMilestones.contains(streak) && done.contains(today)) {
    notices.add(AppNotification(
      id: 'streak-milestone-$streak',
      kind: NotificationKind.streak,
      title: '$streak-day streak',
      body: _milestoneLine(streak),
      at: now,
      action: '/streak',
    ));
  }
  return NoticePlan('streak-', notices, alerts: alerts);
}

String _milestoneLine(int n) => switch (n) {
      3 => 'Three days of training. The habit is starting.',
      7 => 'A full week of training days. Keep the chain going.',
      14 => 'Two weeks of training. This is becoming routine.',
      30 => 'Thirty training days. That is real consistency.',
      _ => '$n training days. Few people get this far.',
    };
