import 'dart:math' as math;

import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_widgets.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Colour for a 0 to 100 score, the same bands the report video uses.
Color reportScoreColor(int score) => score >= 85 ? kVideoLime : (score >= 70 ? kVideoAmber : kVideoRed);

/// One word for a set score, the same bands as the colour.
String reportGrade(int score) =>
    score >= 85 ? 'Solid technique' : (score >= 70 ? 'A good base' : 'Needs work');

const _kPanel = Color(0xFF0F1218);
const _kLine = Color(0xFF1E2330);
const _kTrack = Color(0xFF1A1F2B);
const _kMiss = kVideoRed;

TextStyle _label({Color color = kVideoDim}) =>
    GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: color);

TextStyle _num(double size, {Color color = Colors.white, FontWeight weight = FontWeight.w700}) =>
    GoogleFonts.poppins(
        fontSize: size, fontWeight: weight, height: 1.0, color: color, fontFeatures: const [FontFeature.tabularFigures()]);

// ── Reveal ────────────────────────────────────────────────────────────────────

/// Plays its builder's progress from 0 to 1 once, when it first scrolls into
/// view (or straight away when not in a scroll view). With "reduce motion" on,
/// or when drawn for the PDF, it starts at 1 and never moves.
class ReportReveal extends StatefulWidget {
  final Widget Function(BuildContext context, double t) builder;
  final Duration duration;

  const ReportReveal({
    super.key,
    required this.builder,
    this.duration = const Duration(milliseconds: 1100),
  });

  @override
  State<ReportReveal> createState() => _ReportRevealState();
}

class _ReportRevealState extends State<ReportReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  ScrollPosition? _position;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
      _started = true;
      return;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_check);
      _position = position?..addListener(_check);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (_started || !mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final screen = MediaQuery.sizeOf(context).height;
    if (top < screen * 0.92) {
      _started = true;
      _position?.removeListener(_check);
      _c.forward();
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_check);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _t, builder: (context, _) => widget.builder(context, _t.value));
}

/// [t] spread over a staggered slot: item [i] of [n] starts a little later.
double _stagger(double t, int i, int n, {double spread = 0.5}) {
  if (n <= 1) return t;
  final start = spread * i / (n - 1);
  return ((t - start) / (1 - spread)).clamp(0.0, 1.0);
}

/// A dark panel with a hairline edge, the container every section sits in.
class ReportPanel extends StatelessWidget {
  final String? eyebrow;
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;
  const ReportPanel({
    super.key,
    this.eyebrow,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 16),
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: _kPanel,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: _kLine),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (eyebrow != null || title != null || trailing != null) ...[
              // The side note sits on the small label line, so the title gets
              // the full width on a phone.
              if (eyebrow != null || trailing != null)
                Row(
                  children: [
                    Expanded(child: Text(eyebrow ?? '', style: _label())),
                    if (trailing != null) trailing!,
                  ],
                ),
              if ((eyebrow != null || trailing != null) && title != null) const SizedBox(height: 5),
              if (title != null)
                Text(title!, style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
              const SizedBox(height: 14),
            ],
            child,
          ],
        ),
      );
}

// ── Score hero ────────────────────────────────────────────────────────────────

