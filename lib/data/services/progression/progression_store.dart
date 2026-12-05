import 'dart:convert';

import 'package:fitness/data/models/home/workout_plan_model.dart';
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/domain/progression/progression_proposal.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Where smart-update settings and the applied-update log are kept.
abstract class ProgressionStore {
  Future<ProgressionSettings> loadSettings();
  Future<void> saveSettings(ProgressionSettings settings);

  /// When the plan's history was last looked at and acted on, by applying or
  /// by choosing "not this time".
  Future<DateTime?> lastChecked(String planId);
  Future<void> markChecked(String planId, DateTime at);

  /// Updates applied to [planId], newest first.
  Future<List<AppliedUpdate>> updates(String planId);
  Future<void> saveUpdates(String planId, List<AppliedUpdate> updates);

  /// The update built from a session note and not yet decided on. It cannot be
  /// worked out again, so it is kept.
  Future<PendingNoteUpdate?> pendingNote(String planId);
  Future<void> savePendingNote(String planId, PendingNoteUpdate? pending);
}

class PendingNoteUpdate {
  final ProgressionProposal proposal;

  /// The week it was built against. A changed plan makes it stale.
  final String split;

  const PendingNoteUpdate({required this.proposal, required this.split});

  static String fingerprint(WeeklySplit split) =>
      jsonEncode(WeeklySplitModel.fromSplit(split).toJson());

  Map<String, dynamic> toJson() => {
        'split': split,
        'planName': proposal.planName,
        'goal': proposal.goal,
        'from': proposal.fromVersion,
        'summary': proposal.coachNote,
        'safety': proposal.safetyNote,
        'changes': [
          for (final c in proposal.changes)
            {
              'day': c.day,
              'focus': c.dayFocus,
              'exercise': c.exercise,
              'kind': c.kind.name,
              'before': c.before,
              'after': c.after,
              'badge': c.badge,
              'reason': c.reason,
              'd': c.dayIndex,
              'e': c.exerciseIndex,
              if (c.previousKg != null) 'previousKg': c.previousKg,
              if (c.updated case final u?)
                'updated': {
                  'name': u.name,
                  'sets': u.sets,
                  'reps': u.reps,
                  if (u.notes != null) 'notes': u.notes,
                  if (u.targetKg != null) 'kg': u.targetKg,
                },
            }
        ],
      };

  static PendingNoteUpdate fromJson(Map<String, dynamic> j) {
    final from = j['from'] as int;
    return PendingNoteUpdate(
      split: j['split'] as String,
      proposal: ProgressionProposal(
        planName: j['planName'] as String,
        goal: j['goal'] as String,
        fromVersion: from,
        toVersion: from + 1,
        weeks: 0,
        sessionsAnalysed: 0,
        adherence: 0,
        newPersonalBests: 0,
        isDeload: false,
        fromNote: true,
        coachNote: j['summary'] as String?,
        safetyNote: j['safety'] as String?,
        changes: [
          for (final raw in j['changes'] as List)
            _change(Map<String, dynamic>.from(raw as Map)),
        ],
      ),
    );
  }

  static PlannedChange _change(Map<String, dynamic> c) {
    final u = c['updated'] == null ? null : Map<String, dynamic>.from(c['updated'] as Map);
    return PlannedChange(
      day: c['day'] as String,
      dayFocus: c['focus'] as String,
      exercise: c['exercise'] as String,
      kind: ChangeKind.values.byName(c['kind'] as String),
      before: c['before'] as String,
      after: c['after'] as String,
      badge: c['badge'] as String,
      reason: c['reason'] as String,
      dayIndex: c['d'] as int,
      exerciseIndex: c['e'] as int,
      previousKg: (c['previousKg'] as num?)?.toDouble(),
      updated: u == null
          ? null
          : Exercise(
              name: u['name'] as String,
              sets: u['sets'] as int,
              reps: u['reps'] as String,
              notes: u['notes'] as String?,
              targetKg: (u['kg'] as num?)?.toDouble(),
            ),
    );
  }
}

