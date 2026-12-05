import 'dart:async';

import 'package:fitness/data/services/coach/exercise_coach_service.dart';
import 'package:fitness/domain/coach/exercise_catalog.dart';
import 'package:fitness/domain/coach/exercise_recommendation.dart';
import 'package:fitness/domain/coach/session_load.dart';
import 'package:fitness/domain/models/exercise_history.dart';
import 'package:fitness/ui/features/fitness/view_models/exercise_coach_view_model.dart';
import 'package:flutter/foundation.dart';

/// Plain words for why the coach's own answer is not being shown.
String coachErrorText(ExerciseCoachError error) => switch (error) {
      ExerciseCoachError.offline => 'You are offline, so this is the app\'s own advice.',
      ExerciseCoachError.rateLimited => 'Too many requests just now. Showing the app\'s own advice.',
      ExerciseCoachError.premiumRequired =>
        'Your Pro access could not be confirmed. Showing the app\'s own advice.',
      ExerciseCoachError.server => 'The coach could not answer. Showing the app\'s own advice.',
    };

/// Where an answer came from.
String coachSourceText(CoachAnswer answer) => answer.error != null
    ? coachErrorText(answer.error!)
    : answer.fromModel
        ? 'Written by your AI coach'
        : 'The app\'s own advice';

enum CoachChoiceKind {
  use,
  useAlternative,
  why,
  alternative,
  keep,
  feeling,
  soreness,
  suggest,
  workout,
  add,
  addAll,
  back,
}

/// One tap-to-answer option under the coach's last message.
class CoachChoice {
  final CoachChoiceKind kind;
  final String label;
  final Soreness? soreness;
  final Suggestion? pick;

  /// The one the coach is steering towards.
  final bool primary;

  const CoachChoice(this.kind, this.label, {this.soreness, this.pick, this.primary = false});
}

class CoachMessage {
  final String text;
  final bool fromUser;

  /// A line under the bubble saying where the words came from.
  final String? note;

  const CoachMessage(this.text, {this.fromUser = false, this.note});
}

enum _Step { main, alternative, soreness, picks, workout }

/// The coach's advice as a conversation: tap a choice, or type a question.
///
/// The opening message is the view model's recommendation, so it is not kept
/// here. The numbers stay the app's: the model is only asked to explain them
/// or to pick extra exercises.
class CoachChatController extends ChangeNotifier {
  final ExerciseCoachViewModel vm;

  /// Puts a prescription into the log.
  final void Function(SetPrescription prescription, {required bool alternative}) onUse;

  /// Adds exercises to the workout, answering whether they were. Null when the
  /// page cannot change the workout.
  final Future<bool> Function(List<Suggestion> picks, String source)? onAdd;

  CoachChatController({required this.vm, required this.onUse, this.onAdd});

  final List<CoachMessage> _messages = [];
  _Step _step = _Step.main;
  bool _thinking = false;
  bool _adding = false;
  bool _shownAlternative = false;
  bool _disposed = false;

  /// Moves on at "Start over", so a late reply is not added to the new chat.
  int _chat = 0;

  List<CoachMessage> get messages => List.unmodifiable(_messages);
  bool get thinking => _thinking;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _say(String text, {String? note}) => _messages.add(CoachMessage(text, note: note));
  void _answer(String text) => _messages.add(CoachMessage(text, fromUser: true));

