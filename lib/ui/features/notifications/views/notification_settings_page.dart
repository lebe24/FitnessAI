import 'dart:async';

import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/notifications/notification_feeds.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/notifications/views/notification_visuals.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

/// Notification settings (designs 46 and 46b).
///
/// Only what the app really controls is a switch: the lock screen reminders
/// it schedules on the phone. Inbox messages always arrive, and the screen
/// says so, rather than offering switches that would do nothing.
class NotificationSettingsPage extends StatefulWidget {
  final NotificationCenter? center;
  final NotificationFeeds? feeds;

  /// Opens iOS Settings for BeFit; replaced in tests.
  final Future<void> Function()? openSystemSettings;

  const NotificationSettingsPage({super.key, this.center, this.feeds, this.openSystemSettings});

  @override
  State<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage> {
  late final NotificationCenter _center = widget.center ?? sl<NotificationCenter>();
  late final NotificationFeeds? _feeds =
      widget.feeds ?? (sl.isRegistered<NotificationFeeds>() ? sl<NotificationFeeds>() : null);

  bool? _allowed;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    unawaited(_center.load().then((_) {
      if (mounted) setState(() {});
    }));
    unawaited(_check());
    // Back from iOS Settings: look again.
    _life = AppLifecycleListener(onResume: () => unawaited(_check()));
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final allowed = await _center.alerts.allowed();
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _save(NotificationSettings next, String setting, bool on) async {
    Analytics.track(AnalyticsEvents.notificationSettingChanged, {'setting': setting, 'on': on});
    final feeds = _feeds;
    await (feeds != null ? feeds.settingsChanged(next) : _center.updateSettings(next));
    if (mounted) setState(() {});
  }

  Future<void> _pickTime(NotificationSettings s) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: s.reminderHour, minute: s.reminderMinute),
      helpText: 'Training day reminder',
      builder: (context, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: kNotifLime,
            onPrimary: Colors.black,
            surface: kNotifCard,
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    await _save(s.copyWith(reminderHour: picked.hour, reminderMinute: picked.minute),
        'reminder_time', true);
  }

  Future<void> _openSettings() async {
    final open = widget.openSystemSettings;
    if (open != null) return open();
    await launchUrl(Uri.parse('app-settings:'));
  }

  @override
  Widget build(BuildContext context) {
    final s = _center.settings;
    return Scaffold(
      backgroundColor: kNotifSurface,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
          children: [
            Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Back',
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => Navigator.of(context).maybePop(),
                    radius: 28,
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: kNotifCard,
                        shape: BoxShape.circle,
                        border: Border.all(color: kNotifBorder),
                      ),
                      child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    'Notifications',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 46),
              ],
            ),
            const SizedBox(height: 22),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              child: _allowed == false
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 22),
                      child: _OffInSystem(onOpen: _openSettings),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            const _Section('ON YOUR LOCK SCREEN'),
            _Group(children: [
              _Toggle(
                key: const Key('toggle-trial'),
                kind: NotificationKind.trial,
                title: 'Trial reminders',
                subtitle: 'Two days and one day before a free trial is charged',
                value: s.trialAlerts,
                dimmed: _allowed == false,
                onChanged: (on) => _save(s.copyWith(trialAlerts: on), 'trial_alerts', on),
              ),
              _Toggle(
                key: const Key('toggle-streak'),
                kind: NotificationKind.streak,
                title: 'Training day reminders',
                subtitle: 'On days your plan has a workout you have not logged',
                value: s.streakAlerts,
                dimmed: _allowed == false,
                onChanged: (on) => _save(s.copyWith(streakAlerts: on), 'streak_alerts', on),
              ),
              _TimeRow(
                label: 'Reminder time',
                value: s.reminderLabel,
                enabled: s.streakAlerts,
                onTap: () => _pickTime(s),
              ),
            ]),
            const SizedBox(height: 26),
            const _Section('ALWAYS IN YOUR INBOX'),
            const _Group(children: [
              _InfoRow(kind: NotificationKind.billing, title: 'Billing', subtitle: 'Payment problems and plan changes'),
              _InfoRow(kind: NotificationKind.coach, title: 'AI coach', subtitle: 'Daily motivation and video reports'),
              _InfoRow(kind: NotificationKind.team, title: 'BeFit team', subtitle: 'News and messages from us'),
            ]),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                'These arrive in your inbox when you open BeFit. Turning a reminder off '
                'stops its lock screen alert; trial notices still show in your inbox.',
                style: GoogleFonts.poppins(fontSize: 12.5, height: 1.5, color: kNotifFaint),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OffInSystem extends StatelessWidget {
  final VoidCallback onOpen;
  const _OffInSystem({required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('notifications-off-banner'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFFFB020).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFFFB020).withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.notifications_off_rounded, color: Color(0xFFFFB020), size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Notifications are off for BeFit',
                  style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Reminders cannot reach your lock screen until you turn them on in iOS Settings. '
            'Your inbox still works.',
            style: GoogleFonts.poppins(fontSize: 13, height: 1.45, color: kNotifDim),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: onOpen,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(color: kNotifLime, borderRadius: BorderRadius.circular(22)),
              child: Text(
                'Open Settings',
                style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String text;
  const _Section(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.6, color: kNotifFaint),
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: kNotifCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: kNotifBorder),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18, color: kNotifBorder),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _KindTile extends StatelessWidget {
  final NotificationKind kind;
  const _KindTile(this.kind);

  @override
  Widget build(BuildContext context) {
    final look = notificationLook(kind);
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: look.color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(look.icon, color: look.color, size: 21),
    );
  }
}

class _Toggle extends StatelessWidget {
  final NotificationKind kind;
  final String title;
  final String subtitle;
  final bool value;
  final bool dimmed;
  final ValueChanged<bool> onChanged;

  const _Toggle({
    super.key,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.dimmed,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Opacity(
        opacity: dimmed ? 0.55 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              _KindTile(kind),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: GoogleFonts.poppins(fontSize: 12.5, height: 1.35, color: kNotifDim)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch.adaptive(
                value: value,
                onChanged: onChanged,
                activeThumbColor: Colors.black,
                activeTrackColor: kNotifLime,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  final String label;
  final String value;
  final bool enabled;
  final VoidCallback onTap;
  const _TimeRow({required this.label, required this.value, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label, $value',
      excludeSemantics: true,
      child: InkWell(
        key: const Key('reminder-time'),
        onTap: enabled ? onTap : null,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: enabled ? 1 : 0.4,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(72, 16, 16, 16),
            child: Row(
              children: [
                Expanded(child: Text(label, style: GoogleFonts.poppins(fontSize: 14.5, color: Colors.white))),
                Text(value, style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w700, color: kNotifLime)),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right_rounded, color: kNotifFaint, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final NotificationKind kind;
  final String title;
  final String subtitle;
  const _InfoRow({required this.kind, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(
          children: [
            _KindTile(kind),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: GoogleFonts.poppins(fontSize: 12.5, color: kNotifDim)),
                ],
              ),
            ),
            Text('Always on', style: GoogleFonts.poppins(fontSize: 12.5, color: kNotifFaint)),
          ],
        ),
      ),
    );
  }
}
