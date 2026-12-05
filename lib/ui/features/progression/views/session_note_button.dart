import 'package:fitness/ui/features/progression/views/progression_theme.dart';
import 'package:flutter/material.dart';

/// Opens the session note from the workout screen. A dot marks one written.
class SessionNoteButton extends StatelessWidget {
  final bool hasNote;
  final VoidCallback onTap;
  const SessionNoteButton({super.key, required this.hasNote, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: hasNote ? 'Session note, written' : 'Session note',
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: kProgCard,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                  color: hasNote ? kProgLime : Colors.white.withValues(alpha: 0.12), width: 1.5),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3), blurRadius: 20, offset: const Offset(0, 6)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(hasNote ? Icons.check_circle_rounded : Icons.edit_note_rounded,
                    color: hasNote ? kProgLime : Colors.white, size: 22),
                const SizedBox(width: 8),
                Text('Session note', style: progBody(13, weight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      );
}
