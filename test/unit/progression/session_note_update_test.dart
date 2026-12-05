import 'dart:convert';

import 'package:fitness/data/services/progression/plan_adapt_service.dart';
import 'package:fitness/data/services/progression/progression_store.dart';
import 'package:fitness/data/services/progression/session_note_store.dart';
import 'package:fitness/data/services/workout_log/exercise_history_service.dart';
import 'package:fitness/domain/body/body_models.dart';
import 'package:fitness/domain/models/stored_fitness_plan.dart';
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/domain/progression/note_update.dart';
import 'package:fitness/domain/progression/progression_engine.dart';
import 'package:fitness/domain/progression/progression_proposal.dart';
import 'package:fitness/domain/progression/session_note.dart';
import 'package:fitness/domain/use_cases/storage/update_fitness_plan_usecase.dart';
import 'package:fitness/ui/features/progression/view_models/progression_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'dart:io';

import '../../fakes/fake_storage_repository.dart';

const _days = [
  WorkoutDay(day: 'Sunday', focus: 'Strength + Abs', exercises: [
    Exercise(name: 'Deadlift', sets: 3, reps: '5-8', targetKg: 117),
    Exercise(name: 'Incline Bench Press', sets: 3, reps: '5-8', targetKg: 90),
    Exercise(name: 'Russian Twists', sets: 3, reps: '15-20'),
  ]),
];

const _plan = WorkoutPlanData(
  analysisSummary: '',
  physiqueRating: 5,
  goal: 'Build muscle',
  focus: '',
  trainingSplit: 'Full',
  equipment: ['barbell'],
  weeklySplit: WeeklySplit(days: _days),
  trainingGuidelines:
      TrainingGuidelines(restBetweenSets: '', progressiveOverload: '', durationWeeks: ''),
  nutritionGuidelines:
      NutritionGuidelines(proteinPerKg: '', calorieSurplus: '', hydration: '', sleep: ''),
  extraTips: [],
);

StoredFitnessPlanEntity _stored([WorkoutPlanData plan = _plan]) => StoredFitnessPlanEntity(
      id: 'p1',
      workoutPlan: WorkoutPlanEntity(plan: plan, status: 'success'),
      createdAt: DateTime(2026, 11, 1),
      updatedAt: DateTime(2026, 11, 1),
      isSynced: false,
    );

// An ease, a swap, a removal and an addition: indices must survive each other.
const _answer = PlanAdaptation(summary: 'Eased pressing.', safety: 'See a physio.', edits: [
  PlanEdit(kind: EditKind.adjust, day: 0, exercise: 0, name: 'Deadlift', sets: 3, reps: '5-8', targetKg: 110, reason: 'Heavy.'),
  PlanEdit(kind: EditKind.remove, day: 0, exercise: 1, name: 'Incline Bench Press', sets: 3, reps: '5-8', reason: 'Shoulder.'),
  PlanEdit(kind: EditKind.swap, day: 0, exercise: 2, name: 'Dead Bug', sets: 3, reps: '10-12', reason: 'Easier.'),
  PlanEdit(kind: EditKind.add, day: 0, name: 'Face Pull', sets: 2, reps: '12-15', reason: 'Shoulder.'),
]);

final _note = SessionNote(
  date: DateTime(2026, 12, 6),
  day: 'Sunday',
  focus: 'Strength + Abs',
  effort: NoteEffort.tooHard,
  flags: const {NoteFlag.pain},
  text: 'Left shoulder hurt on incline',
  done: const ['Deadlift'],
  skipped: const ['Russian Twists'],
);

class _Adapter implements PlanAdapter {
  PlanAdaptation answer = _answer;
  List<SessionNote> earlier = const [];

  @override
  Future<PlanAdaptation> adapt({
    required WorkoutPlanData plan,
    required SessionNote note,
    List<SessionNote> earlier = const [],
    GoalType? goalType,
  }) async {
    this.earlier = earlier;
    return answer;
  }
}

class _Notes implements SessionNoteStore {
  final all = <SessionNote>[_note];
  @override
  Future<SessionNote?> load(String key) async => all.where((n) => n.key == key).firstOrNull;
  @override
  Future<void> save(SessionNote note) async => all.add(note);
  @override
  Future<List<SessionNote>> recent({int limit = 5}) async => all.take(limit).toList();
}

