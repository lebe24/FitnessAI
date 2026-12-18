import 'dart:async';

import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/notifications/notification_feeds.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/features/notifications/views/notification_settings_page.dart';
import 'package:fitness/ui/features/notifications/views/notification_visuals.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

/// The inbox (designs 45 and 45b): filter chips, grouped by day, swipe to remove.
class NotificationsPage extends StatefulWidget {
  final NotificationCenter center;
  final NotificationFeeds? feeds;

  /// Opens a notice's action; [openNotificationAction] when null.
  final Future<void> Function(BuildContext context, AppNotification n)? onAction;

  const NotificationsPage({super.key, required this.center, this.feeds, this.onAction});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  NotificationFilter _filter = NotificationFilter.all;

  /// Notices on screen when the page opened, animated in once.
  late final Set<String> _entering = widget.center.items.take(8).map((n) => n.id).toSet();

  @override
  void initState() {
    super.initState();
    Analytics.track(AnalyticsEvents.notificationsOpened, {
      'unread': widget.center.unread,
      'total': widget.center.items.length,
    });
    unawaited(widget.center.sync());
  }

  Future<void> _refresh() async {
    final feeds = widget.feeds;
    await (feeds != null ? feeds.refresh() : widget.center.sync());
  }

  Future<void> _open(AppNotification n) async {
    await widget.center.markRead(n.id);
    Analytics.track(AnalyticsEvents.notificationOpened, {
      'kind': n.kind.name,
      'action': n.action == null ? 'none' : n.action!.split(':').first,
    });
    if (!mounted || notificationActionLabel(n.action) == null) return;
    final open = widget.onAction;
    if (open != null) return open(context, n);
    await openNotificationAction(context, n.action!, streak: widget.feeds?.streak ?? 0);
  }

