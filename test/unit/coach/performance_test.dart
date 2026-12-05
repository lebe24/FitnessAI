import 'package:fitness/data/models/workout_log/workout_log_model.dart';
import 'package:fitness/domain/coach/performance.dart';
import 'package:fitness/domain/models/exercise_history.dart';
import 'package:flutter_test/flutter_test.dart';

ExerciseHistory _history(List<(int, List<String>)> visits) => ExerciseHistory.fromSessions(
      [
        for (final (daysAgo, notes) in visits)
          WorkoutSessionModel(
            sessionDate: DateTime(2026, 11, 26).subtract(Duration(days: daysAgo)),
            workoutLogs: [
              {'name': 'Squat', 'notes': notes.join(' | ')}
            ],
          ),
      ],
      'Squat',
    );

void main() {
  test('one point a day, oldest first, from the best set or the total', () {
    final h = _history([
      (1, ['set 1: 10 reps @ 120kg', 'set 2: 8 reps @ 100kg']),
      (8, ['set 1: 3 reps @ 170kg']),
    ]);
    final top = PerformancePoint.series(h, PerformanceMetric.topWeight);
    expect(top.map((p) => p.value), [170, 120]);
    expect(top.first.date.isBefore(top.last.date), isTrue);

    final volume = PerformancePoint.series(h, PerformanceMetric.volume);
    expect(volume.map((p) => p.value), [510, 2000]);

    // A heavy triple and a lighter ten on one scale.
    final max = PerformancePoint.series(h, PerformanceMetric.estimatedMax);
    expect(max.first.value, closeTo(187, 0.01));
    expect(max.last.value, closeTo(160, 0.01));
  });

  test('two logs on one day are one point', () {
    final h = _history([
      (1, ['set 1: 5 reps @ 100kg']),
      (1, ['set 1: 5 reps @ 110kg']),
    ]);
    final points = PerformancePoint.series(h, PerformanceMetric.volume);
    expect(points.single.value, 1050);
    expect(points.single.sets, hasLength(2));
  });

  test('bodyweight work is measured in reps', () {
    final h = _history([
      (1, ['set 1: 12 reps', 'set 2: 9 reps'])
    ]);
    expect(PerformanceMetric.forHistory(h), [PerformanceMetric.bestReps, PerformanceMetric.totalReps]);
    expect(PerformancePoint.series(h, PerformanceMetric.bestReps).single.value, 12);
    expect(PerformancePoint.series(h, PerformanceMetric.totalReps).single.value, 21);
    expect(PerformancePoint.series(h, PerformanceMetric.topWeight), isEmpty);
  });
}
