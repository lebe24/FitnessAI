import 'dart:async';

import 'package:fitness/domain/coach/exercise_catalog.dart';
import 'package:fitness/domain/coach/exercise_recommendation.dart';
import 'package:fitness/domain/energy/bot_settings.dart';
import 'package:fitness/ui/features/analytic/views/body/body_ui.dart';
import 'package:fitness/ui/features/energy/view_models/energy_chat_controller.dart';
import 'package:fitness/ui/features/energy/views/bot_mascot.dart';
import 'package:fitness/ui/features/energy/views/energy_widgets.dart';
import 'package:fitness/ui/features/fitness/view_models/coach_chat_controller.dart';
import 'package:fitness/ui/features/fitness/view_models/exercise_coach_view_model.dart';
import 'package:flutter/material.dart';

/// The coach on the exercise page: what to lift today, said by the person's
/// bot, with choices to tap and a box to type in.
class CoachChat extends StatefulWidget {
  final ExerciseCoachViewModel vm;
  final BotSettings bot;
  final void Function(SetPrescription prescription, {required bool alternative}) onUse;
  final Future<bool> Function(List<Suggestion> picks, String source)? onAdd;

  const CoachChat({
    super.key,
    required this.vm,
    required this.onUse,
    this.onAdd,
    this.bot = const BotSettings(),
  });

  @override
  State<CoachChat> createState() => CoachChatState();
}

class CoachChatState extends State<CoachChat> {
  // The keyboard is put away before a dialog or sheet opens over the chat, so
  // it does not come back when that closes.
  late final CoachChatController _chat = CoachChatController(
    vm: widget.vm,
    onUse: (p, {required alternative}) {
      FocusManager.instance.primaryFocus?.unfocus();
      widget.onUse(p, alternative: alternative);
    },
    onAdd: widget.onAdd == null
        ? null
        : (picks, source) {
            FocusManager.instance.primaryFocus?.unfocus();
            return widget.onAdd!(picks, source);
          },
  );
  final _input = TextEditingController();
  final _end = GlobalKey();
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_followReplies);
  }

  /// Keeps a new reply and its choices on screen.
  void _followReplies() {
    final count = _chat.messages.length + (_chat.thinking ? 1 : 0);
    final grew = count > _seen;
    _seen = count;
    if (!grew) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final end = _end.currentContext;
      if (!mounted || end == null) return;
      unawaited(Scrollable.ensureVisible(end,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
    });
  }

  @override
  void dispose() {
    _chat.dispose();
    _input.dispose();
    super.dispose();
  }

  /// Asks "should I add anything?" on the person's behalf, for the page's menu.
  Future<void> suggest() async {
    if (widget.vm.recommendation == null) await widget.vm.load();
    if (!mounted) return;
    await _chat.choose(const CoachChoice(CoachChoiceKind.suggest, 'Should I add anything?'));
  }

  void _send() {
    if (_chat.send(_input.text, botName: widget.bot.name)) _input.clear();
  }

  static Color _colour(CoachAction a) => switch (a) {
        CoachAction.addWeight || CoachAction.addReps || CoachAction.addSet => kBodyLime,
        CoachAction.hold || CoachAction.timed => kBodyBlue,
        CoachAction.easeOff => kBodyAmber,
        CoachAction.findWeight => kBodySoft,
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.vm, _chat]),
        builder: (context, _) => _card(),
      );

  Widget _card() {
    final vm = widget.vm;
    final rec = vm.recommendation;
    final ready = rec != null && !vm.loading && !vm.unavailable;
    final messages = _chat.messages;

    return BodyCard(
      borderColor: kBodyLime.withValues(alpha: 0.28),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BotMascotView(
                mascot: widget.bot.mascot,
                size: 40,
                mood: _chat.thinking ? BotMood.thinking : BotMood.greet,
                animate: false,
                semanticLabel: widget.bot.name,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.bot.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: bodyHeading(15)),
                    Text('Your coach', style: bodyText(11.5, color: kBodyMuted)),
                  ],
                ),
              ),
              if (ready) StatusPill(label: rec.badge, color: _colour(rec.action)),
              if (messages.isNotEmpty)
                IconButton(
                  tooltip: 'Start over',
                  visualDensity: VisualDensity.compact,
                  onPressed: _chat.startOver,
                  icon: const Icon(Icons.refresh_rounded, size: 18, color: kBodyMuted),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (vm.unavailable)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Could not read your training log, so there is no advice yet.',
                    style: bodyText(12.5, color: kBodyMuted, height: 1.45)),
                const SizedBox(height: 10),
                BodyButton(label: 'Try again', filled: false, onPressed: vm.load),
              ],
            )
          else if (!ready)
            const SizedBox(
              height: 64,
              child: Center(
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: kBodyLime)),
              ),
            )
          else ...[
            _Opening(rec),
            for (var i = 0; i < messages.length; i++)
              Padding(
                key: ValueKey(i),
                padding: const EdgeInsets.only(top: 8),
                child: SpeechBubble(
                  messages[i].text,
                  fromUser: messages[i].fromUser,
                  note: messages[i].note,
                  color: kBodyRaised,
                ),
              ),
            if (_chat.thinking)
              Padding(padding: const EdgeInsets.only(top: 8), child: ThinkingLine(widget.bot.name)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in _chat.choices)
                  ReplyChip(label: c.label, primary: c.primary, onTap: () => _chat.choose(c)),
              ],
            ),
            const SizedBox(height: 12),
            ChatComposer(
              key: _end,
              controller: _input,
              hint: 'Ask ${widget.bot.name}…',
              busy: _chat.thinking || vm.busy != null,
              onSend: _send,
            ),
            const SizedBox(height: 8),
            Text('Guidance from your logs, not medical advice.', style: bodyText(10.5, color: kBodyMuted)),
          ],
        ],
      ),
    );
  }
}

/// The first thing said: the numbers for today and why.
class _Opening extends StatelessWidget {
  final ExerciseRecommendation rec;
  const _Opening(this.rec);

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
        decoration: BoxDecoration(
          color: kBodyRaised,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
          ),
          border: Border.all(color: kBodyBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(rec.target.label, style: bodyHeading(21)),
            const SizedBox(height: 5),
            Text(rec.reason, style: bodyText(13, color: kBodySoft, height: 1.5)),
          ],
        ),
      );
}
