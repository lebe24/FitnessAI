import 'package:dio/dio.dart';
import 'package:fitness/domain/body/body_models.dart';
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/domain/progression/note_update.dart';
import 'package:fitness/domain/progression/session_note.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Asks the coach what a session note should change in the plan.
abstract class PlanAdapter {
  /// Never throws: a failure comes back as not reached.
  Future<PlanAdaptation> adapt({
    required WorkoutPlanData plan,
    required SessionNote note,
    List<SessionNote> earlier = const [],
    GoalType? goalType,
  });
}

class DioPlanAdapter implements PlanAdapter {
  late final Dio _dio;

  DioPlanAdapter({Dio? dio}) {
    _dio = dio ?? _build();
  }

  static Dio _build() {
    final dio = Dio(BaseOptions(
      baseUrl: Constant.backendUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 35),
    ));
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) {
          options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        }
        options.headers['Content-Type'] = 'application/json';
        handler.next(options);
      },
    ));
    return dio;
  }

  static String _cut(String s, int n) => s.length <= n ? s : s.substring(0, n);

  static Map<String, dynamic> _note(SessionNote n) {
    final j = n.toJson();
    List<String> names(List<String> v) => [for (final s in v.take(25)) _cut(s, 80)];
    return {
      ...j,
      'day': _cut(n.day, 20),
      'focus': _cut(n.focus, 60),
      'text': _cut(j['text'] as String, SessionNote.maxText),
      'done': names(n.done),
      'skipped': names(n.skipped),
    };
  }

  /// The request, cut to what the server accepts.
  static Map<String, dynamic> request({
    required WorkoutPlanData plan,
    required SessionNote note,
    List<SessionNote> earlier = const [],
    GoalType? goalType,
  }) =>
      {
        'goal': _cut(plan.goal, 80),
        if (goalType != null) 'goal_type': goalType.api,
        'equipment': [for (final e in plan.equipment.take(30)) _cut(e, 80)],
        'days': [
          // The server answers by position, so days and exercises go in order.
          for (final d in plan.weeklySplit.days.take(7))
            {
              'day': _cut(d.day, 20),
              'focus': _cut(d.focus, 60),
              'exercises': [
                for (final e in d.exercises.take(25))
                  {
                    'name': _cut(e.name, 80),
                    'sets': e.sets.clamp(0, 20),
                    'reps': _cut(e.reps, 30),
                    if (e.targetKg != null) 'target_kg': e.targetKg,
                  }
              ],
            }
        ],
        'note': _note(note),
        'recent_notes': [for (final n in earlier.take(5)) _note(n)],
      };

  static PlanAdaptation parse(Map<String, dynamic> data) {
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final edits = <PlanEdit>[];
    for (final raw in data['changes'] as List? ?? const []) {
      final m = Map<String, dynamic>.from(raw as Map);
      final kind = EditKind.values.where((k) => k.name == m['kind']).firstOrNull;
      final day = m['day'], sets = m['sets'], name = m['name'];
      if (kind == null || day is! int || sets is! int || name is! String) continue;
      edits.add(PlanEdit(
        kind: kind,
        day: day,
        exercise: m['exercise'] as int?,
        name: name,
        sets: sets,
        reps: m['reps'] as String? ?? '',
        targetKg: (m['target_kg'] as num?)?.toDouble(),
        reason: text(m['reason']) ?? 'Changed for how your session went.',
      ));
    }
    return PlanAdaptation(
      edits: edits,
      summary: text(data['summary']),
      safety: text(data['safety']),
      reached: data['adapted'] != false,
    );
  }

  @override
  Future<PlanAdaptation> adapt({
    required WorkoutPlanData plan,
    required SessionNote note,
    List<SessionNote> earlier = const [],
    GoalType? goalType,
  }) async {
    try {
      final r = await _dio.post('/api/v1/coach/adapt',
          data: request(plan: plan, note: note, earlier: earlier, goalType: goalType));
      return parse(Map<String, dynamic>.from(r.data as Map));
    } on DioException catch (e) {
      debugPrint('PlanAdapt: failed — ${e.response?.statusCode ?? e.type}');
      return PlanAdaptation(reached: false, allowed: e.response?.statusCode != 403);
    } catch (e) {
      debugPrint('PlanAdapt: failed — $e');
      return const PlanAdaptation(reached: false);
    }
  }
}