  Future<void> _remove(AppNotification n) async {
    await widget.center.remove(n.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Notification removed', style: GoogleFonts.poppins(fontSize: 13)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kNotifSurface,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.center,
          builder: (context, _) {
            final all = widget.center.items;
            final shown = all.where(_filter.matches).toList();
            final unread = widget.center.unread;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(onSettings: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => NotificationSettingsPage(center: widget.center, feeds: widget.feeds),
                    ))),
                _Chips(
                  selected: _filter,
                  counts: {
                    for (final f in NotificationFilter.values)
                      f: all.where((n) => !n.read && f.matches(n)).length,
                  },
                  onSelect: (f) => setState(() => _filter = f),
                ),
                if (all.isNotEmpty)
                  _UnreadRow(unread: unread, onMarkAll: unread == 0 ? null : widget.center.markAllRead),
                Expanded(
                  child: RefreshIndicator(
                    color: kNotifLime,
                    backgroundColor: kNotifCard,
                    onRefresh: _refresh,
                    child: shown.isEmpty
                        ? _Empty(filter: _filter, anyAtAll: all.isNotEmpty)
                        : _List(
                            items: shown,
                            entering: _entering,
                            onOpen: _open,
                            onRemove: _remove,
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ── Header ───────────────────────────────────────────────────────────────────

class _TopBar extends StatelessWidget {
  final VoidCallback onSettings;
  const _TopBar({required this.onSettings});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
      child: Row(
        children: [
          _RoundButton(
            icon: Icons.chevron_left_rounded,
            label: 'Back',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Text(
              'Notifications',
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          _RoundButton(icon: Icons.tune_rounded, label: 'Notification settings', onTap: onSettings),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _RoundButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onTap,
          radius: 28,
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: kNotifCard,
              shape: BoxShape.circle,
              border: Border.all(color: kNotifBorder),
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _Chips extends StatelessWidget {
  final NotificationFilter selected;
  final Map<NotificationFilter, int> counts;
  final ValueChanged<NotificationFilter> onSelect;
  const _Chips({required this.selected, required this.counts, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          for (final f in NotificationFilter.values) ...[
            _Chip(
              label: f.label,
              unread: f == NotificationFilter.all ? 0 : counts[f] ?? 0,
              selected: f == selected,
              onTap: () => onSelect(f),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final int unread;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({required this.label, required this.unread, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? kNotifLime : kNotifCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? kNotifLime : kNotifBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.poppins(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.black : Colors.white,
                ),
              ),
              if (unread > 0) ...[
                const SizedBox(width: 6),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? Colors.black : kNotifLime,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _UnreadRow extends StatelessWidget {
  final int unread;
  final VoidCallback? onMarkAll;
  const _UnreadRow({required this.unread, required this.onMarkAll});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 14, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              unread == 0 ? 'All read' : '$unread unread',
              style: GoogleFonts.poppins(fontSize: 13, color: kNotifDim),
            ),
          ),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: onMarkAll == null ? 0 : 1,
            child: TextButton(
              onPressed: onMarkAll,
              child: Text(
                'Mark all read',
                style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: kNotifLime),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── List ─────────────────────────────────────────────────────────────────────

class _List extends StatelessWidget {
  final List<AppNotification> items;
  final Set<String> entering;
  final ValueChanged<AppNotification> onOpen;
  final ValueChanged<AppNotification> onRemove;
  const _List({required this.items, required this.entering, required this.onOpen, required this.onRemove});

  static String dayLabel(DateTime at, DateTime now) {
    final day = DateTime(at.year, at.month, at.day);
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'TODAY';
    if (diff == 1) return 'YESTERDAY';
    if (diff < 7) return DateFormat('EEEE').format(at).toUpperCase();
    return DateFormat(at.year == now.year ? 'EEE, MMM d' : 'MMM d, yyyy').format(at).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rows = <Widget>[];
    String? lastDay;
    var index = 0;
    for (final n in items) {
      final day = dayLabel(n.at, now);
      if (day != lastDay) {
        rows.add(_DayLabel(day));
        lastDay = day;
      }
      rows.add(_Enter(
        key: ValueKey('enter-${n.id}'),
        animate: entering.contains(n.id),
        index: index++,
        child: _Swipe(
          notification: n,
          onRemove: () => onRemove(n),
          child: _Card(notification: n, onTap: () => onOpen(n), onRemove: () => onRemove(n)),
        ),
      ));
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
      children: rows,
    );
  }
}

class _DayLabel extends StatelessWidget {
  final String text;
  const _DayLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: GoogleFonts.poppins(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.6,
            color: kNotifFaint,
          ),
        ),
      ),
    );
  }
}

/// Fades and lifts a card in, a little after the one above it.
class _Enter extends StatefulWidget {
  final bool animate;
  final int index;
  final Widget child;
  const _Enter({super.key, required this.animate, required this.index, required this.child});

  @override
  State<_Enter> createState() => _EnterState();
}

class _EnterState extends State<_Enter> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 560));

  // Each card starts 35 ms after the one above; the first eight only.
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Interval(0.0625 * widget.index.clamp(0, 7), 1, curve: Curves.easeOutCubic),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.animate || MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else if (_c.status == AnimationStatus.dismissed) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: _t.value,
        child: Transform.translate(offset: Offset(0, 14 * (1 - _t.value)), child: child),
      ),
    );
  }
}

class _Swipe extends StatelessWidget {
  final AppNotification notification;
  final VoidCallback onRemove;
  final Widget child;
  const _Swipe({required this.notification, required this.onRemove, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Dismissible(
        key: ValueKey('swipe-${notification.id}'),
        direction: DismissDirection.endToStart,
        onDismissed: (_) => onRemove(),
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          decoration: BoxDecoration(
            color: kNotifDanger.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: kNotifDanger.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Remove',
                  style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: kNotifDanger)),
              const SizedBox(width: 8),
              const Icon(Icons.delete_outline_rounded, color: kNotifDanger, size: 22),
            ],
          ),
        ),
        child: child,
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final AppNotification notification;
  final VoidCallback onTap;
  final VoidCallback onRemove;
  const _Card({required this.notification, required this.onTap, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final n = notification;
    final look = notificationLook(n.kind);
    final action = notificationActionLabel(n.action);
    final time = DateFormat('h:mm a').format(n.at);
    return Semantics(
      button: true,
      label: '${n.read ? '' : 'Unread. '}${n.title}. ${n.body}. $time',
      excludeSemantics: true,
      // Swiping is not the only way: VoiceOver users get Remove in the actions rotor.
      customSemanticsActions: {const CustomSemanticsAction(label: 'Remove'): onRemove},
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('notification-${n.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(22),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            decoration: BoxDecoration(
              color: kNotifCard,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: n.read ? kNotifBorder : kNotifLime.withValues(alpha: 0.28),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: look.color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(look.icon, color: look.color, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              n.title,
                              style: GoogleFonts.poppins(
                                fontSize: 15,
                                height: 1.3,
                                fontWeight: n.read ? FontWeight.w500 : FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(time, style: GoogleFonts.poppins(fontSize: 12, color: kNotifFaint)),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            margin: EdgeInsets.only(left: n.read ? 0 : 8, top: 6),
                            width: n.read ? 0 : 8,
                            height: 8,
                            decoration: const BoxDecoration(color: kNotifLime, shape: BoxShape.circle),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        n.body,
                        style: GoogleFonts.poppins(
                          fontSize: 13.5,
                          height: 1.45,
                          color: Colors.white.withValues(alpha: n.read ? 0.55 : 0.75),
                        ),
                      ),
                      if (action != null) ...[
                        const SizedBox(height: 12),
                        _ActionPill(label: action, onTap: onTap),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _ActionPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kNotifLime.withValues(alpha: 0.55), width: 1.2),
        ),
        child: Text(
          label,
          style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: kNotifLime),
        ),
      ),
    );
  }
}

// ── Empty (design 45b) ───────────────────────────────────────────────────────

class _Empty extends StatefulWidget {
  final NotificationFilter filter;
  final bool anyAtAll;
  const _Empty({required this.filter, required this.anyAtAll});

  @override
  State<_Empty> createState() => _EmptyState();
}

class _EmptyState extends State<_Empty> with SingleTickerProviderStateMixin {
  // A slow glow behind the bell, so the empty screen does not look broken.
  late final AnimationController _glow =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _glow.value = 0.5;
    } else if (!_glow.isAnimating) {
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    final title = widget.anyAtAll && f != NotificationFilter.all
        ? 'Nothing in ${f.label} yet'
        : "You're all caught up";
    final body = switch (f) {
      NotificationFilter.billing => 'Trial reminders and anything about your subscription show up here.',
      NotificationFilter.streak => 'Training day reminders and streak milestones show up here.',
      NotificationFilter.coach => 'Messages from your AI coach and finished video reports show up here.',
      NotificationFilter.team => 'News and messages from the BeFit team show up here.',
      NotificationFilter.all =>
        'Trial reminders, streak nudges and messages from your coach and the BeFit team show up here.',
    };
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(40, 90, 40, 40),
      children: [
        Center(
          child: AnimatedBuilder(
            animation: _glow,
            builder: (context, child) => Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: kNotifCard,
                border: Border.all(color: kNotifLime.withValues(alpha: 0.18 + 0.2 * _glow.value)),
                boxShadow: [
                  BoxShadow(
                    color: kNotifLime.withValues(alpha: 0.05 + 0.12 * _glow.value),
                    blurRadius: 30 + 20 * _glow.value,
                  ),
                ],
              ),
              child: child,
            ),
            child: const Icon(Icons.notifications_none_rounded, color: kNotifLime, size: 46),
          ),
        ),
        const SizedBox(height: 28),
        Text(
          title,
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
        ),
        const SizedBox(height: 10),
        Text(
          body,
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(fontSize: 14, height: 1.5, color: kNotifDim),
        ),
      ],
    );
  }
}
