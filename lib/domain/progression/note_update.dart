import 'package:fitness/domain/models/exercise_history.dart' show formatKg;
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/domain/progression/progression_proposal.dart';

enum EditKind { adjust, swap, add, remove }

/// One change the coach asks for, pointing into the plan's days.
class PlanEdit {
  final EditKind kind;
  final int day;

  /// Null for an addition.
  final int? exercise;
  final String name;
  final int sets;
  final String reps;
  final double? targetKg;
  final String reason;

  const PlanEdit({
    required this.kind,
    required this.day,
    this.exercise,
    required this.name,
    required this.sets,
    required this.reps,
    this.targetKg,
    required this.reason,
  });
}

/// The coach's answer to a session note.
class PlanAdaptation {
  final List<PlanEdit> edits;
  final String? summary;

  /// Safety wording, when the note reported pain.
  final String? safety;

  /// False when the coach could not be reached.
  final bool reached;

  /// False when the server turned the request down as not Pro.
  final bool allowed;

  const PlanAdaptation({
    this.edits = const [],
    this.summary,
    this.safety,
    this.reached = true,
    this.allowed = true,
  });
}

String _label(int sets, String reps, double? kg) =>
    '$sets × $reps${kg == null ? '' : ' · ${formatKg(kg)} kg'}';

int? _topRep(String reps) {
  final numbers = [for (final m in RegExp(r'\d+').allMatches(reps)) int.parse(m.group(0)!)];
  return numbers.isEmpty ? null : numbers.reduce((a, b) => a > b ? a : b);
}

/// What kind of change an adjustment is, and its headline.
(ChangeKind, String) _headline(Exercise was, int sets, String reps, double? kg) {
  final oldKg = was.targetKg;
  if (kg != null && oldKg != null && (kg - oldKg).abs() > 0.01) {
    return kg > oldKg
        ? (ChangeKind.load, '+${formatKg(kg - oldKg)} kg')
        : (ChangeKind.deload, '−${formatKg(oldKg - kg)} kg');
  }
  final d = sets - was.sets;
  if (d != 0) {
    final unit = d.abs() == 1 ? 'set' : 'sets';
    return d > 0 ? (ChangeKind.sets, '+$d $unit') : (ChangeKind.deload, '−${-d} $unit');
  }
  final before = _topRep(was.reps), after = _topRep(reps);
  if (before != null && after != null && after < before) return (ChangeKind.deload, 'Fewer reps');
  return (ChangeKind.reps, 'New reps');
}

/// [edits] as an update the user can review. Null when none of them fits [plan].
ProgressionProposal? proposalFromEdits({
  required WorkoutPlanData plan,
  required PlanAdaptation adaptation,
  required int fromVersion,
}) {
  final days = plan.weeklySplit.days;
  final changes = <PlannedChange>[];
  final touched = <String>{};

  for (final e in adaptation.edits) {
    if (e.day < 0 || e.day >= days.length) continue;
    final day = days[e.day];
    final shortDay = day.day.trim().length <= 3 ? day.day.trim() : day.day.trim().substring(0, 3);

    PlannedChange change({
      required String exercise,
      required ChangeKind kind,
      required String before,
      required String after,
      required String badge,
      int index = -1,
      Exercise? updated,
      double? previousKg,
    }) =>
        PlannedChange(
          day: shortDay,
          dayFocus: day.focus,
          exercise: exercise,
          kind: kind,
          before: before,
          after: after,
          badge: badge,
          reason: e.reason,
          dayIndex: e.day,
          exerciseIndex: index,
          updated: updated,
          previousKg: previousKg,
        );

    if (e.kind == EditKind.add) {
      final name = e.name.trim();
      if (name.isEmpty || day.exercises.any((x) => x.name.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      changes.add(change(
        exercise: name,
        kind: ChangeKind.add,
        before: 'Not in this day',
        after: _label(e.sets, e.reps, null),
        badge: 'Added',
        updated: Exercise(name: name, sets: e.sets, reps: e.reps),
      ));
      continue;
    }

    final i = e.exercise;
    if (i == null || i < 0 || i >= day.exercises.length || !touched.add('${e.day}.$i')) continue;
    final was = day.exercises[i];
    final before = _label(was.sets, was.reps, was.targetKg);

    switch (e.kind) {
      case EditKind.remove:
        changes.add(change(
          exercise: was.name,
          kind: ChangeKind.remove,
          before: before,
          after: 'Taken out',
          badge: 'Removed',
          index: i,
        ));
      case EditKind.swap:
        final name = e.name.trim();
        if (name.isEmpty || name.toLowerCase() == was.name.toLowerCase()) continue;
        changes.add(change(
          exercise: was.name,
          kind: ChangeKind.swap,
          before: before,
          after: '$name · ${_label(e.sets, e.reps, null)}',
          badge: 'Swapped',
          index: i,
          updated: Exercise(name: name, sets: e.sets, reps: e.reps),
        ));
      case EditKind.adjust:
        final kg = e.targetKg ?? was.targetKg;
        if (e.sets == was.sets && e.reps == was.reps && kg == was.targetKg) continue;
        final (kind, badge) = _headline(was, e.sets, e.reps, kg);
        changes.add(change(
          exercise: was.name,
          kind: kind,
          before: before,
          after: _label(e.sets, e.reps, kg),
          badge: badge,
          index: i,
          updated: was.copyWith(sets: e.sets, reps: e.reps, targetKg: kg),
          previousKg: was.targetKg,
        ));
      case EditKind.add:
        break;
    }
  }

  if (changes.isEmpty) return null;
  return ProgressionProposal(
    planName: plan.trainingSplit,
    goal: plan.goal,
    fromVersion: fromVersion,
    toVersion: fromVersion + 1,
    weeks: 0,
    sessionsAnalysed: 0,
    adherence: 0,
    newPersonalBests: 0,
    isDeload: false,
    changes: changes,
    fromNote: true,
    coachNote: adaptation.summary,
    safetyNote: adaptation.safety,
  );
}