  /// What can be tapped now.
  List<CoachChoice> get choices {
    final rec = vm.recommendation;
    if (rec == null || vm.loading || vm.unavailable) return const [];
    const back = CoachChoice(CoachChoiceKind.back, 'Back');
    final use = CoachChoice(CoachChoiceKind.use, 'Use this', primary: true);
    // The numbers can always be taken, even while waiting on a reply.
    if (_thinking) return [use];

    switch (_step) {
      case _Step.alternative:
        final alt = rec.alternative;
        if (alt != null) {
          return [
            CoachChoice(CoachChoiceKind.useAlternative, 'Use ${alt.label}', primary: true),
            CoachChoice(CoachChoiceKind.keep, 'Keep ${rec.target.label}'),
          ];
        }
      case _Step.soreness:
        return [
          for (final s in Soreness.values)
            CoachChoice(CoachChoiceKind.soreness, sorenessLabel(s), soreness: s),
          const CoachChoice(CoachChoiceKind.back, 'Never mind'),
        ];
      case _Step.picks:
        final picks = vm.suggestions;
        if (onAdd != null && picks != null && picks.isNotEmpty) {
          return [
            for (final p in picks) CoachChoice(CoachChoiceKind.add, 'Add ${p.exercise.name}', pick: p),
            back,
          ];
        }
      case _Step.workout:
        final picks = vm.workout;
        if (onAdd != null && picks != null && picks.isNotEmpty) {
          return [
            CoachChoice(CoachChoiceKind.addAll, 'Add all ${picks.length} to today', primary: true),
            back,
          ];
        }
      case _Step.main:
        break;
    }

    final why = vm.why;
    final free = vm.busy == null;
    return [
      use,
      if (free && why == null) const CoachChoice(CoachChoiceKind.why, 'Why these numbers?'),
      if (free && why?.error != null) const CoachChoice(CoachChoiceKind.why, 'Try the coach again'),
      if (rec.alternative != null && !_shownAlternative)
        const CoachChoice(CoachChoiceKind.alternative, 'Another option'),
      const CoachChoice(CoachChoiceKind.feeling, 'How I feel today'),
      if (free) const CoachChoice(CoachChoiceKind.suggest, 'Should I add anything?'),
      if (free) const CoachChoice(CoachChoiceKind.workout, 'Build me a finisher'),
    ];
  }

  Future<void> choose(CoachChoice choice) async {
    final rec = vm.recommendation;
    if (rec == null || _disposed) return;
    switch (choice.kind) {
      case CoachChoiceKind.use:
        _take(choice.label, rec.target, alternative: false);
      case CoachChoiceKind.useAlternative:
        if (rec.alternative != null) _take(choice.label, rec.alternative!, alternative: true);
      case CoachChoiceKind.why:
        await _why(choice.label);
      case CoachChoiceKind.alternative:
        _answer(choice.label);
        _shownAlternative = true;
        _say('You could do ${rec.alternative!.label} instead. ${rec.alternativeReason ?? ''}'.trim());
        _step = _Step.alternative;
        _notify();
      case CoachChoiceKind.keep:
        _answer(choice.label);
        _say('Good. ${rec.target.label} it is.');
        _step = _Step.main;
        _notify();
      case CoachChoiceKind.feeling:
        _answer(choice.label);
        _say('How do you feel today?');
        _step = _Step.soreness;
        _notify();
      case CoachChoiceKind.soreness:
        await _feel(choice);
      case CoachChoiceKind.suggest:
        await _more(choice.label, workout: false);
      case CoachChoiceKind.workout:
        await _more(choice.label, workout: true);
      case CoachChoiceKind.add:
        await _add([choice.pick!], 'suggestion', choice.label);
      case CoachChoiceKind.addAll:
        await _add(List.of(vm.workout ?? const []), 'workout', choice.label);
      case CoachChoiceKind.back:
        _step = _Step.main;
        _notify();
    }
  }

  /// A typed question. False when it was not taken, so the text can be kept.
  bool send(String text, {String botName = ''}) {
    final question = text.trim();
    if (question.isEmpty || _thinking || vm.busy != null || vm.recommendation == null || _disposed) {
      return false;
    }
    unawaited(_reply(question, botName));
    return true;
  }

  Future<void> _reply(String question, String botName) async {
    final before = [for (final m in _messages) CoachTurn(m.text, fromUser: m.fromUser)];
    _answer(question);
    _step = _Step.main;
    CoachAnswer? answer;
    final current = await _wait(
        () async => answer = await vm.chat(question, botName: botName, conversation: before));
    if (!current) return;
    final said = answer;
    if (said == null) {
      _say(_changed);
    } else {
      _say(said.note, note: said.fromModel ? 'Written by your AI coach' : null);
    }
    _notify();
  }