void main() {
  late Directory dir;
  late _Adapter adapter;
  late FakeStorageRepository repo;
  final now = DateTime(2026, 12, 6, 18);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('note');
    Hive.init(dir.path);
    adapter = _Adapter();
    repo = FakeStorageRepository()..seed(_stored());
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ProgressionViewModel build() => ProgressionViewModel(
        history: ExerciseHistoryService(fetch: () async => [], now: () => now),
        store: HiveProgressionStore(),
        updatePlan: UpdateFitnessPlanUsecase(repo),
        now: () => now,
        adapter: adapter,
        notes: _Notes(),
      );

  List<String> names(WorkoutPlanData p) => [for (final e in p.weeklySplit.days.first.exercises) e.name];

  test('the changes apply together, each in the right place', () {
    final proposal = proposalFromEdits(plan: _plan, adaptation: _answer, fromVersion: 1)!;
    expect([for (final c in proposal.changes) c.badge], ['−7 kg', 'Removed', 'Swapped', 'Added']);
    final next = ProgressionEngine.apply(_plan, proposal);
    expect(names(next), ['Deadlift', 'Dead Bug', 'Face Pull']);
    expect(next.weeklySplit.days.first.exercises.first.targetKg, 110);
  });

  test('a change left unticked is not applied', () {
    final proposal = proposalFromEdits(plan: _plan, adaptation: _answer, fromVersion: 1)!;
    expect(names(ProgressionEngine.apply(_plan, proposal, skipped: {1, 3})),
        ['Deadlift', 'Incline Bench Press', 'Dead Bug']);
  });

  test('changes wait for review, past a restart, and are not applied by themselves', () async {
    final vm = build();
    await vm.saveSettings(const ProgressionSettings(mode: ApplyMode.automatic));
    final reply = await vm.adaptFromNote(plan: _stored(), note: _note);
    expect(reply.outcome, NoteOutcome.ready);
    expect(reply.safety, 'See a physio.');

    await Hive.close();
    Hive.init(dir.path);
    final later = build();
    await later.refresh(plan: _stored());
    expect(later.status, ProgressionStatus.ready);
    expect(later.proposal!.fromNote, isTrue);
    expect(later.proposal!.safetyNote, 'See a physio.');
    expect(later.takeAutoApplied(), isFalse);
    expect(names((await repo.getFitnessPlanById('p1'))!.workoutPlan.plan), hasLength(3));
    expect(later.updates, isEmpty);
  });

  test('applying saves the plan, can be undone, and leaves the weekly check alone', () async {
    final vm = build();
    await vm.adaptFromNote(plan: _stored(), note: _note);
    expect(await vm.apply(), isTrue);
    expect(names((await repo.getFitnessPlanById('p1'))!.workoutPlan.plan),
        ['Deadlift', 'Dead Bug', 'Face Pull']);
    expect(vm.updates.single.fromNote, isTrue);
    expect(await HiveProgressionStore().lastChecked('p1'), isNull);
    expect(await HiveProgressionStore().pendingNote('p1'), isNull);
    expect(await vm.undo(), isTrue);
  });

  test('declining drops it, and so does a plan that has since changed', () async {
    final vm = build();
    await vm.adaptFromNote(plan: _stored(), note: _note);
    await vm.dismiss();
    expect(vm.proposal, isNull);
    expect(await HiveProgressionStore().pendingNote('p1'), isNull);

    await vm.adaptFromNote(plan: _stored(), note: _note);
    final edited = ProgressionEngine.withSplit(
        _plan, const WeeklySplit(days: [WorkoutDay(day: 'Sunday', focus: 'x', exercises: [])]));
    await vm.refresh(plan: _stored(edited));
    expect(vm.proposal, isNull);
  });

  test('no changes, or no answer, leaves nothing waiting', () async {
    final vm = build();
    adapter.answer = const PlanAdaptation(summary: 'Keep going.');
    expect((await vm.adaptFromNote(plan: _stored(), note: _note)).outcome, NoteOutcome.noChange);
    adapter.answer = const PlanAdaptation(reached: false);
    expect((await vm.adaptFromNote(plan: _stored(), note: _note)).outcome, NoteOutcome.unavailable);
    adapter.answer = const PlanAdaptation(reached: false, allowed: false);
    expect((await vm.adaptFromNote(plan: _stored(), note: _note)).outcome, NoteOutcome.locked);
    expect(vm.proposal, isNull);
    // The note being sent is not repeated among the earlier ones.
    expect(adapter.earlier, isEmpty);
  });

  test('a note is kept on the phone and read back', () async {
    final store = HiveSessionNoteStore();
    await store.save(_note);
    await Hive.close();
    Hive.init(dir.path);
    final read = (await HiveSessionNoteStore().load(_note.key))!;
    expect(read.toJson(), _note.toJson());
    await HiveSessionNoteStore().save(SessionNote(date: _note.date, day: 'Sunday'));
    expect(await HiveSessionNoteStore().load(_note.key), isNull);
  });

  test('the request numbers the plan by position and the reply is read', () {
    final body = DioPlanAdapter.request(plan: _plan, note: _note);
    expect(jsonEncode(body), contains('"flags":["pain"]'));
    expect(((body['days'] as List).first as Map)['exercises'], hasLength(3));
    final parsed = DioPlanAdapter.parse({
      'changes': [
        {'kind': 'swap', 'day': 0, 'exercise': 1, 'name': 'Landmine Press', 'sets': 3, 'reps': '8-10', 'reason': 'r'},
        {'kind': 'explode', 'day': 0, 'name': 'x', 'sets': 1},
      ],
      'summary': '',
      'adapted': true,
    });
    expect(parsed.edits.single.name, 'Landmine Press');
    expect(parsed.summary, isNull);
    expect(parsed.reached, isTrue);
  });
}
