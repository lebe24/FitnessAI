// Design-review entry point for the notifications inbox. Not part of the app:
// it uses sample notices kept in memory, so nothing is sent or saved, and the
// buttons under a notice say what they would open instead of opening it.
//
//   flutter run -t lib/notifications_preview.dart -d <device>
import 'dart:async';

import 'package:fitness/data/services/motivation/motivation_notification_service.dart';
import 'package:fitness/data/services/notifications/notice_rules.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/notifications/notification_cloud.dart';
import 'package:fitness/data/services/notifications/notification_store.dart';
import 'package:fitness/data/services/notifications/phone_alerts.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/core/constants/assets.dart';
import 'package:fitness/ui/features/notifications/views/notification_bell.dart';
import 'package:fitness/ui/features/notifications/views/notification_visuals.dart';
import 'package:fitness/ui/features/notifications/views/notifications_page.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final center = NotificationCenter(
    store: _MemoryStore(),
    cloud: _SampleCloud(),
    // The real lock screen alerts, so Settings shows the phone's real permission.
    alerts: LocalPhoneAlerts(prepare: MotivationNotificationService().init),
  );
  unawaited(_seed(center));
  runApp(_App(center: center));
}

Future<void> _seed(NotificationCenter c) async {
  final now = DateTime.now();
  // The real rules, fed sample facts: a trial ending in two days, a free user
  // offered the trial, and a training day.
  await c.apply(billingNotices(
    BillingFacts(inTrial: true, willRenew: true, endsAt: now.add(const Duration(days: 1, hours: 20)), price: r'$9.99'),
    now,
  ));
  final offer = trialOfferNotice(free: true, eligible: true, trialLabel: '7-day', trialPhrase: '7 days',
      now: now.subtract(const Duration(minutes: 20)));
  if (offer != null) await c.add(offer);
  await c.add(AppNotification(
    id: 'report-demo', kind: NotificationKind.report,
    title: 'Your Incline Smith Press report is ready', body: '8 reps · set score 82/100.',
    at: now.subtract(const Duration(minutes: 45)), action: 'report:demo',
  ));
  await c.add(AppNotification(
    id: 'coach-demo', kind: NotificationKind.coach, title: 'Small steps, big lifts',
    body: 'Ten minutes of mobility before you train keeps your shoulders happy.',
    at: now.subtract(const Duration(hours: 3)),
  ));
  await c.add(AppNotification(
    id: 'streak-milestone-7', kind: NotificationKind.streak, title: '7-day streak',
    body: 'A full week of training days. Keep the chain going.',
    at: now.subtract(const Duration(days: 1, hours: 2)), action: '/streak', read: true,
  ));
  await c.add(AppNotification(
    id: 'billing-demo', kind: NotificationKind.billing, title: "Your payment didn't go through",
    body: 'The App Store could not charge you for BeFit AI Pro. Update your payment method in the App Store to keep Pro.',
    at: now.subtract(const Duration(days: 3)), action: '/billing', read: true,
  ));
  await c.sync();
}

class _App extends StatelessWidget {
  final NotificationCenter center;
  const _App({required this.center});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: kNotifSurface),
        home: _Home(center: center),
      );
}

/// Stands in for Home: the header with the bell, and a button that adds a new
/// notice so the count and the bell's swing can be seen.
class _Home extends StatefulWidget {
  final NotificationCenter center;
  const _Home({required this.center});

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  int _added = 0;

  void _open() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => NotificationsPage(
          center: widget.center,
          onAction: (context, n) async => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Preview: this would open ${notificationActionLabel(n.action)?.toLowerCase()}'),
          )),
        ),
      ));

  Future<void> _addOne() async {
    _added++;
    await widget.center.add(AppNotification(
      id: 'live-$_added',
      kind: NotificationKind.team,
      title: _added == 1 ? 'New: notifications inbox' : 'Message $_added from the BeFit team',
      body: 'Trial reminders, streak nudges and messages from your coach now live behind the bell.',
      at: DateTime.now(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  SizedBox(width: 70, height: 70, child: Image.asset(ImagePath.appLogo,
                      errorBuilder: (_, __, ___) => const SizedBox())),
                  NotificationBell(center: widget.center, onTap: _open),
                ],
              ),
              const SizedBox(height: 14),
              Text('Good morning', style: GoogleFonts.poppins(fontSize: 15, color: kNotifDim)),
              Text('Athlete', style: GoogleFonts.poppins(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white)),
              const SizedBox(height: 28),
              Text('Notifications preview', style: GoogleFonts.poppins(fontSize: 13, color: kNotifFaint)),
              const SizedBox(height: 10),
              FilledButton(
                key: const Key('add-notice'),
                style: FilledButton.styleFrom(backgroundColor: kNotifLime, foregroundColor: Colors.black),
                onPressed: _addOne,
                child: Text('Send a team message', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemoryStore implements NotificationStore {
  final Map<String, AppNotification> _items = {};
  NotificationSettings _settings = const NotificationSettings();
  Set<String> _tombstones = {};
  final Set<String> _once = {};

  @override
  Future<List<AppNotification>> all() async => _items.values.toList();
  @override
  Future<void> putAll(Iterable<AppNotification> items) async {
    for (final n in items) {
      _items[n.id] = n;
    }
  }

  @override
  Future<void> remove(Iterable<String> ids) async => ids.forEach(_items.remove);
  @override
  Future<NotificationSettings> settings() async => _settings;
  @override
  Future<void> saveSettings(NotificationSettings settings) async => _settings = settings;
  @override
  Future<Set<String>> tombstones() async => {..._tombstones};
  @override
  Future<void> saveTombstones(Set<String> ids) async => _tombstones = {...ids};
  @override
  Future<bool> claimOnce(String key) async => _once.add(key);
}

/// Two server messages, as the team would send them.
class _SampleCloud implements NotificationCloud {
  final List<AppNotification> _inbox = [
    AppNotification(
      id: 'srv-1', kind: NotificationKind.team, title: 'New: video form reports',
      body: 'Film a set and get a full technique report back in minutes.',
      at: DateTime.now().subtract(const Duration(days: 1, hours: 5)), action: '/workout-videos', cloud: true,
    ),
  ];

  @override
  Future<List<AppNotification>> fetch() async => _inbox;
  @override
  Future<void> markRead(List<String> ids) async {}
  @override
  Future<void> markAllRead() async {}
  @override
  Future<void> remove(String id) async => _inbox.removeWhere((n) => n.id == id);
}