  void startOver() {
    _chat++;
    _messages.clear();
    _step = _Step.main;
    _thinking = false;
    _shownAlternative = false;
    _notify();
  }

  void _take(String label, SetPrescription p, {required bool alternative}) {
    _answer(label);
    _say('I\'ve put ${p.label} into your log. Check it over, then save.');
    _step = _Step.main;
    _notify();
    onUse(p, alternative: alternative);
  }

  /// Runs a request with the "thinking" line up. False when the chat was
  /// cleared or closed meanwhile, so the reply should be dropped.
  Future<bool> _wait(Future<void> Function() request) async {
    final chat = _chat;
    _thinking = true;
    _notify();
    await request();
    if (_disposed || chat != _chat) return false;
    _thinking = false;
    return true;
  }

  static const _changed = 'Your session changed while I was thinking. Ask me again.';

  Future<void> _why(String label) async {
    if (_thinking || vm.busy != null) return;
    _answer(label);
    _step = _Step.main;
    final before = vm.why;
    if (!await _wait(vm.askWhy)) return;
    final answer = vm.why;
    if (answer == null || identical(answer, before)) {
      _say(_changed);
    } else {
      // The app's own note is the reason already on screen, so say what it
      // was worked out from instead.
      _say(answer.fromModel ? answer.note : _basis(), note: coachSourceText(answer));
    }
    _notify();
  }

  String _basis() {
    final rec = vm.recommendation!;
    final lines = vm.recentHistory.take(3).toList();
    final seen = lines.isEmpty
        ? 'Nothing is logged for this one yet, so start steady and log it.'
        : 'Here is what I\'m going on:\n${lines.join('\n')}';
    return '$seen\nFor ${goalName(rec.goal)}, ${rec.goalRange.label} reps is the usual range.';
  }

  Future<void> _feel(CoachChoice choice) async {
    if (_thinking) return;
    _answer(choice.label);
    _step = _Step.main;
    await vm.setSoreness(choice.soreness);
    if (_disposed) return;
    final load = vm.session;
    if (load != null) _say('${load.headline}. ${load.advice}');
    _notify();
  }

  Future<void> _more(String label, {required bool workout}) async {
    if (_thinking || vm.busy != null) return;
    _answer(label);
    _step = _Step.main;
    final before = vm.lastAnswer;
    if (!await _wait(workout ? vm.generateWorkout : vm.suggest)) return;
    final answer = vm.lastAnswer;
    final picks = workout ? vm.workout : vm.suggestions;
    if (answer == null || identical(answer, before) || picks == null) {
      _say(_changed);
      _notify();
      return;
    }
    final advice = answer.fromModel && answer.sessionAdvice.isNotEmpty
        ? answer.sessionAdvice
        : vm.session!.advice;
    _say(advice, note: coachSourceText(answer));
    if (picks.isEmpty) {
      _say('Nothing else to suggest for this session.');
    } else {
      _say(picks.map(_line).join('\n\n'));
      _step = workout ? _Step.workout : _Step.picks;
    }
    _notify();
  }

  static String _line(Suggestion s) {
    final weight = s.weightKg == null ? '' : ' @ ${formatKg(s.weightKg!)} kg';
    return '${s.exercise.name}: ${s.sets} × ${s.reps}$weight\n${s.why}';
  }

  Future<void> _add(List<Suggestion> picks, String source, String label) async {
    final add = onAdd;
    if (add == null || _adding || picks.isEmpty) return;
    _adding = true;
    // Nothing is said until the person has chosen where it goes: backing out
    // of that question leaves the chat as it was.
    final added = await add(picks, source);
    _adding = false;
    if (_disposed || !added) return;
    _answer(label);
    final what = picks.length == 1 ? picks.single.exercise.name : '${picks.length} exercises';
    _say('Done. $what added.');
    final left = source == 'workout' ? vm.workout : vm.suggestions;
    if (left == null || left.isEmpty) _step = _Step.main;
    _notify();
  }
}
