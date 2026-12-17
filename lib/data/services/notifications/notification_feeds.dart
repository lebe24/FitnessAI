import 'dart:async';

import 'package:fitness/data/services/billing/access_policy.dart';
import 'package:fitness/data/services/billing/subscription_service.dart';
import 'package:fitness/data/services/motivation/motivation_notification_service.dart';
import 'package:fitness/data/services/notifications/notice_rules.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps the inbox fed: the subscription (trial and billing), the training
/// plan (streak), the daily AI motivation, finished video reports, and the
/// server's messages, fetched on launch, on sign in and whenever the app comes
/// back to the front.
class NotificationFeeds {
  final NotificationCenter center;
  final SubscriptionService subs;
  final AccessPolicy access;
  final SupabaseClient? supabase;

  NotificationFeeds({
    required this.center,
    required this.subs,
    required this.access,
    this.supabase,
  });

  AppLifecycleListener? _life;
  StreamSubscription<AuthState>? _auth;
  bool _started = false;

  /// The latest streak inputs from Home, kept so a settings change can redo them.
  ({int streak, Set<DateTime> done, Map<DateTime, String> days})? _lastStreak;

  int get streak => _lastStreak?.streak ?? 0;

  void start() {
    if (_started) return;
    _started = true;
    subs.addListener(_onSubscription);
    _life = AppLifecycleListener(onResume: () => unawaited(refresh()));
    _auth = supabase?.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedOut) {
        _lastStreak = null;
        unawaited(center.clear());
      } else if (state.event == AuthChangeEvent.signedIn) {
        unawaited(refresh());
      }
    });
    unawaited(refresh());
  }

  void stop() {
    subs.removeListener(_onSubscription);
    _life?.dispose();
    _auth?.cancel();
    _started = false;
  }

  Future<void> refresh() async {
    try {
      await center.load();
      await billing();
      final s = _lastStreak;
      if (s != null) await _applyStreak(s);
      await center.sync();
    } catch (e) {
      debugPrint('NotificationFeeds.refresh: $e');
    }
  }

  void _onSubscription() => unawaited(billing());

  /// Trial reminders and billing notices from the current subscription.
  Future<void> billing() async {
    // Nothing known yet (offline at launch, say): an empty plan would withdraw
    // reminders that are still right, so wait for the real state.
    if (subs.customerInfo == null) return;
    await center.apply(billingNotices(
      BillingFacts(
        inTrial: access.isTrialling,
        paying: access.isPaying,
        willRenew: subs.willRenew,
        endsAt: access.periodEndsAt,
        price: subs.activePriceString,
        billingIssueAt: subs.billingIssueAt,
      ),
      center.clock(),
    ));
    // Trial started or subscribed: the offer no longer applies.
    if (!access.isFree) await center.discard(trialOfferId);
  }

  /// Called when Home opens, so after onboarding: offers the free trial once to
  /// a free user who can still get it.
  Future<void> offerTrial() async {
    if (subs.customerInfo == null) return;
    if (!access.isFree) return center.discard(trialOfferId);
    final offer = subs.trialOffer();
    if (offer == null) return;
    final eligible = await subs.isEligibleForTrial();
    final notice = trialOfferNotice(
      free: access.isFree,
      eligible: eligible,
      trialLabel: offer.label,
      trialPhrase: offer.phrase,
      now: center.clock(),
    );
    if (notice != null) await center.addOnce(notice);
  }

  /// Training day reminders and milestones, from what Home has loaded.
  Future<void> streakChanged({
    required int streak,
    required Set<DateTime> completedDates,
    required Map<DateTime, String> trainingDays,
  }) {
    final s = (streak: streak, done: completedDates, days: trainingDays);
    _lastStreak = s;
    return _applyStreak(s);
  }

  Future<void> _applyStreak(({int streak, Set<DateTime> done, Map<DateTime, String> days}) s) async {
    await center.load();
    await center.apply(streakNotices(
      streak: s.streak,
      completedDates: s.done,
      trainingDays: s.days,
      settings: center.settings,
      now: center.clock(),
    ));
  }

  /// Applies new settings, then redoes the notices they change.
  Future<void> settingsChanged(NotificationSettings next) async {
    await center.updateSettings(next);
    final s = _lastStreak;
    if (s != null) await _applyStreak(s);
    await billing();
  }

  /// The daily AI motivation, each shown in the inbox at the time it arrives.
  void motivationScheduled(List<({DateTime at, MotivationMessage message})> scheduled) {
    final day = DateFormat('yyyy-MM-dd');
    unawaited(center.apply(NoticePlan('coach-daily-', [
      for (final s in scheduled)
        AppNotification(
          id: 'coach-daily-${day.format(s.at)}',
          kind: NotificationKind.coach,
          title: s.message.title,
          body: s.message.body,
          at: s.at,
        ),
    ])));
  }
}
