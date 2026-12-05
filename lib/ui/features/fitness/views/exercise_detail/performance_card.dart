import 'dart:math' as math;

import 'package:fitness/domain/coach/performance.dart';
import 'package:fitness/domain/models/exercise_history.dart';
import 'package:fitness/ui/features/analytic/views/body/body_ui.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

final _day = DateFormat('MMM d', 'en_US');
final _whole = NumberFormat('#,##0', 'en_US');

/// `62.5 kg`, `2,040 kg`, `12 reps`.
String performanceValue(double v, PerformanceMetric m) {
  final number = switch (m) {
    PerformanceMetric.topWeight => formatKg(v),
    _ => _whole.format(v.round()),
  };
  return '$number ${m.unit}';
}

/// How this exercise has gone over the days it was logged.
///
/// Draws nothing while there is no history to draw: the History list above
/// already says why (loading, failed, or never logged).
class PerformanceCard extends StatefulWidget {
  final Future<ExerciseHistory?> history;

  const PerformanceCard({super.key, required this.history});

  @override
  State<PerformanceCard> createState() => _PerformanceCardState();
}

class _PerformanceCardState extends State<PerformanceCard> {
  PerformanceMetric? _metric;

  /// The day whose sets are shown under the chart. Null means the latest.
  DateTime? _picked;

  @override
  Widget build(BuildContext context) => FutureBuilder<ExerciseHistory?>(
        future: widget.history,
        builder: (context, snap) {
          final history = snap.data;
          if (history == null || history.isEmpty) return const SizedBox.shrink();
          return Padding(padding: const EdgeInsets.only(top: 14), child: _card(history));
        },
      );

