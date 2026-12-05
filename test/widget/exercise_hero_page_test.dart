import 'dart:async';

import 'package:fitness/data/models/onboarding/onboarding_data.dart';
import 'package:fitness/data/models/workout_log/workout_log_model.dart';
import 'package:fitness/data/services/billing/access_policy.dart';
import 'package:fitness/data/services/billing/complimentary_access.dart';
import 'package:fitness/data/services/billing/paywall_service.dart';
import 'package:fitness/data/services/billing/subscription_service.dart';
import 'package:fitness/data/services/coach/checkin_store.dart';
import 'package:fitness/data/services/coach/exercise_coach_service.dart';
import 'package:fitness/domain/coach/session_load.dart';
import 'package:fitness/data/services/workout_log/exercise_history_service.dart';
import 'package:fitness/data/services/workout_log/workout_draft_storage.dart';
import 'package:fitness/data/services/workout_log/workout_log_remote_service.dart';
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/core/widgets/premium_gate.dart';
import 'package:fitness/ui/features/energy/views/energy_widgets.dart';
import 'package:fitness/ui/features/fitness/view_models/exercise_coach_view_model.dart';
import 'package:fitness/ui/features/fitness/views/exercise_detail/detail_widgets.dart';
import 'package:fitness/ui/features/fitness/views/exercise_hero_page.dart';
import 'package:fitness/ui/features/fitness/views/exercise_history_section.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import '../fakes/fake_exercise_coach.dart';
import '../unit/coach/coach_fixtures.dart';

const _bench = Exercise(
  name: 'Bench Press',
  sets: 3,
  reps: '8-10',
  targetKg: 60,
  notes: 'chest, triceps | Keep your shoulder blades pinned back.',
);

class _Subs extends SubscriptionService {
  final bool pro;
  _Subs(this.pro);
  @override
  bool get isPro => pro;
}

class _NoComp extends ComplimentaryAccess {
  _NoComp();
  @override
  bool get isGranted => false;
}

class _Paywall extends PaywallService {
  _Paywall(super.subs);
  @override
  Future<bool> present({String? offeringIdentifier, String source = 'unknown'}) async => false;
}

class _Remote implements WorkoutLogRemoteDataSource {
  final saved = <List<Exercise>>[];
  final days = <(DateTime, String?)>[];
  bool fail = false;
  Completer<void>? gate;

