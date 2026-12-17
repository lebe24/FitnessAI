import 'dart:math' as math;

import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/ui/features/notifications/views/notification_visuals.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The bell in the Home header, with the unread count (design 44).
///
/// When the count goes up while it is on screen, the bell swings once and the
/// badge pops in, so a new notice is noticed without a sound or a banner.
class NotificationBell extends StatefulWidget {
  final NotificationCenter center;
  final VoidCallback onTap;

  const NotificationBell({super.key, required this.center, required this.onTap});

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  // A damped swing about the bell's top: right, left, smaller right, rest.
  late final Animation<double> _swing = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0, end: 0.32), weight: 1),
    TweenSequenceItem(tween: Tween(begin: 0.32, end: -0.26), weight: 2),
    TweenSequenceItem(tween: Tween(begin: -0.26, end: 0.16), weight: 2),
    TweenSequenceItem(tween: Tween(begin: 0.16, end: -0.08), weight: 2),
    TweenSequenceItem(tween: Tween(begin: -0.08, end: 0), weight: 1),
  ]).animate(CurvedAnimation(parent: _ring, curve: Curves.easeOut));

  late int _count = widget.center.unread;

  @override
  void initState() {
    super.initState();
    widget.center.addListener(_onChange);
  }

  @override
  void didUpdateWidget(NotificationBell old) {
    super.didUpdateWidget(old);
    if (old.center != widget.center) {
      old.center.removeListener(_onChange);
      widget.center.addListener(_onChange);
      _count = widget.center.unread;
    }
  }

  void _onChange() {
    final next = widget.center.unread;
    if (next == _count || !mounted) return;
    final more = next > _count;
    setState(() => _count = next);
    if (more && !MediaQuery.of(context).disableAnimations) _ring.forward(from: 0);
  }

  @override
  void dispose() {
    widget.center.removeListener(_onChange);
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = _count == 0
        ? 'Notifications'
        : 'Notifications, $_count unread';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: 'Notifications',
        child: GestureDetector(
          key: const Key('notification-bell'),
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 56,
            height: 56,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: kNotifCard,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _count > 0
                          ? kNotifLime.withValues(alpha: 0.35)
                          : Colors.white.withValues(alpha: 0.10),
                      width: 1.2,
                    ),
                  ),
                  child: RotationTransition(
                    turns: _swing.drive(Tween(begin: 0, end: 1 / (2 * math.pi))),
                    alignment: const Alignment(0, -0.55),
                    child: Icon(
                      _count > 0
                          ? Icons.notifications_rounded
                          : Icons.notifications_none_rounded,
                      size: 23,
                      color: Colors.white,
                    ),
                  ),
                ),
                Positioned(
                  top: -1,
                  right: -1,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutBack,
                    transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                    child: _count == 0
                        ? const SizedBox.shrink(key: ValueKey('none'))
                        : _Badge(key: ValueKey(_count), count: _count),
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

class _Badge extends StatelessWidget {
  final int count;
  const _Badge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: kNotifLime,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: kNotifSurface, width: 2),
      ),
      child: Text(
        count > 9 ? '9+' : '$count',
        style: GoogleFonts.poppins(
          fontSize: 11,
          height: 1,
          fontWeight: FontWeight.w800,
          color: Colors.black,
        ),
      ),
    );
  }
}
