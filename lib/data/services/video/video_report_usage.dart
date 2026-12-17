import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// How many video reports this device has had this month.
///
/// Kept on the device like [FormAnalysisUsage]: nothing about a report is stored
/// in a database, so the allowance is a guide (it resets on reinstall), and the
/// server still limits how fast one user can start jobs.
class VideoReportUsage {
  /// Reports per calendar month. Each one is minutes of server time.
  static const monthlyCap = 10;

  static const _boxName = 'app_settings';
  static const _key = 'video_report_runs';

  final DateTime Function() _now;

  VideoReportUsage({DateTime Function()? now}) : _now = now ?? DateTime.now;

  Future<int> usedThisMonth() async {
    final month = _monthKey(_now());
    return (await _read()).where((t) => _monthKey(t) == month).length;
  }

  Future<int> remaining() async => (monthlyCap - await usedThisMonth()).clamp(0, monthlyCap);

  /// Count one finished report. A failed one is never recorded.
  Future<int> record() async {
    final now = _now();
    final month = _monthKey(now);
    final kept = (await _read()).where((t) => _monthKey(t) == month).toList()..add(now);
    try {
      final box = await Hive.openBox(_boxName);
      await box.put(_key, [for (final t in kept) t.toUtc().toIso8601String()]);
      await box.flush();
    } catch (e) {
      debugPrint('VideoReportUsage: write failed — $e');
    }
    return kept.length;
  }

  Future<List<DateTime>> _read() async {
    try {
      final box = await Hive.openBox(_boxName);
      final raw = box.get(_key);
      if (raw is! List) return const [];
      return [
        for (final v in raw)
          if (v is String && DateTime.tryParse(v) != null) DateTime.parse(v).toUtc(),
      ];
    } catch (e) {
      debugPrint('VideoReportUsage: read failed — $e');
      return const [];
    }
  }

  static String _monthKey(DateTime t) {
    final u = t.toUtc();
    return '${u.year}-${u.month}';
  }
}