  @override
  Future<WorkoutSessionModel> saveCompleteSession({
    required DateTime sessionDate,
    required List<Exercise> exercises,
    String? dayLabel,
    String? workoutPlanId,
    int durationMins = 0,
    String? notes,
  }) async {
    if (gate != null) await gate!.future;
    if (fail) throw Exception('offline');
    saved.add(exercises);
    days.add((sessionDate, dayLabel));
    return WorkoutSessionModel(sessionDate: sessionDate);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Run {
  final coach = FakeExerciseCoach();
  late final ExerciseCoachViewModel viewModel;
  final remote = _Remote();
  final added = <(List<Exercise>, bool)>[];
  var completed = 0;
  var sessionReads = 0;
}

Future<_Run> _open(
  WidgetTester t, {
  bool pro = true,
  bool canAdd = true,
  bool planMatches = true,
  double width = 390,
  ExerciseAddOutcome? outcome,
}) async {
  final run = _Run();
  await sl.reset();
  final subs = _Subs(pro);
  sl.registerSingleton<AccessPolicy>(AccessPolicy(subs, _NoComp()));
  sl.registerSingleton<PaywallService>(_Paywall(subs));
  sl.registerSingleton<WorkoutLogRemoteDataSource>(run.remote);
  final sessions = [
    logged(3, {'Bench Press': sets(3, 10, 60)}),
    logged(10, {'Bench Press': sets(3, 10, 60)}),
    logged(17, {'Bench Press': sets(3, 10, 57.5)}),
  ];
  final history = ExerciseHistoryService(
    fetch: () async {
      run.sessionReads++;
      return sessions;
    },
    now: () => coachNow,
  );
  sl.registerSingleton<ExerciseHistoryService>(history);

  final coach = ExerciseCoachViewModel(
    exercise: _bench,
    today: const [_bench],
    sessions: () => history.sessions(),
    bodyGoal: () async => null,
    profile: () async => const OnboardingData(goal: 'Build Muscle', experience: 'Experienced'),
    coach: run.coach,
    checkIns: MemoryCheckInStore(),
    allowed: () => pro,
    now: () => coachNow,
  );

  run.viewModel = coach;
  t.view.physicalSize = Size(width, 3200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ExerciseHeroPage(
              exercise: _bench,
              exerciseIndex: 0,
              sessionExercises: const [_bench],
              coach: coach,
              workoutDate: DateTime(2026, 11, 24),
              dayLabel: 'Tuesday',
              onComplete: () => run.completed++,
              onAddExercises: canAdd
                  ? (list, {required toPlan}) async {
                      run.added.add((list, toPlan));
                      return outcome ?? (toPlan ? ExerciseAddOutcome.todayAndPlan : ExerciseAddOutcome.today);
                    }
                  : null,
              canAddToPlan: () async => planMatches,
            ),
          )),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return run;
}

Finder _in<T>(Finder what) => find.descendant(of: find.byType(T), matching: what);

/// The boxes of the log dialog, not the coach's.
final _logFields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
final _composer = find.descendant(of: find.byType(ChatComposer), matching: find.byType(TextField));

List<String> _fields(WidgetTester t) =>
    t.widgetList<TextField>(_logFields).map((f) => f.controller!.text).toList();

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDown(() async => sl.reset());

