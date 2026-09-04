import 'package:fitness/data/models/home/workout_plan_model.dart';
import 'package:fitness/data/models/storage/stored_fitness_plan_model.dart';
import 'package:fitness/data/models/workout_log/workout_log_model.dart';
import 'package:fitness/data/services/storage/active_plan_storage.dart';
import 'package:fitness/data/services/workout_log/session_supabase_source.dart';
import 'package:fitness/domain/models/session_volume.dart';
import 'package:fitness/domain/models/workout_streak.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Assembles the context the agent needs to talk about *this* user: the
/// program they are actually training on, and the numbers their analytics
/// screens show them.
///
/// Why the client builds this rather than the server reading it back out of
/// the database:
///
///   * The set data lives in one free-text JSONB blob
///     (`"set 1: 10 reps @ 113kg | set 2: ..."` — see
///     `doc/workout-data-model.md`), and [SessionVolume] is the parser the
///     charts already use. Building the agent's view from the same code means
///     the coach cannot quote a volume the chart disagrees with.
///   * Which program is active is a device-side choice ([ActivePlanStorage]).
///     The server cannot know it, and the newest plan is often not the one the
///     user reassigned to.
///   * A plan generated offline may not have synced yet. The device copy is
///     the one the user is looking at.
///
/// Everything here degrades to null rather than throwing: a chat that opens
/// without analytics is worth much more than one that fails to open.
class AgentContextBuilder {
  final SessionSupabaseSource _sessions;

  AgentContextBuilder(this._sessions);

  static const String _planBox = 'fitness_plans';

  /// How many sessions to read. Matches the analytics page, so both surfaces
  /// summarise the same window.
  static const int _sessionLimit = 100;

  /// Sessions listed individually in the context. Older ones still count
  /// towards the totals and the per-exercise bests.
  static const int _recentSessions = 8;

  /// Exercises listed with a personal best. Enough to cover a full split
  /// without turning the system prompt into a spreadsheet.
  static const int _topExercises = 12;

  /// Plan + analytics, ready to put on the wire. Keys that could not be built
  /// are omitted, so the server can tell "no plan yet" from "plan withheld".
  Future<Map<String, dynamic>> build() async {
    final results = await Future.wait([
      activePlan(),
      analytics(),
    ]);

    final plan = results[0];
    final stats = results[1];

    return {
      if (plan != null) 'workoutPlan': plan,
      if (stats != null) 'analytics': stats,
    };
  }

  /// The program driving the home calendar, serialised the way the backend
  /// already parses it (`{status, plan: {...}}`).
  ///
  /// Resolves [ActivePlanStorage] first and falls back to the newest plan —
  /// the same order `FitnessViewModel.activePlan` uses, so the agent and the
  /// calendar never describe different programs.
  Future<Map<String, dynamic>?> activePlan() async {
    try {
      final box = await Hive.openBox<Map>(_planBox);
      if (box.isEmpty) return null;

      final plans = <StoredFitnessPlanModel>[];
      for (final raw in box.values) {
        try {
          plans.add(
              StoredFitnessPlanModel.fromJson(Map<String, dynamic>.from(raw)));
        } catch (e) {
          // One unreadable row must not cost the agent every other plan — but
          // it must not disappear either. A silent catch here is what let a
          // parse failure look like "the user has no plan".
          debugPrint('AgentContextBuilder: skipped an unreadable plan — $e');
        }
      }
      if (plans.isEmpty) return null;

      final activeId = await ActivePlanStorage.load();
      StoredFitnessPlanModel? chosen;
      if (activeId != null) {
        for (final p in plans) {
          if (p.id == activeId) {
            chosen = p;
            break;
          }
        }
      }
      if (chosen == null) {
        var newest = plans.first;
        for (final p in plans) {
          if (p.createdAt.isAfter(newest.createdAt)) newest = p;
        }
        chosen = newest;
      }

      return WorkoutPlanModel.fromEntity(chosen.workoutPlan).toJson();
    } catch (e) {
      debugPrint('AgentContextBuilder.activePlan failed — $e');
      return null;
    }
  }

  /// What the analytics screens show, reduced to numbers the agent can quote.
  ///
  /// Returns null when the sessions cannot be read at all, so the server keeps
  /// whatever it can load itself instead of being told the user has trained
  /// zero times.
  Future<Map<String, dynamic>?> analytics() async {
    try {
      final sessions = await _sessions.listSessions(limit: _sessionLimit);
      if (sessions == null) return null;
      return summarise(sessions);
    } catch (e) {
      debugPrint('AgentContextBuilder.analytics failed — $e');
      return null;
    }
  }