  Widget _card(ExerciseHistory history) {
    final metrics = PerformanceMetric.forHistory(history);
    final metric = metrics.contains(_metric) ? _metric! : metrics.first;
    final points = PerformancePoint.series(history, metric);

    return BodyCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Performance', style: bodyHeading(15)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in metrics)
                _MetricChip(
                  label: m.label,
                  selected: m == metric,
                  onTap: () => setState(() => _metric = m),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (points.isEmpty)
            Text('Nothing logged that this can measure yet.', style: bodyText(12.5, color: kBodyMuted))
          else
            ..._figures(points, metric),
        ],
      ),
    );
  }

  List<Widget> _figures(List<PerformancePoint> points, PerformanceMetric metric) {
    final first = points.first, last = points.last;
    final best = points.reduce((a, b) => b.value > a.value ? b : a);
    final picked = points.firstWhere((p) => p.date == _picked, orElse: () => last);

    return [
      Text(performanceValue(last.value, metric), style: bodyHeading(26)),
      Text('Latest, ${_day.format(last.date)}', style: bodyText(11.5, color: kBodyMuted)),
      const SizedBox(height: 8),
      if (points.length < 2)
        Text('Log it on one more day to see a trend.', style: bodyText(12.5, color: kBodySoft))
      else ...[
        _Change(from: first, to: last, metric: metric),
        const SizedBox(height: 3),
        Text('Best ${performanceValue(best.value, metric)} on ${_day.format(best.date)}',
            style: bodyText(12, color: kBodyMuted)),
        const SizedBox(height: 16),
        Semantics(
          label: '${metric.label} over ${points.length} days, from '
              '${performanceValue(first.value, metric)} on ${_day.format(first.date)} to '
              '${performanceValue(last.value, metric)} on ${_day.format(last.date)}',
          child: SizedBox(
            height: 150,
            child: _Trend(
              points: points,
              picked: points.indexOf(picked),
              onPick: (i) => setState(() => _picked = points[i].date),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: _Trend.axisWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_day.format(first.date), style: bodyText(11, color: kBodyMuted)),
              Text(_day.format(last.date), style: bodyText(11, color: kBodyMuted)),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(color: kBodyBg, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${_day.format(picked.date)} · ${performanceValue(picked.value, metric)}',
                style: bodyText(12.5, weight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(picked.sets.map((s) => s.label).join(' · '),
                style: bodyText(11.5, color: kBodyMuted, height: 1.4)),
          ],
        ),
      ),
      if (points.length >= 2) ...[
        const SizedBox(height: 8),
        Text('Tap the chart to see another day.', style: bodyText(10.5, color: kBodyMuted)),
      ],
    ];
  }
}

/// Up, down or level since the first day drawn: an arrow and words, so it does
/// not rest on colour.
class _Change extends StatelessWidget {
  final PerformancePoint from;
  final PerformancePoint to;
  final PerformanceMetric metric;
  const _Change({required this.from, required this.to, required this.metric});

  @override
  Widget build(BuildContext context) {
    final d = to.value - from.value;
    // Anything that would print as zero is level.
    final level = d.abs() < (metric == PerformanceMetric.topWeight ? 0.05 : 0.5);
    final (icon, colour, words) = level
        ? (Icons.trending_flat_rounded, kBodySoft, 'No change')
        : d > 0
            ? (Icons.trending_up_rounded, kBodyGreen, 'Up ${performanceValue(d, metric)}')
            : (Icons.trending_down_rounded, kBodyAmber, 'Down ${performanceValue(-d, metric)}');
    return Row(
      children: [
        Icon(icon, size: 16, color: colour),
        const SizedBox(width: 6),
        Flexible(
          child: Text('$words since ${_day.format(from.date)}',
              style: bodyText(12.5, weight: FontWeight.w600)),
        ),
      ],
    );
  }
}

class _Trend extends StatelessWidget {
  static const axisWidth = 44.0;

  final List<PerformancePoint> points;
  final int picked;
  final ValueChanged<int> onPick;
  const _Trend({required this.points, required this.picked, required this.onPick});

  /// A gridline step that reads cleanly: 1, 2 or 5 times a power of ten.
  static double _step(double span) {
    final rough = span / 3;
    final unit = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    final f = rough / unit;
    return unit * (f <= 1 ? 1 : f <= 2 ? 2 : f <= 5 ? 5 : 10);
  }

  @override
  Widget build(BuildContext context) {
    final start = points.first.date;
    final spots = [
      // Hours rounded to days, so a clock change does not shift a point.
      for (final p in points)
        FlSpot((p.date.difference(start).inHours / 24).roundToDouble(), p.value),
    ];
    final values = [for (final p in points) p.value];
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    final step = _step(math.max(hi - lo, math.max(hi * 0.1, 1)));
    var minY = (lo / step).floor() * step;
    var maxY = (hi / step).ceil() * step;
    if (minY == maxY) {
      minY = math.max(0, minY - step);
      maxY += step;
    }

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: math.max(spots.last.x, 1),
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.none(),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step,
          getDrawingHorizontalLine: (_) => const FlLine(color: kBodyBorder, strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          bottomTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: axisWidth,
              interval: step,
              getTitlesWidget: (v, meta) => SideTitleWidget(
                meta: meta,
                child: Text(_whole.format(v.round()), style: bodyText(10.5, color: kBodyMuted)),
              ),
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          // The day is shown under the chart, where a finger does not hide it.
          handleBuiltInTouches: false,
          touchSpotThreshold: 40,
          touchCallback: (event, response) {
            final i = response?.lineBarSpots?.firstOrNull?.spotIndex;
            if (i != null && event.isInterestedForInteractions) onPick(i);
          },
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            color: kBodyLime,
            barWidth: 2,
            dotData: FlDotData(
              getDotPainter: (spot, _, __, i) => FlDotCirclePainter(
                radius: i == picked ? 6 : 4,
                color: i == picked ? Colors.white : kBodyLime,
                strokeWidth: 2,
                strokeColor: kBodyCard,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _MetricChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? kBodyLime : kBodyChip,
              borderRadius: BorderRadius.circular(17),
              border: selected ? null : Border.all(color: kBodyBorder),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(label, style: bodyText(12.5, color: selected ? kBodyBg : kBodySoft)),
            ),
          ),
        ),
      );
}