  group('the design', () {
    testWidgets('name, muscles, figures and the plan cue as the safety tip', (t) async {
      await _open(t);
      expect(find.text('Bench Press'), findsOneWidget);
      expect(find.text('Chest'), findsWidgets);
      expect(find.text('Triceps'), findsWidgets);
      for (final label in ['Sets', 'Reps', 'Last weight']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(_in<DetailStats>(find.text('60 kg')), findsOneWidget);
      expect(find.text('Plan target 60 kg · Tap to log your sets'), findsOneWidget);
      expect(find.text('Safety tip'), findsOneWidget);
      expect(find.text('Keep your shoulder blades pinned back.'), findsOneWidget);
      expect(find.text('Tutorials'), findsOneWidget);
      expect(find.text('Complete exercise'), findsOneWidget);
    });

    testWidgets('history is one line per visit', (t) async {
      await _open(t);
      expect(_in<ExerciseHistorySection>(find.text('Nov 23')), findsOneWidget);
      expect(_in<ExerciseHistorySection>(find.text('Nov 16')), findsOneWidget);
      expect(find.text('3 × 10 @ 60 kg'), findsNWidgets(2));
      expect(_in<ExerciseHistorySection>(find.text('Nov 9')), findsOneWidget);
      expect(find.text('3 × 10 @ 57.5 kg'), findsOneWidget);
    });

    testWidgets('the tip falls back when the notes hold no cue', (t) async {
      expect(SafetyTipCard.tipFor(null), SafetyTipCard.fallback);
      expect(SafetyTipCard.tipFor('chest'), SafetyTipCard.fallback);
      expect(SafetyTipCard.tipFor('set 1: 10 reps @ 60kg | set 2: 8 reps @ 60kg'), SafetyTipCard.fallback);
      expect(SafetyTipCard.tipFor('chest | Brace.'), 'Brace.');
    });

    testWidgets('does not overflow on a narrow phone', (t) async {
      await _open(t, width: 320);
      await t.tap(find.text('Should I add anything?'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('technique notes are in the menu', (t) async {
      await _open(t);
      await t.tap(find.bySemanticsLabel('More options'));
      await t.pumpAndSettle();
      expect(find.text('Full history'), findsOneWidget);
      expect(find.text('Add an exercise'), findsOneWidget);
      await t.tap(find.text('Technique notes'));
      await t.pumpAndSettle();
      expect(find.text(_bench.notes!), findsOneWidget);
    });
  });

  group('logging still works as before', () {
    testWidgets('tapping the figures opens the log; saving sends the sets', (t) async {
      final run = await _open(t);
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      expect(find.text('Save log'), findsOneWidget);

      for (var i = 0; i < 3; i++) {
        await t.enterText(_logFields.at(i * 2), '60');
        await t.enterText(_logFields.at(i * 2 + 1), '9');
      }
      await t.tap(find.text('Save log'));
      await t.pumpAndSettle();

      expect(run.remote.saved.single.single.notes,
          'set 1: 9 reps @ 60kg | set 2: 9 reps @ 60kg | set 3: 9 reps @ 60kg');
    });

    testWidgets('leaving with typed sets asks first', (t) async {
      await _open(t);
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      await t.enterText(_logFields.first, '60');
      // Close the dialog without saving.
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();

      await t.tap(find.bySemanticsLabel('Back'));
      await t.pumpAndSettle();
      expect(find.text('Save before leaving?'), findsOneWidget);
      await t.tap(find.text('Discard'));
      await t.pumpAndSettle();
      expect(find.byType(ExerciseHeroPage), findsNothing);
    });

    testWidgets('leaving with nothing typed just leaves', (t) async {
      await _open(t);
      await t.tap(find.bySemanticsLabel('Back'));
      await t.pumpAndSettle();
      expect(find.byType(ExerciseHeroPage), findsNothing);
    });

    testWidgets('Complete exercise tells the workout', (t) async {
      final run = await _open(t);
      await t.tap(find.text('Complete exercise'));
      expect(run.completed, 1);
    });
  });

  group('the coach', () {
    testWidgets('shows the recommendation without calling the model', (t) async {
      final run = await _open(t);
      expect(find.text('3 × 8-10 @ 62.5 kg'), findsOneWidget);
      expect(find.text('+2.5 kg'), findsOneWidget);
      expect(run.coach.requests, isEmpty);
    });

    testWidgets('Use this fills the log with the recommended numbers', (t) async {
      await _open(t);
      await t.tap(find.text('Use this'));
      await t.pumpAndSettle();
      expect(find.text('Save log'), findsOneWidget);
      expect(_fields(t), ['62.5', '8-10', '62.5', '8-10', '62.5', '8-10']);
    });

    testWidgets('asking why adds the question, the answer and where it came from', (t) async {
      await _open(t);
      await t.tap(find.text('Why these numbers?'));
      await t.pumpAndSettle();
      expect(find.text('Coach note about this set.'), findsOneWidget);
      expect(find.text('Written by your AI coach'), findsOneWidget);
      // Asked once is enough: the question is now a message, not a choice.
      expect(find.widgetWithText(ReplyChip, 'Why these numbers?'), findsNothing);
      expect(find.text('Why these numbers?'), findsOneWidget);
    });

    testWidgets('when the coach cannot be reached it explains, without repeating itself', (t) async {
      final run = await _open(t);
      run.coach.error = ExerciseCoachError.premiumRequired;
      final reason = run.viewModel.recommendation!.reason;
      await t.tap(find.text('Why these numbers?'));
      await t.pumpAndSettle();
      expect(find.text(reason), findsOneWidget);
      expect(find.textContaining('Nov 23: 3 × 10 @ 60 kg'), findsOneWidget);
      expect(find.textContaining('Your Pro access could not be confirmed'), findsOneWidget);

      run.coach.error = null;
      await t.tap(find.text('Try the coach again'));
      await t.pumpAndSettle();
      expect(find.text('Coach note about this set.'), findsOneWidget);
    });

    testWidgets('the numbers can be taken while a reply is on its way', (t) async {
      final run = await _open(t);
      run.coach.gate = Completer<void>();
      await t.tap(find.text('Why these numbers?'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('BeFit Bot is thinking…'), findsOneWidget);
      expect(find.widgetWithText(ReplyChip, 'Use this'), findsOneWidget);
      expect(find.widgetWithText(ReplyChip, 'Should I add anything?'), findsNothing);
      run.coach.gate!.complete();
      await t.pumpAndSettle();
      expect(find.text('Coach note about this set.'), findsOneWidget);
    });

    testWidgets('how you feel is asked with choices and answered', (t) async {
      final run = await _open(t);
      await t.tap(find.text('How I feel today'));
      await t.pumpAndSettle();
      expect(find.text('How do you feel today?'), findsOneWidget);
      await t.tap(find.widgetWithText(ReplyChip, 'Very sore'));
      await t.pumpAndSettle();
      expect(run.viewModel.soreness, Soreness.verySore);
      expect(find.textContaining('Call it here. '), findsOneWidget);
      expect(find.widgetWithText(ReplyChip, 'Use this'), findsOneWidget);
    });

    testWidgets('suggestions become choices, and backing out says nothing', (t) async {
      final run = await _open(t);
      await t.tap(find.text('Should I add anything?'));
      await t.pumpAndSettle();
      final name = run.viewModel.suggestions!.first.exercise.name;
      await t.tap(find.widgetWithText(ReplyChip, 'Add $name'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(run.added, isEmpty);
      expect(find.textContaining('Done.'), findsNothing);

      await t.tap(find.widgetWithText(ReplyChip, 'Add $name'));
      await t.pumpAndSettle();
      await t.tap(find.text('Just today'));
      await t.pumpAndSettle();
      expect(run.added.single.$1.single.name, name);
      expect(find.text('Done. $name added.'), findsOneWidget);
      expect(find.widgetWithText(ReplyChip, 'Add $name'), findsNothing);
    });

    testWidgets('a finisher is added in one go', (t) async {
      final run = await _open(t);
      await t.tap(find.text('Build me a finisher'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ReplyChip, 'Add all 3 to today'));
      await t.pumpAndSettle();
      await t.tap(find.text('Just today'));
      await t.pumpAndSettle();
      expect(run.added.single.$1, hasLength(3));
      expect(find.text('Done. 3 exercises added.'), findsOneWidget);
    });

    testWidgets('a typed question is sent and answered', (t) async {
      final run = await _open(t);
      await t.enterText(_composer, '  How long should I rest?  ');
      await t.pump();
      await t.tap(find.bySemanticsLabel('Send'));
      await t.pumpAndSettle();
      final sent = run.coach.requests.single;
      expect(sent.ask, CoachAsk.chat);
      expect(sent.question, 'How long should I rest?');
      expect(sent.botName, 'BeFit Bot');
      expect(sent.conversation, isEmpty);
      expect(find.text('How long should I rest?'), findsOneWidget);
      expect(find.text('Coach note about this set.'), findsOneWidget);
      expect(t.widget<TextField>(_composer).controller!.text, isEmpty);

      // What was said goes with the next question.
      await t.enterText(_composer, 'And after that?');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(run.coach.requests.last.conversation.map((c) => c.text),
          ['How long should I rest?', 'Coach note about this set.']);
    });

    testWidgets('nothing is sent for an empty box or while a reply is coming', (t) async {
      final run = await _open(t);
      await t.enterText(_composer, '   ');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      expect(run.coach.requests, isEmpty);

      run.coach.gate = Completer<void>();
      await t.enterText(_composer, 'First');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.enterText(_composer, 'Second');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      expect(run.coach.requests, hasLength(1));
      // Kept, to send once the first is answered.
      expect(t.widget<TextField>(_composer).controller!.text, 'Second');
      run.coach.gate!.complete();
      await t.pumpAndSettle();
    });

    testWidgets('a question that cannot be answered says why', (t) async {
      final run = await _open(t);
      run.coach.error = ExerciseCoachError.premiumRequired;
      await t.enterText(_composer, 'Can I go heavier?');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(find.textContaining('couldn\'t confirm your Pro access'), findsOneWidget);
    });

    testWidgets('the complete button makes way for the keyboard', (t) async {
      await _open(t);
      expect(find.text('Complete exercise'), findsOneWidget);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await t.pumpAndSettle();
      expect(find.text('Complete exercise'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('start over clears the conversation', (t) async {
      await _open(t);
      await t.tap(find.text('Why these numbers?'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Start over'));
      await t.pumpAndSettle();
      expect(find.text('Coach note about this set.'), findsNothing);
      expect(find.byTooltip('Start over'), findsNothing);
    });

    testWidgets('a long conversation fits a narrow phone', (t) async {
      await _open(t, width: 320);
      for (final choice in ['Why these numbers?', 'How I feel today', 'A bit sore', 'Build me a finisher']) {
        await t.tap(find.widgetWithText(ReplyChip, choice));
        await t.pumpAndSettle();
      }
      expect(t.takeException(), isNull);
    });

    /// Asks the coach what to add and taps the first one offered.
    Future<String> tapFirstSuggestion(WidgetTester t, _Run run) async {
      await t.tap(find.text('Should I add anything?'));
      await t.pumpAndSettle();
      final name = run.viewModel.suggestions!.first.exercise.name;
      await t.tap(find.widgetWithText(ReplyChip, 'Add $name'));
      await t.pumpAndSettle();
      return name;
    }

    testWidgets('very sore says stop but still lets you carry on', (t) async {
      final run = await _open(t);
      await t.tap(find.text('How I feel today'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(ReplyChip, 'Very sore'));
      await t.pumpAndSettle();
      await t.tap(find.text('Should I add anything?'));
      await t.pumpAndSettle();
      for (final s in run.viewModel.suggestions!) {
        expect(find.widgetWithText(ReplyChip, 'Add ${s.exercise.name}'), findsOneWidget);
      }
    });

    testWidgets('an addition can go to the plan as well', (t) async {
      final run = await _open(t);
      await tapFirstSuggestion(t, run);
      await t.tap(find.text('Also add to my plan'));
      await t.pumpAndSettle();
      expect(run.added.single.$2, isTrue);
      expect(find.textContaining('to today and to your plan.'), findsOneWidget);
    });

    testWidgets('the plan choice is off when this is not a plan day', (t) async {
      final run = await _open(t, planMatches: false);
      await tapFirstSuggestion(t, run);
      expect(find.text('This workout is not a day in your saved plan.'), findsOneWidget);
      await t.tap(find.text('Also add to my plan'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(run.added, isEmpty);
    });

    testWidgets('a plan that could not be saved is reported', (t) async {
      final run = await _open(t, outcome: ExerciseAddOutcome.planFailed);
      await tapFirstSuggestion(t, run);
      await t.tap(find.text('Also add to my plan'));
      await t.pumpAndSettle();
      expect(find.textContaining('your plan could not be saved'), findsOneWidget);
    });

    testWidgets('suggestions have no add choice when the page cannot add', (t) async {
      await _open(t, canAdd: false);
      await t.tap(find.text('Should I add anything?'));
      await t.pumpAndSettle();
      expect(find.text('Coach advice about the session.'), findsOneWidget);
      expect(find.textContaining('Add '), findsNothing);
    });

    testWidgets('"Add an exercise" in the menu asks the coach', (t) async {
      final run = await _open(t);
      await t.tap(find.bySemanticsLabel('More options'));
      await t.pumpAndSettle();
      await t.tap(find.text('Add an exercise'));
      await t.pumpAndSettle();
      expect(run.coach.requests.single.ask, CoachAsk.suggest);
      expect(find.text('Coach advice about the session.'), findsOneWidget);
    });
  });

  group('performance', () {
    testWidgets('replaces the session card with a chart of the logs', (t) async {
      await _open(t);
      expect(find.text('Today\'s session'), findsNothing);
      expect(find.text('Performance'), findsOneWidget);
      expect(find.byType(LineChart), findsOneWidget);
      expect(find.text('Latest, Nov 23'), findsOneWidget);
      expect(find.text('Up 2.5 kg since Nov 9'), findsOneWidget);
      expect(find.text('Best 60 kg on Nov 16'), findsOneWidget);
      expect(find.text('10 × 60 kg · 10 × 60 kg · 10 × 60 kg'), findsOneWidget);
    });

    testWidgets('the measure can be changed', (t) async {
      await _open(t);
      await t.tap(find.text('Volume'));
      await t.pumpAndSettle();
      expect(find.text('1,800 kg'), findsOneWidget);
      expect(find.text('Up 75 kg since Nov 9'), findsOneWidget);
      await t.tap(find.text('Est. 1-rep max'));
      await t.pumpAndSettle();
      expect(find.text('80 kg'), findsOneWidget);
    });

    testWidgets('tapping the chart shows that day', (t) async {
      await _open(t);
      expect(find.text('Nov 9 · 57.5 kg'), findsNothing);
      final box = t.getRect(find.byType(LineChart));
      // The first point sits just right of the axis labels, at the bottom.
      await t.tapAt(Offset(box.left + 46, box.bottom - 4));
      await t.pumpAndSettle();
      expect(find.text('Nov 9 · 57.5 kg'), findsOneWidget);
    });

    testWidgets('fits a narrow phone', (t) async {
      await _open(t, width: 320);
      expect(t.takeException(), isNull);
    });
  });

  group('saving', () {
    /// Types into set [i] of the open log dialog and closes it without saving.
    Future<void> typeAndClose(WidgetTester t, {String weight = '60', String reps = '9'}) async {
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      await t.enterText(_logFields.at(0), weight);
      await t.enterText(_logFields.at(1), reps);
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
    }

    Future<void> saveAll(WidgetTester t, String weight) async {
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await t.enterText(_logFields.at(i * 2), weight);
        await t.enterText(_logFields.at(i * 2 + 1), '9');
      }
      await t.tap(find.text('Save log'));
      await t.pumpAndSettle();
    }

    testWidgets('files the log under the workout\'s own day', (t) async {
      final run = await _open(t);
      await saveAll(t, '60');
      expect(run.remote.days.single, (DateTime(2026, 11, 24), 'Tuesday'));
    });

    testWidgets('a successful save reports no error', (t) async {
      final run = await _open(t);
      await saveAll(t, '60');
      expect(run.remote.saved, hasLength(1));
      expect(find.textContaining('Failed to save'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('nothing more is asked once the sets are saved', (t) async {
      final run = await _open(t);
      await saveAll(t, '60');
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      expect(find.text('Save your sets first?'), findsNothing);
      expect(run.completed, 1);
      expect(run.remote.saved, hasLength(1));
    });

    testWidgets('completing with unsaved sets asks, then saves and completes', (t) async {
      final run = await _open(t);
      await typeAndClose(t);
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      expect(find.text('Save your sets first?'), findsOneWidget);
      expect(run.completed, 0);

      await t.tap(find.text('Save and complete'));
      await t.pumpAndSettle();
      expect(run.completed, 1);
      // Only the typed set counts; the untouched ones are not made up from the
      // plan's target reps.
      expect(run.remote.saved.single.single.notes, 'set 1: 9 reps @ 60kg | set 2: 0 reps | set 3: 0 reps');
    });

    testWidgets('completing without saving sends nothing', (t) async {
      final run = await _open(t);
      await typeAndClose(t);
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      await t.tap(find.text('Complete without saving'));
      await t.pumpAndSettle();
      expect(run.completed, 1);
      expect(run.remote.saved, isEmpty);
    });

    testWidgets('dismissing the question stays on the exercise', (t) async {
      final run = await _open(t);
      await typeAndClose(t);
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      expect(run.completed, 0);
      expect(find.byType(ExerciseHeroPage), findsOneWidget);
    });

    testWidgets('a failed save does not complete or lose what was typed', (t) async {
      final run = await _open(t);
      run.remote.fail = true;
      await typeAndClose(t);
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save and complete'));
      await t.pumpAndSettle();
      expect(run.completed, 0);
      expect(find.byType(ExerciseHeroPage), findsOneWidget);
    });

    testWidgets('a failed save from the leave question stays on the page', (t) async {
      final run = await _open(t);
      run.remote.fail = true;
      await typeAndClose(t);
      await t.tap(find.bySemanticsLabel('Back'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.byType(ExerciseHeroPage), findsOneWidget);
    });

    testWidgets('editing after a save counts as unsaved again', (t) async {
      final run = await _open(t);
      await saveAll(t, '60');
      await typeAndClose(t, weight: '65');
      await t.tap(find.bySemanticsLabel('Back'));
      await t.pumpAndSettle();
      expect(find.text('Save before leaving?'), findsOneWidget);
      expect(run.remote.saved, hasLength(1));
    });

    testWidgets('two saves cannot run at once', (t) async {
      final run = await _open(t);
      run.remote.gate = Completer<void>();
      await typeAndClose(t);
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save and complete'));
      await t.pump();
      // A second go while the first is still on its way.
      await t.tap(find.text('Complete exercise'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save and complete'));
      await t.pump();
      run.remote.gate!.complete();
      await t.pumpAndSettle();
      expect(run.remote.saved, hasLength(1));
    });
  });

  group('free users', () {
    testWidgets('see locked cards, and nothing is read or sent', (t) async {
      final run = await _open(t, pro: false);
      expect(find.byType(PremiumLockedCard), findsWidgets);
      expect(find.text('Get coached on every set'), findsOneWidget);
      // The last weight is a lock, not a number.
      expect(find.descendant(of: find.byType(DetailStats), matching: find.byIcon(Icons.lock_outline_rounded)),
          findsOneWidget);
      expect(find.text('60 kg'), findsNothing);
      expect(find.text('Performance'), findsNothing);
      expect(run.sessionReads, 0);
      expect(run.coach.requests, isEmpty);
    });

    testWidgets('can still log and complete', (t) async {
      final run = await _open(t, pro: false);
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      expect(find.text('Save log'), findsOneWidget);
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      await t.tap(find.text('Complete exercise'));
      expect(run.completed, 1);
    });
  });

  group('the draft', () {
    testWidgets('typing in the log publishes the sets to the workout', (t) async {
      final published = <List<DraftSet>>[];
      await sl.reset();
      final subs = _Subs(false);
      sl.registerSingleton<AccessPolicy>(AccessPolicy(subs, _NoComp()));
      sl.registerSingleton<PaywallService>(_Paywall(subs));
      sl.registerSingleton<ExerciseHistoryService>(ExerciseHistoryService(fetch: () async => const []));
      t.view.physicalSize = const Size(390, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: ExerciseHeroPage(
          exercise: _bench,
          exerciseIndex: 0,
          onComplete: () {},
          onSetsChanged: published.add,
          coach: ExerciseCoachViewModel(
            exercise: _bench,
            today: const [_bench],
            sessions: () async => const [],
            bodyGoal: () async => null,
            profile: () async => null,
            coach: FakeExerciseCoach(),
            checkIns: MemoryCheckInStore(),
            allowed: () => false,
          ),
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('Sets'));
      await t.pumpAndSettle();
      await t.enterText(_logFields.first, '42');
      expect(published.last.first.weight, '42');
    });
  });
}
