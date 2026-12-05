import 'package:fitness/domain/models/exercise_history.dart';
import 'package:fitness/domain/models/session_volume.dart';

/// One way of measuring how an exercise went on a day.
enum PerformanceMetric {
  topWeight('Top weight', 'kg'),
  estimatedMax('Est. 1-rep max', 'kg'),
  volume('Volume', 'kg'),
  bestReps('Best set', 'reps'),
  totalReps('Total reps', 'reps'),
  longestHold('Longest set', 'sec'),
  totalTime('Total time', 'sec');

  const PerformanceMetric(this.label, this.unit);
  final String label;
  final String unit;

  /// What a set is worth on this metric, or null when it says nothing about it.
  double? _of(LoggedSet s) {
    final w = s.weightKg, r = s.reps, t = s.durationSec;
    return switch (this) {
      PerformanceMetric.topWeight => w,
      // Epley's estimate, so a heavy triple and a light ten can be compared.
      PerformanceMetric.estimatedMax => w == null || r == null || r <= 0
          ? null
          : r == 1
              ? w
              : w * (1 + r / 30),
      PerformanceMetric.volume => s.volumeKg > 0 ? s.volumeKg : null,
      PerformanceMetric.bestReps || PerformanceMetric.totalReps => r?.toDouble(),
      PerformanceMetric.longestHold || PerformanceMetric.totalTime => t?.toDouble(),
    };
  }

  /// Added up over the day, rather than the day's best set.
  bool get _sums =>
      this == PerformanceMetric.volume ||
      this == PerformanceMetric.totalReps ||
      this == PerformanceMetric.totalTime;

  /// The measures that mean something for what was logged.
  static List<PerformanceMetric> forHistory(ExerciseHistory history) {
    final sets = [for (final e in history.entries) ...e.sets];
    if (sets.any((s) => (s.weightKg ?? 0) > 0)) {
      return const [topWeight, estimatedMax, volume];
    }
    if (sets.any((s) => s.durationSec != null)) return const [longestHold, totalTime];
    return const [bestReps, totalReps];
  }
}

/// A day the exercise was trained, and what it measured.
class PerformancePoint {
  final DateTime date;
  final double value;

  /// Everything done that day, in the order logged.
  final List<LoggedSet> sets;

  const PerformancePoint(this.date, this.value, this.sets);

  /// One point per day, oldest first. Days with nothing to measure are left
  /// out rather than drawn as zero.
  static List<PerformancePoint> series(ExerciseHistory history, PerformanceMetric metric) {
    final days = <DateTime, List<LoggedSet>>{};
    for (final e in history.entries.reversed) {
      (days[e.date] ??= []).addAll(e.sets);
    }
    final points = <PerformancePoint>[];
    for (final MapEntry(key: date, value: sets) in days.entries) {
      final values = [
        for (final s in sets)
          if (metric._of(s) case final v?) v
      ];
      if (values.isEmpty) continue;
      final value = metric._sums
          ? values.fold(0.0, (t, v) => t + v)
          : values.reduce((a, b) => b > a ? b : a);
      points.add(PerformancePoint(date, value, sets));
    }
    return points..sort((a, b) => a.date.compareTo(b.date));
  }
}