/// The set score as a gauge that sweeps up and counts, with the grade beside it.
class ReportScoreHero extends StatelessWidget {
  final VideoReport report;
  const ReportScoreHero({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final color = reportScoreColor(r.setScore);
    final errors = r.errors.length;
    final watch = r.borderline.length;
    return ReportReveal(
      duration: const Duration(milliseconds: 1400),
      builder: (context, t) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          gradient: RadialGradient(
            center: const Alignment(-0.75, -0.6),
            radius: 1.25,
            colors: [color.withValues(alpha: 0.16 * t), _kPanel],
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: _GridPainter(opacity: 0.5 * t))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 18, 18),
              child: Row(
                children: [
                  Semantics(
                    label: 'Set score ${r.setScore} out of 100',
                    excludeSemantics: true,
                    child: SizedBox(
                      width: 132,
                      height: 132,
                      child: CustomPaint(
                        painter: _GaugePainter(value: r.setScore / 100 * t, color: color),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(height: 8),
                              Text('${(r.setScore * t).round()}',
                                  key: const Key('set-score'), style: _num(44, color: Colors.white)),
                              const SizedBox(height: 4),
                              Text('/ 100', style: GoogleFonts.inter(fontSize: 11, color: kVideoDim)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(12 * (1 - t), 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('SET SCORE', style: _label(color: color)),
                            const SizedBox(height: 6),
                            Text(reportGrade(r.setScore),
                                style: GoogleFonts.poppins(
                                    fontSize: 21, height: 1.15, fontWeight: FontWeight.w700, color: Colors.white)),
                            const SizedBox(height: 10),
                            _Meta(icon: Icons.repeat_rounded, text: '${r.repCount} rep${r.repCount == 1 ? '' : 's'}, every frame'),
                            _Meta(
                                icon: Icons.accessibility_new_rounded,
                                text: r.isMovement ? 'General movement check' : 'Bench and incline press rules'),
                            _Meta(icon: Icons.visibility_outlined, text: 'Body seen in ${r.foundInSetPct}% of the set'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                _Pill(
                                    text: errors == 0 ? 'Nothing to fix' : '$errors to fix',
                                    color: errors == 0 ? kVideoLime : _kMiss),
                                if (watch > 0) _Pill(text: '$watch to watch', color: kVideoAmber),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Meta({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Icon(icon, size: 13, color: kVideoDim),
            const SizedBox(width: 6),
            Expanded(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12, color: Colors.white.withValues(alpha: 0.75))),
            ),
          ],
        ),
      );
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;
  const _Pill({required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Text(text, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}

/// A 240° gauge with a tick every 10 points and a glowing arc for the score.
class _GaugePainter extends CustomPainter {
  final double value;
  final Color color;
  _GaugePainter({required this.value, required this.color});

  static const _start = math.pi * 5 / 6; // 150°
  static const _sweep = math.pi * 4 / 3; // 240°

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 8;
    final rect = Rect.fromCircle(center: c, radius: r);

    canvas.drawArc(
        rect,
        _start,
        _sweep,
        false,
        Paint()
          ..color = _kTrack
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round);

    for (var i = 0; i <= 10; i++) {
      final a = _start + _sweep * i / 10;
      final lit = i / 10 <= value + 0.001;
      final inner = r - (i % 5 == 0 ? 15 : 12);
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * inner,
        c + Offset(math.cos(a), math.sin(a)) * (r - 9),
        Paint()
          ..color = lit ? color.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.14)
          ..strokeWidth = i % 5 == 0 ? 2 : 1.2
          ..strokeCap = StrokeCap.round,
      );
    }

    if (value <= 0) return;
    final sweep = _sweep * value.clamp(0.0, 1.0);
    canvas.drawArc(
        rect,
        _start,
        sweep,
        false,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 16
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    canvas.drawArc(
        rect,
        _start,
        sweep,
        false,
        Paint()
          ..shader = SweepGradient(
            startAngle: _start,
            endAngle: _start + _sweep,
            colors: [color.withValues(alpha: 0.55), color],
            transform: const GradientRotation(0),
          ).createShader(rect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round);
    final tip = _start + sweep;
    canvas.drawCircle(c + Offset(math.cos(tip), math.sin(tip)) * r, 4.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.value != value || old.color != color;
}

/// A faint measuring grid behind the hero, like a lab readout.
class _GridPainter extends CustomPainter {
  final double opacity;
  _GridPainter({required this.opacity});

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.035 * opacity)
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 18) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (double y = 0; y < size.height; y += 18) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.opacity != opacity;
}

// ── Rep bars (under the video) ────────────────────────────────────────────────

/// A column per rep, as tall as its score, that grows in on first view. Tapping
/// one plays that rep; the rep the video is in is lit.
class ReportRepBars extends StatelessWidget {
  final List<ReportRep> reps;
  final int? current;
  final ValueChanged<ReportRep>? onTap;
  const ReportRepBars({super.key, required this.reps, this.current, this.onTap});

  static const double height = 132;

  @override
  Widget build(BuildContext context) => ReportReveal(
        builder: (context, t) => SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            itemCount: reps.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) => _RepBar(
              rep: reps[i],
              on: reps[i].rep == current,
              t: _stagger(t, i, reps.length, spread: 0.45),
              onTap: onTap == null ? null : () => onTap!(reps[i]),
            ),
          ),
        ),
      );
}

class _RepBar extends StatelessWidget {
  final ReportRep rep;
  final bool on;
  final double t;
  final VoidCallback? onTap;
  const _RepBar({required this.rep, required this.on, required this.t, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = reportScoreColor(rep.score);
    return Semantics(
      button: onTap != null,
      label: 'Rep ${rep.rep}, score ${rep.score}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          width: 54,
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
          decoration: BoxDecoration(
            color: on ? color.withValues(alpha: 0.10) : _kPanel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: on ? color : _kLine, width: on ? 1.6 : 1),
            boxShadow: on ? [BoxShadow(color: color.withValues(alpha: 0.28), blurRadius: 14)] : null,
          ),
          child: Column(
            children: [
              Text('${rep.score}', style: _num(15, color: color)),
              const SizedBox(height: 6),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: 14,
                      height: math.max(4.0, c.maxHeight * (rep.score / 100) * t),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [color.withValues(alpha: 0.35), color],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text('Rep ${rep.rep}', style: GoogleFonts.inter(fontSize: 10.5, color: on ? Colors.white : kVideoDim)),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Checks × reps ─────────────────────────────────────────────────────────────

/// Every scored check against every rep, as a grid of cells that light up in turn.
class ReportCheckGrid extends StatelessWidget {
  final VideoReport report;
  const ReportCheckGrid({super.key, required this.report});

  static Color cellColor(double? v) =>
      v == null ? Colors.transparent : (v >= 0.99 ? kVideoLime : (v >= 0.5 ? kVideoAmber : _kMiss));

  @override
  Widget build(BuildContext context) {
    final r = report;
    if (r.checks.isEmpty) return const SizedBox.shrink();
    final errors = {for (final c in r.errors) c.key};
    final watch = {for (final c in r.borderline) c.key};
    final cells = r.checks.length * r.reps.length;
    const cell = 22.0;
    const gap = 5.0;

    return ReportReveal(
      builder: (context, t) => ReportPanel(
        eyebrow: 'EVERY CHECK, EVERY REP',
        title: 'Where the points went',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(builder: (context, box) {
              final gridW = r.reps.length * (cell + gap);
              final labelW = math.max(110.0, math.min(170.0, box.maxWidth - gridW - 8));
              Widget row(Widget label, List<Widget> items) => Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(children: [
                      SizedBox(width: labelW, child: label),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const ClampingScrollPhysics(),
                          child: Row(children: items),
                        ),
                      ),
                    ]),
                  );
              return Column(
                children: [
                  row(
                    const SizedBox.shrink(),
                    [
                      for (final rep in r.reps)
                        SizedBox(
                          width: cell + gap,
                          child: Text('${rep.rep}',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w600, color: kVideoDim)),
                        ),
                    ],
                  ),
                  for (var ci = 0; ci < r.checks.length; ci++)
                    row(
                      Row(children: [
                        Flexible(
                          child: Text(r.checks[ci].label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(fontSize: 12, height: 1.25, color: Colors.white.withValues(alpha: 0.86))),
                        ),
                        if (errors.contains(r.checks[ci].key)) ...[
                          const SizedBox(width: 6),
                          const _Dot(color: _kMiss),
                        ] else if (watch.contains(r.checks[ci].key)) ...[
                          const SizedBox(width: 6),
                          const _Dot(color: kVideoAmber),
                        ],
                      ]),
                      [
                        for (var ri = 0; ri < r.reps.length; ri++)
                          Padding(
                            padding: const EdgeInsets.only(right: gap),
                            child: _Cell(
                              value: r.reps[ri].checkScores[r.checks[ci].key],
                              size: cell,
                              t: _stagger(t, ci * r.reps.length + ri, cells, spread: 0.7),
                            ),
                          ),
                      ],
                    ),
                ],
              );
            }),
            const SizedBox(height: 6),
            const Wrap(spacing: 14, runSpacing: 6, children: [
              _Legend(color: kVideoLime, text: 'Passed'),
              _Legend(color: kVideoAmber, text: 'Close'),
              _Legend(color: _kMiss, text: 'Missed'),
              _Legend(color: null, text: 'Not judged'),
            ]),
          ],
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  final double? value;
  final double size;
  final double t;
  const _Cell({required this.value, required this.size, required this.t});

  @override
  Widget build(BuildContext context) {
    final color = ReportCheckGrid.cellColor(value);
    final judged = value != null;
    return Transform.scale(
      scale: 0.6 + 0.4 * t,
      child: Opacity(
        opacity: t,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: judged ? color.withValues(alpha: 0.92) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: judged ? null : Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) =>
      Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _Legend extends StatelessWidget {
  final Color? color;
  final String text;
  const _Legend({required this.color, required this.text});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(3),
              border: color == null ? Border.all(color: Colors.white.withValues(alpha: 0.25)) : null,
            ),
          ),
          const SizedBox(width: 5),
          Text(text, style: GoogleFonts.inter(fontSize: 11, color: kVideoDim)),
        ],
      );
}

// ── Tempo ─────────────────────────────────────────────────────────────────────

/// Each rep's time split into down, hold and up, on one scale, so a slowing or
/// rushed rep stands out.
class ReportTempoBars extends StatelessWidget {
  final VideoReport report;
  const ReportTempoBars({super.key, required this.report});

  static const _down = Color(0xFF7FA300);
  static const _hold = Color(0xFF3A4152);

  @override
  Widget build(BuildContext context) {
    final r = report;
    if (r.reps.isEmpty) return const SizedBox.shrink();
    final longest = r.reps.map((x) => x.loweringS + x.pauseS + x.pressS).reduce(math.max);
    if (longest <= 0) return const SizedBox.shrink();
    final up = r.reps.map((x) => x.pressS).reduce((a, b) => a + b) / r.reps.length;
    final move = r.isMovement;
    return ReportReveal(
      builder: (context, t) => ReportPanel(
        eyebrow: 'TEMPO',
        title: 'How each rep was timed',
        trailing: Text(
          '${r.averageLowering.toStringAsFixed(1)} s ${move ? 'down' : 'lowering'} · ${up.toStringAsFixed(1)} s up',
          style: GoogleFonts.inter(fontSize: 11.5, color: kVideoDim),
        ),
        child: Column(
          children: [
            for (var i = 0; i < r.reps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  children: [
                    SizedBox(
                      width: 26,
                      child: Text('${r.reps[i].rep}',
                          style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: kVideoDim)),
                    ),
                    Expanded(
                      child: LayoutBuilder(builder: (context, c) {
                        final k = _stagger(t, i, r.reps.length, spread: 0.4);
                        final rep = r.reps[i];
                        double w(double s) => c.maxWidth * (s / longest) * k;
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Container(width: w(rep.loweringS), height: 12, color: _down),
                              Container(width: w(rep.pauseS), height: 12, color: _hold),
                              Container(width: w(rep.pressS), height: 12, color: kVideoLime),
                            ]),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 40,
                      child: Text(
                        '${(r.reps[i].loweringS + r.reps[i].pauseS + r.reps[i].pressS).toStringAsFixed(1)} s',
                        textAlign: TextAlign.right,
                        style: GoogleFonts.inter(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.8)),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 2),
            Wrap(spacing: 14, children: [
              _Legend(color: _down, text: move ? 'Down' : 'Lowering'),
              const _Legend(color: _hold, text: 'Hold'),
              _Legend(color: kVideoLime, text: move ? 'Up' : 'Press'),
            ]),
          ],
        ),
      ),
    );
  }
}

// ── Range or speed per rep ────────────────────────────────────────────────────

/// Range per rep (movement reports) or peak bar speed per rep (press reports),
/// as a line through each rep with the best one marked.
class ReportTrendChart extends StatelessWidget {
  final VideoReport report;
  const ReportTrendChart({super.key, required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final values = r.isMovement
        ? [for (final x in r.reps) x.rangeDeg?.toDouble()]
        : [for (final x in r.reps) x.peakSpeed > 0 ? x.peakSpeed : null];
    if (values.whereType<double>().length < 2) return const SizedBox.shrink();
    final present = values.whereType<double>().toList();
    final best = present.reduce(math.max);
    final avg = present.reduce((a, b) => a + b) / present.length;
    String fmt(double v) => r.isMovement ? '${v.round()}°' : '${v.toStringAsFixed(2)} m/s';

    return ReportReveal(
      builder: (context, t) => ReportPanel(
        eyebrow: r.isMovement ? 'RANGE' : 'BAR SPEED',
        title: r.isMovement ? 'Range used, rep by rep' : 'Peak speed up, rep by rep',
        trailing: Text('average ${fmt(avg)}', style: GoogleFonts.inter(fontSize: 11.5, color: kVideoDim)),
        child: SizedBox(
          height: 120,
          child: CustomPaint(
            size: Size.infinite,
            painter: _TrendPainter(
              values: values,
              labels: [for (final x in r.reps) '${x.rep}'],
              format: fmt,
              best: best,
              t: t,
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<double?> values;
  final List<String> labels;
  final String Function(double) format;
  final double best;
  final double t;
  _TrendPainter({required this.values, required this.labels, required this.format, required this.best, required this.t});

  @override
  void paint(Canvas canvas, Size size) {
    const top = 20.0;
    const bottom = 18.0;
    final present = values.whereType<double>().toList();
    final lo = present.reduce(math.min);
    final hi = present.reduce(math.max);
    final span = math.max(hi - lo, hi * 0.15).clamp(0.0001, double.infinity);
    final floor = math.max(0.0, lo - span * 0.35);
    final h = size.height - top - bottom;
    final n = values.length;
    double x(int i) => n == 1 ? size.width / 2 : 10 + (size.width - 20) * i / (n - 1);
    double y(double v) => top + h * (1 - ((v - floor) / (hi - floor + span * 0.1)));

    // Baseline and rep labels.
    final base = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, top + h), Offset(size.width, top + h), base);
    for (var i = 0; i < n; i++) {
      _text(canvas, labels[i], Offset(x(i), size.height - 12), 10, kVideoDim, center: true);
    }

    final pts = <Offset>[for (var i = 0; i < n; i++) if (values[i] != null) Offset(x(i), y(values[i]!))];
    if (pts.length < 2) return;

    // The line draws from the left as t goes 0 → 1.
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1];
      final b = pts[i];
      final mx = (a.dx + b.dx) / 2;
      path.cubicTo(mx, a.dy, mx, b.dy, b.dx, b.dy);
    }
    final metric = path.computeMetrics().first;
    final drawn = metric.extractPath(0, metric.length * t);
    final fill = Path.from(drawn)
      ..lineTo(metric.getTangentForOffset(metric.length * t)?.position.dx ?? pts.first.dx, top + h)
      ..lineTo(pts.first.dx, top + h)
      ..close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kVideoLime.withValues(alpha: 0.22), kVideoLime.withValues(alpha: 0)],
          ).createShader(Rect.fromLTWH(0, top, size.width, h)));
    canvas.drawPath(
        drawn,
        Paint()
          ..color = kVideoLime
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round);

    final reached = metric.length * t;
    var along = 0.0;
    for (var i = 0, k = 0; i < n; i++) {
      final v = values[i];
      if (v == null) continue;
      final p = pts[k];
      if (k > 0) along += (p - pts[k - 1]).distance;
      k++;
      if (along > reached + 1) continue;
      final isBest = v == best;
      canvas.drawCircle(p, isBest ? 5.5 : 3.8, Paint()..color = isBest ? Colors.white : kVideoLime);
      canvas.drawCircle(p, isBest ? 5.5 : 3.8, Paint()
        ..color = _kPanel
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
      _text(canvas, format(v), Offset(p.dx, p.dy - 15), 9.5, isBest ? Colors.white : Colors.white.withValues(alpha: 0.7),
          center: true);
    }
  }

  void _text(Canvas canvas, String s, Offset at, double size, Color color, {bool center = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: GoogleFonts.inter(fontSize: size, color: color, fontWeight: FontWeight.w600)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center ? at.dx - tp.width / 2 : at.dx, at.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.t != t || old.values != values;
}
