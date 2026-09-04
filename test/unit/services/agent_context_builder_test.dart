import 'package:fitness/data/models/workout_log/workout_log_model.dart';
import 'package:fitness/data/services/chat/agent_context_builder.dart';
import 'package:flutter_test/flutter_test.dart';

/// The blob strings below are copied verbatim from the production export
/// (workout_sessions_rows.csv), including the prescription entries that sit in
/// the same array as the real sets and the `0 reps @ 0kg` rows a skipped set
/// leaves behind.
WorkoutSessionModel _session({
  required String date,
  String? label,
  bool completed = true,
  int? duration,
  List<Map<String, dynamic>> logs = const [],
}) {
  return WorkoutSessionModel.fromJson({
    'session_date': date,
    'day_label': label,
    'is_completed': completed,
    'duration_mins': duration,
    'workout_logs': logs,
  });
}

Map<String, dynamic> _entry(String name, String notes) =>
    {'name': name, 'notes': notes};

void main() {
  // Fixed so the 7- and 28-day windows do not drift with the calendar.
  final asOf = DateTime(2026, 8, 26);

  group('summarise', () {
    test('reports nothing rather than zeroes when nothing is logged', () {
      final out = AgentContextBuilder.summarise([], asOf: asOf);
      expect(out['sessions_logged'], 0);
      expect(out['note'], contains('No workouts logged'));
      // An empty recent_sessions list would read as "trained, achieved nothing".
      expect(out.containsKey('recent_sessions'), isFalse);
    });

    test('counts only the sets that were actually performed', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-25', label: 'Legs', duration: 52, logs: [
          _entry('Leg Press',
              'set 1: 8 reps @ 340kg | set 2: 8 reps @ 340kg | set 3: 0 reps @ 0kg'),
          // The prescription half of the blob — the same movement again.
          _entry('Leg Press', 'quads, glutes | Drive through the heels.'),
        ]),
      ], asOf: asOf);

      final session = (out['recent_sessions'] as List).single;
      expect(session['sets'], 2, reason: 'the 0-rep set was skipped, not done');
      expect(session['exercises'], 1, reason: 'prescription is not a second exercise');
      expect(session['volume_kg'], 5440);
      expect(session['duration_mins'], 52);
      expect(session['label'], 'Legs');
    });

    test('omits a duration of zero instead of claiming a zero-minute workout', () {
      // Four of the nine exported sessions are complete with duration 0.
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-25', duration: 0, logs: [
          _entry('Squat', 'set 1: 5 reps @ 100kg'),
        ]),
      ], asOf: asOf);
      expect((out['recent_sessions'] as List).single.containsKey('duration_mins'),
          isFalse);
    });

    test('windows volume by date', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-25', logs: [
          _entry('Squat', 'set 1: 10 reps @ 100kg'), // 1000, inside 7 days
        ]),
        _session(date: '2026-08-05', logs: [
          _entry('Squat', 'set 1: 10 reps @ 50kg'), // 500, inside 28 only
        ]),
        _session(date: '2026-01-05', logs: [
          _entry('Squat', 'set 1: 10 reps @ 20kg'), // 200, outside both
        ]),
      ], asOf: asOf);

      expect(out['volume_last_7_days_kg'], 1000);
      expect(out['volume_last_28_days_kg'], 1500);
      expect(out['sessions_logged'], 3);
    });

    test('a streak counts distinct completed days, unbroken to today', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-26', logs: [_entry('Row', 'set 1: 5 reps @ 60kg')]),
        _session(date: '2026-08-25', logs: [_entry('Row', 'set 1: 5 reps @ 60kg')]),
        // A gap on the 24th ends the run.
        _session(date: '2026-08-23', logs: [_entry('Row', 'set 1: 5 reps @ 60kg')]),
      ], asOf: asOf);

      expect(out['current_streak_days'], 2);
      expect(out['workout_days'], 3);
    });

    test('an incomplete session still counts as training, not as a streak day', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-26', completed: false, logs: [
          _entry('Row', 'set 1: 5 reps @ 60kg'),
        ]),
      ], asOf: asOf);

      expect(out['sessions_logged'], 1);
      expect(out['current_streak_days'], 0);
    });

    test('per-exercise best is the heaviest set across every session', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-25', logs: [
          _entry('lat pulldown', 'set 1: 10 reps @ 93kg'),
        ]),
        _session(date: '2026-08-15', logs: [
          // Same movement, different capitalisation — one exercise, not two.
          _entry('Lat Pulldown', 'set 1: 10 reps @ 113kg | set 2: 14 reps @ 107kg'),
        ]),
      ], asOf: asOf);

      final bests = out['exercise_bests'] as List;
      expect(bests, hasLength(1));
      expect(bests.single['top_set_kg'], 113);
      expect(bests.single['top_set_reps'], 10);
      expect(bests.single['sessions'], 2);
      expect(bests.single['last_performed'], '2026-08-25',
          reason: 'the most recent date the movement was trained');
    });

    test('a bodyweight-only exercise is listed without inventing a load', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-08-25', logs: [
          _entry('Pull Ups', 'set 1: 8 reps | set 2: 6 reps'),
        ]),
      ], asOf: asOf);

      final best = (out['exercise_bests'] as List).single;
      expect(best['name'], 'Pull Ups');
      expect(best.containsKey('top_set_kg'), isFalse);
      expect((out['recent_sessions'] as List).single['sets'], 2);
      expect((out['recent_sessions'] as List).single['volume_kg'], 0);
    });

    test('sessions are listed newest first regardless of input order', () {
      final out = AgentContextBuilder.summarise([
        _session(date: '2026-07-26', logs: [_entry('Bench', 'set 1: 8 reps @ 50kg')]),
        _session(date: '2026-08-25', logs: [_entry('Bench', 'set 1: 8 reps @ 60kg')]),
      ], asOf: asOf);

      final dates = (out['recent_sessions'] as List)
          .map((s) => s['date'] as String)
          .toList();
      expect(dates, ['2026-08-25', '2026-07-26']);
    });
  });
}
