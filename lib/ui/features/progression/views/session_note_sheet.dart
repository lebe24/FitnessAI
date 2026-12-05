import 'package:fitness/domain/progression/session_note.dart';
import 'package:fitness/ui/features/progression/view_models/progression_view_model.dart';
import 'package:fitness/ui/features/progression/views/progression_theme.dart';
import 'package:flutter/material.dart';

/// The note on a whole session: how it felt, in taps and in words. Saving keeps
/// it; "Update my plan" also asks the coach what should change.
///
/// Pops true when changes are waiting to be reviewed.
class SessionNoteSheet extends StatefulWidget {
  final SessionNote note;
  final Future<void> Function(SessionNote note) onSave;
  final Future<NoteReply> Function(SessionNote note) onAskCoach;

  /// Why the coach cannot change anything from here, when it cannot.
  final String? blocked;

  const SessionNoteSheet({
    super.key,
    required this.note,
    required this.onSave,
    required this.onAskCoach,
    this.blocked,
  });

  @override
  State<SessionNoteSheet> createState() => _SessionNoteSheetState();
}

class _SessionNoteSheetState extends State<SessionNoteSheet> {
  late final _text = TextEditingController(text: widget.note.text);
  late NoteEffort? _effort = widget.note.effort;
  late final Set<NoteFlag> _flags = {...widget.note.flags};
  bool _asking = false;
  NoteReply? _reply;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  SessionNote get _note => SessionNote(
        date: widget.note.date,
        day: widget.note.day,
        focus: widget.note.focus,
        effort: _effort,
        flags: {..._flags},
        text: _text.text.trim(),
        done: widget.note.done,
        skipped: widget.note.skipped,
      );

  void _edit(VoidCallback change) => setState(() {
        change();
        _reply = null;
      });

  Future<bool> _save(SessionNote note) async {
    try {
      await widget.onSave(note);
      return true;
    } catch (e) {
      debugPrint('Saving the session note failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Your note could not be saved.')));
      }
      return false;
    }
  }

  Future<void> _justSave() async {
    if (await _save(_note) && mounted) Navigator.of(context).pop(false);
  }

  Future<void> _ask() async {
    final note = _note;
    FocusScope.of(context).unfocus();
    setState(() {
      _asking = true;
      _reply = null;
    });
    if (!await _save(note)) {
      if (mounted) setState(() => _asking = false);
      return;
    }
    final reply = await widget.onAskCoach(note);
    if (!mounted) return;
    if (reply.outcome == NoteOutcome.ready) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _asking = false;
      _reply = reply;
    });
  }

  @override
  Widget build(BuildContext context) {
    final empty = _note.isEmpty;
    final blocked = widget.blocked;
    return Padding(
      // Lifts the sheet clear of the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        decoration: const BoxDecoration(
          color: kProgCard,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(top: BorderSide(color: kProgBorder)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Session note', style: progHeading(19)),
                const SizedBox(height: 4),
                Text('How did the whole session go? Your coach uses it to shape your plan.',
                    style: progBody(12.5, color: kProgMuted, height: 1.4)),
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final e in NoteEffort.values)
                    _Chip(
                      label: e.label,
                      selected: _effort == e,
                      onTap: _asking ? null : () => _edit(() => _effort = _effort == e ? null : e),
                    ),
                ]),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final f in NoteFlag.values)
                    _Chip(
                      label: f.label,
                      selected: _flags.contains(f),
                      onTap: _asking
                          ? null
                          : () => _edit(() {
                                if (!_flags.remove(f)) _flags.add(f);
                              }),
                    ),
                ]),
                const SizedBox(height: 14),
                TextField(
                  controller: _text,
                  enabled: !_asking,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: SessionNote.maxText,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => _edit(() {}),
                  style: progBody(13.5, height: 1.4),
                  cursorColor: kProgLime,
                  decoration: InputDecoration(
                    hintText: 'e.g. Deadlift felt heavy, left shoulder bothered me on incline press',
                    hintMaxLines: 2,
                    hintStyle: progBody(13, color: kProgMuted),
                    counterStyle: progBody(10.5, color: kProgMuted),
                    filled: true,
                    fillColor: kProgRaised,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  ),
                ),
                if (_reply case final reply?) ...[const SizedBox(height: 4), _Answer(reply: reply)],
                if (blocked != null) ...[
                  const SizedBox(height: 4),
                  Text(blocked, style: progBody(12, color: kProgAmber, height: 1.4)),
                ],
                const SizedBox(height: 10),
                if (blocked == null)
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      onPressed: empty || _asking ? null : _ask,
                      style: FilledButton.styleFrom(
                        backgroundColor: kProgLime,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: kProgRaised,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: _asking
                          ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: kProgMuted)),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text('Your coach is reading…',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: progBody(14, color: kProgMuted)),
                              ),
                            ])
                          : Text('Update my plan',
                              style: progBody(15,
                                  color: empty ? kProgMuted : Colors.black, weight: FontWeight.w700)),
                    ),
                  ),
                Center(
                  child: TextButton(
                    onPressed: _asking || (empty && widget.note.isEmpty) ? null : _justSave,
                    child: Text('Just save the note',
                        style: progBody(13, color: kProgMuted, weight: FontWeight.w600)),
                  ),
                ),
                Center(
                  child: Text(
                    'The AI coach reads your notes when it updates your plan. Not medical advice.',
                    textAlign: TextAlign.center,
                    style: progBody(10.5, color: kProgMuted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What came back when there is nothing to review.
class _Answer extends StatelessWidget {
  final NoteReply reply;
  const _Answer({required this.reply});

  @override
  Widget build(BuildContext context) {
    final text = switch (reply.outcome) {
      NoteOutcome.noChange => reply.summary ?? 'Your coach would keep the plan as it is.',
      NoteOutcome.unavailable => 'Your coach could not be reached. Your note is saved, so try again.',
      NoteOutcome.locked => 'Plan changes from notes are part of BeFit Pro. Your note is saved.',
      NoteOutcome.ready => '',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kProgRaised, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: progBody(12.5, height: 1.4)),
          if (reply.safety case final safety?) ...[
            const SizedBox(height: 8),
            Text(safety, style: progBody(12.5, color: kProgAmber, height: 1.4)),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  const _Chip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? kProgLime.withValues(alpha: 0.14) : kProgRaised,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: selected ? kProgLime : kProgBorder),
            ),
            child: Text(label,
                style: progBody(12.5,
                    color: selected ? kProgLime : Colors.white, weight: FontWeight.w600)),
          ),
        ),
      );
}