/// Hive-backed store. Everything is small JSON, so one box is enough.
class HiveProgressionStore implements ProgressionStore {
  static const _boxName = 'progression';

  Future<Box> _box() => Hive.openBox(_boxName);

  @override
  Future<ProgressionSettings> loadSettings() async {
    try {
      final raw = (await _box()).get('settings');
      if (raw is! String) return const ProgressionSettings();
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return ProgressionSettings(
        enabled: j['enabled'] as bool? ?? true,
        mode: _byName(ApplyMode.values, j['mode'], ApplyMode.review),
        cadence: _byName(ProgressionCadence.values, j['cadence'], ProgressionCadence.weekly),
        pace: _byName(ProgressionPace.values, j['pace'], ProgressionPace.balanced),
        deloads: j['deloads'] as bool? ?? true,
      );
    } catch (e) {
      debugPrint('ProgressionStore: settings unreadable — $e');
      return const ProgressionSettings();
    }
  }

  @override
  Future<void> saveSettings(ProgressionSettings s) async {
    final box = await _box();
    await box.put(
      'settings',
      jsonEncode({
        'enabled': s.enabled,
        'mode': s.mode.name,
        'cadence': s.cadence.name,
        'pace': s.pace.name,
        'deloads': s.deloads,
      }),
    );
    await box.flush();
  }

  @override
  Future<DateTime?> lastChecked(String planId) async {
    final v = (await _box()).get('checked_$planId');
    return v is String ? DateTime.tryParse(v) : null;
  }

  @override
  Future<void> markChecked(String planId, DateTime at) async {
    final box = await _box();
    await box.put('checked_$planId', at.toIso8601String());
    await box.flush();
  }

  @override
  Future<List<AppliedUpdate>> updates(String planId) async {
    try {
      final raw = (await _box()).get('updates_$planId');
      if (raw is! String) return [];
      return [
        for (final j in jsonDecode(raw) as List) _fromJson(Map<String, dynamic>.from(j as Map))
      ];
    } catch (e) {
      debugPrint('ProgressionStore: update log unreadable — $e');
      return [];
    }
  }

  @override
  Future<void> saveUpdates(String planId, List<AppliedUpdate> updates) async {
    final box = await _box();
    await box.put('updates_$planId', jsonEncode([for (final u in updates) _toJson(u)]));
    await box.flush();
  }

  @override
  Future<PendingNoteUpdate?> pendingNote(String planId) async {
    try {
      final raw = (await _box()).get('note_$planId');
      if (raw is! String) return null;
      return PendingNoteUpdate.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('ProgressionStore: waiting note update unreadable — $e');
      return null;
    }
  }

  @override
  Future<void> savePendingNote(String planId, PendingNoteUpdate? pending) async {
    final box = await _box();
    if (pending == null) {
      await box.delete('note_$planId');
    } else {
      await box.put('note_$planId', jsonEncode(pending.toJson()));
    }
    await box.flush();
  }

  static Map<String, dynamic> _toJson(AppliedUpdate u) => {
        'version': u.version,
        'date': u.date.toIso8601String(),
        'changeCount': u.changeCount,
        'highlights': u.highlights,
        'auto': u.wasAutomatic,
        'deload': u.isDeload,
        'note': u.fromNote,
        if (u.previous != null) 'previous': WeeklySplitModel.fromSplit(u.previous!).toJson(),
      };

  static AppliedUpdate _fromJson(Map<String, dynamic> j) => AppliedUpdate(
        version: j['version'] as int,
        date: DateTime.parse(j['date'] as String),
        changeCount: j['changeCount'] as int,
        highlights: [for (final h in (j['highlights'] as List? ?? const [])) h.toString()],
        wasAutomatic: j['auto'] as bool? ?? false,
        isDeload: j['deload'] as bool? ?? false,
        fromNote: j['note'] as bool? ?? false,
        previous: j['previous'] is Map
            ? WeeklySplitModel.fromJson(Map<String, dynamic>.from(j['previous'] as Map))
            : null,
      );

  static T _byName<T extends Enum>(List<T> values, Object? name, T fallback) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return fallback;
  }
}
