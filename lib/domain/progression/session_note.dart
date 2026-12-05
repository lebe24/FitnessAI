/// How the whole session felt.
enum NoteEffort {
  tooEasy('too_easy', 'Too easy'),
  justRight('just_right', 'Just right'),
  tooHard('too_hard', 'Too hard');

  final String api;
  final String label;
  const NoteEffort(this.api, this.label);
}

/// What else happened.
enum NoteFlag {
  pain('pain', 'Pain or discomfort'),
  lowEnergy('low_energy', 'Low energy'),
  shortOnTime('short_on_time', 'Ran out of time'),
  enjoyed('enjoyed', 'Enjoyed it');

  final String api;
  final String label;
  const NoteFlag(this.api, this.label);
}

/// What the user said about one day's session as a whole.
class SessionNote {
  /// The longest text the coach takes.
  static const maxText = 600;

  final DateTime date;
  final String day;
  final String focus;
  final NoteEffort? effort;
  final Set<NoteFlag> flags;
  final String text;

  /// Exercises finished and not finished when the note was written.
  final List<String> done;
  final List<String> skipped;

  const SessionNote({
    required this.date,
    required this.day,
    this.focus = '',
    this.effort,
    this.flags = const {},
    this.text = '',
    this.done = const [],
    this.skipped = const [],
  });

  bool get isEmpty => effort == null && flags.isEmpty && text.trim().isEmpty;

  static String _date(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  /// One note per date and plan day.
  String get key => '${_date(date)}|${day.toLowerCase()}';

  /// The shape kept on the phone and sent to the coach.
  Map<String, dynamic> toJson() => {
        'date': _date(date),
        'day': day,
        'focus': focus,
        'effort': effort?.api,
        'flags': [for (final f in flags) f.api],
        'text': text.trim(),
        'done': done,
        'skipped': skipped,
      };

  static SessionNote? fromJson(Map<String, dynamic> j) {
    final date = DateTime.tryParse(j['date'] as String? ?? '');
    if (date == null) return null;
    List<String> strings(Object? v) => [for (final s in v is List ? v : const []) '$s'];
    final flags = strings(j['flags']).toSet();
    return SessionNote(
      date: date,
      day: j['day'] as String? ?? '',
      focus: j['focus'] as String? ?? '',
      effort: NoteEffort.values.where((e) => e.api == j['effort']).firstOrNull,
      flags: {for (final f in NoteFlag.values) if (flags.contains(f.api)) f},
      text: j['text'] as String? ?? '',
      done: strings(j['done']),
      skipped: strings(j['skipped']),
    );
  }

  /// One line, for the coach's review of a weekly update.
  String get summary => [
        '${_date(date)} $day${focus.isEmpty ? '' : ' ($focus)'}',
        if (effort != null) 'felt ${effort!.label.toLowerCase()}',
        for (final f in flags) f.label.toLowerCase(),
        if (text.trim().isNotEmpty) '"${text.trim()}"',
      ].join('; ');
}