  /// Reduce sessions to the figures the agent quotes.
  ///
  /// Separate from the read so it can be tested against real exported rows
  /// without a database — the parsing is where the risk is, not the select.
  static Map<String, dynamic> summarise(
    List<WorkoutSessionModel> sessions, {
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();

    if (sessions.isEmpty) {
      return {
        'generated_at': now.toIso8601String(),
        'sessions_logged': 0,
        'note': 'No workouts logged yet.',
      };
    }

    final ordered = [...sessions]
      ..sort((a, b) => b.sessionDate.compareTo(a.sessionDate));

    final volumes = ordered.map(SessionVolume.fromSession).toList();

    double volumeSince(int days) {
      final cutoff = now.subtract(Duration(days: days));
      return volumes
          .where((v) => v.date.isAfter(cutoff))
          .fold<double>(0, (t, v) => t + v.totalVolumeKg);
    }

    // Only completed sessions count towards the streak, matching the badge on
    // the home screen and the analytics card.
    final streak = WorkoutStreak(ordered
        .where((s) => s.isCompleted)
        .map((s) => DateTime(
            s.sessionDate.year, s.sessionDate.month, s.sessionDate.day))
        .toSet());

    return {
      'generated_at': now.toIso8601String(),
      'sessions_logged': ordered.length,
      'workout_days': streak.days,
      'current_streak_days': streak.consecutiveDays(asOf: now),
      'volume_last_7_days_kg': volumeSince(7).round(),
      'volume_last_28_days_kg': volumeSince(28).round(),
      'recent_sessions': _recentSessionRows(volumes),
      'exercise_bests': _exerciseBests(ordered),
    };
  }

  static List<Map<String, dynamic>> _recentSessionRows(List<SessionVolume> volumes) {
    return volumes.take(_recentSessions).map((v) {
      return {
        'date': _isoDate(v.date),
        if (v.dayLabel != null && v.dayLabel!.isNotEmpty) 'label': v.dayLabel,
        // Zero here means the session was saved without a duration, which is
        // common enough that reporting it as a real number would mislead.
        if (v.durationMins > 0) 'duration_mins': v.durationMins,
        'exercises': v.exerciseCount,
        'sets': v.setCount,
        'volume_kg': v.totalVolumeKg.round(),
      };
    }).toList();
  }

  /// Heaviest set per exercise, plus when it was last trained — the two things
  /// a coaching answer needs to progress a lift.
  static List<Map<String, dynamic>> _exerciseBests(List<WorkoutSessionModel> sessions) {
    final best = <String, _ExerciseBest>{};

    for (final session in sessions) {
      for (final exercise in SessionVolume.exercisesOf(session)) {
        final key = exercise.name.toLowerCase();
        final entry = best.putIfAbsent(
            key, () => _ExerciseBest(name: exercise.name));
        entry.sessionCount++;
        // Sessions arrive newest first, so the first date seen is the latest.
        entry.lastPerformed ??= session.sessionDate;

        final top = exercise.topSet;
        if (top?.weightKg != null &&
            (entry.topWeightKg == null || top!.weightKg! > entry.topWeightKg!)) {
          entry.topWeightKg = top!.weightKg;
          entry.topReps = top.reps;
        }
      }
    }

    final rows = best.values.toList()
      ..sort((a, b) {
        // Most recently trained first — that is what a question about "my
        // last session" is usually reaching for.
        final byDate = (b.lastPerformed ?? DateTime(0))
            .compareTo(a.lastPerformed ?? DateTime(0));
        return byDate != 0 ? byDate : b.sessionCount.compareTo(a.sessionCount);
      });

    return rows.take(_topExercises).map((e) => e.toJson()).toList();
  }

  /// Date only — the agent never needs the clock time of a session, and the
  /// full timestamp costs tokens in every turn.
  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

class _ExerciseBest {
  final String name;
  int sessionCount = 0;
  double? topWeightKg;
  int? topReps;
  DateTime? lastPerformed;

  _ExerciseBest({required this.name});

  Map<String, dynamic> toJson() => {
        'name': name,
        'sessions': sessionCount,
        if (topWeightKg != null) 'top_set_kg': topWeightKg,
        if (topReps != null) 'top_set_reps': topReps,
        if (lastPerformed != null)
          'last_performed': AgentContextBuilder._isoDate(lastPerformed!),
      };
}
