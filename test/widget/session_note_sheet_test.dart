import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/domain/progression/note_update.dart';
import 'package:fitness/domain/progression/progression_proposal.dart';
import 'package:fitness/domain/progression/session_note.dart';
import 'package:fitness/ui/features/progression/view_models/progression_view_model.dart';
import 'package:fitness/ui/features/progression/views/progression_review_page.dart';
import 'package:fitness/ui/features/progression/views/session_note_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

final _blank = SessionNote(date: DateTime(2026, 12, 6), day: 'Sunday', done: const ['Deadlift']);

const _reviewPlan = WorkoutPlanData(
  analysisSummary: '',
  physiqueRating: 5,
  goal: 'Build muscle',
  focus: '',
  trainingSplit: 'Full',
  equipment: [],
  weeklySplit: WeeklySplit(days: [
    WorkoutDay(day: 'Sunday', focus: 'Strength', exercises: [
      Exercise(name: 'Incline Bench Press', sets: 3, reps: '5-8', targetKg: 90),
    ]),
  ]),
  trainingGuidelines:
      TrainingGuidelines(restBetweenSets: '', progressiveOverload: '', durationWeeks: ''),
  nutritionGuidelines:
      NutritionGuidelines(proteinPerKg: '', calorieSurplus: '', hydration: '', sleep: ''),
  extraTips: [],
);

class _Calls {
  final saved = <SessionNote>[];
  final asked = <SessionNote>[];
  NoteReply reply = const NoteReply(NoteOutcome.noChange, summary: 'Keep it as it is.');
  bool? popped;
}

Future<_Calls> _open(WidgetTester t, {String? blocked}) async {
  t.view.physicalSize = const Size(375 * 3, 700 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final calls = _Calls();
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async => calls.popped = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          builder: (_) => SessionNoteSheet(
            note: _blank,
            blocked: blocked,
            onSave: (n) async => calls.saved.add(n),
            onAskCoach: (n) async {
              calls.asked.add(n);
              return calls.reply;
            },
          ),
        ),
        child: const Text('open'),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return calls;
}

Future<void> _tap(WidgetTester t, String label) async {
  await t.ensureVisible(find.text(label));
  await t.pumpAndSettle();
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('what is tapped and typed is saved and sent', (t) async {
    final calls = await _open(t);
    await _tap(t, 'Update my plan');
    expect(calls.asked, isEmpty, reason: 'an empty note has nothing to send');

    await _tap(t, 'Too hard');
    await _tap(t, 'Pain or discomfort');
    await t.enterText(find.byType(TextField), '  shoulder hurt  ');
    await t.pump();
    await _tap(t, 'Update my plan');

    final note = calls.asked.single;
    expect(note.effort, NoteEffort.tooHard);
    expect(note.flags, {NoteFlag.pain});
    expect(note.text, 'shoulder hurt');
    expect(note.done, ['Deadlift']);
    expect(calls.saved, hasLength(1));
    expect(find.text('Keep it as it is.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('changes ready closes the sheet for review', (t) async {
    final calls = await _open(t);
    calls.reply = const NoteReply(NoteOutcome.ready);
    await _tap(t, 'Too easy');
    await _tap(t, 'Update my plan');
    expect(calls.popped, isTrue);
  });

  testWidgets('a failed ask says the note is kept', (t) async {
    final calls = await _open(t);
    calls.reply = const NoteReply(NoteOutcome.unavailable);
    await _tap(t, 'Just right');
    await _tap(t, 'Update my plan');
    expect(find.textContaining('Your note is saved'), findsOneWidget);
  });

  testWidgets('a day outside the program can only be saved', (t) async {
    final calls = await _open(t, blocked: 'Not in your program.');
    expect(find.text('Update my plan'), findsNothing);
    await _tap(t, 'Enjoyed it');
    await _tap(t, 'Just save the note');
    expect(calls.saved.single.flags, {NoteFlag.enjoyed});
    expect(calls.popped, isFalse);
  });

  testWidgets('the review screen shows a note update with its safety wording', (t) async {
    t.view.physicalSize = const Size(375 * 3, 800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    const plan = _reviewPlan;
    final proposal = proposalFromEdits(
      plan: plan,
      fromVersion: 1,
      adaptation: const PlanAdaptation(summary: 'Eased pressing.', safety: 'See a physio.', edits: [
        PlanEdit(kind: EditKind.swap, day: 0, exercise: 0, name: 'Landmine Press', sets: 3, reps: '8-10', reason: 'Kinder on the shoulder.'),
      ]),
    )!;
    expect(proposal.changes.single.kind, ChangeKind.swap);
    await t.pumpWidget(MaterialApp(home: ProgressionReviewPage(proposal: proposal)));
    expect(find.text('FROM YOUR SESSION NOTE'), findsOneWidget);
    expect(find.text('See a physio.'), findsOneWidget);
    expect(find.text('Eased pressing.'), findsOneWidget);
    expect(find.text('Apply 1 change'), findsOneWidget);
    expect(find.textContaining('last 0 weeks'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
