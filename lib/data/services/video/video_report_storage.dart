import 'dart:convert';
import 'dart:io';

import 'package:fitness/domain/models/video_report.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A report that has been asked for and is still being made on the server.
class PendingReport {
  final String videoId;
  final String jobId;
  final String exerciseName;
  final DateTime startedAt;
  const PendingReport({
    required this.videoId,
    required this.jobId,
    required this.exerciseName,
    required this.startedAt,
  });

  Map<String, dynamic> toMap() => {
        'videoId': videoId,
        'jobId': jobId,
        'exerciseName': exerciseName,
        'startedAt': startedAt.toUtc().toIso8601String(),
      };

  static PendingReport? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    final started = DateTime.tryParse('${raw['startedAt']}');
    if (raw['videoId'] is! String || raw['jobId'] is! String || started == null) return null;
    return PendingReport(
      videoId: raw['videoId'] as String,
      jobId: raw['jobId'] as String,
      exerciseName: raw['exerciseName'] as String? ?? '',
      startedAt: started,
    );
  }
}

/// A report kept on the phone: the rendered video, a preview and the numbers.
class StoredReport {
  final VideoReport report;
  final File video;
  final File? thumbnail;
  const StoredReport({required this.report, required this.video, this.thumbnail});
}

/// Reports live in `video_reports/<videoId>/` under the documents folder
/// (`report.mp4`, `thumb.jpg`, `report.json`), next to but separate from the
/// user's own clip, so deleting a clip deletes its report and nothing else does.
/// The one thing remembered between launches is the report still being made, so
/// closing the app does not lose it.
class VideoReportStorage extends ChangeNotifier {
  static const folderName = 'video_reports';
  static const _boxName = 'app_settings';
  static const _pendingKey = 'video_report_pending'; // one report, before the queue
  static const _pendingListKey = 'video_report_pending_list';

  final Future<Directory> Function() _documents;

  VideoReportStorage({Future<Directory> Function()? documents})
      : _documents = documents ?? getApplicationDocumentsDirectory;

  Future<Directory> _dir(String videoId) async =>
      Directory(p.join((await _documents()).path, folderName, _safe(videoId)));

  static String _safe(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<File> videoFile(String videoId) async => File(p.join((await _dir(videoId)).path, 'report.mp4'));
  Future<File> thumbnailFile(String videoId) async => File(p.join((await _dir(videoId)).path, 'thumb.jpg'));
  Future<File> _jsonFile(String videoId) async => File(p.join((await _dir(videoId)).path, 'report.json'));

  /// Files are written to a scratch name first, so a report is either whole or absent.
  Future<File> scratch(String videoId, String name) async {
    final dir = await _dir(videoId);
    if (!dir.existsSync()) await dir.create(recursive: true);
    return File(p.join(dir.path, '$name.part'));
  }

  Future<void> commit(String videoId, {required File video, File? thumb, required Map<String, dynamic> json}) async {
    final dir = await _dir(videoId);
    if (!dir.existsSync()) await dir.create(recursive: true);
    await video.rename((await videoFile(videoId)).path);
    if (thumb != null && thumb.existsSync()) await thumb.rename((await thumbnailFile(videoId)).path);
    await (await _jsonFile(videoId)).writeAsString(jsonEncode(json), flush: true);
    notifyListeners();
  }

  Future<StoredReport?> read(String videoId) async {
    try {
      final jsonFile = await _jsonFile(videoId);
      final video = await videoFile(videoId);
      if (!jsonFile.existsSync() || !video.existsSync()) return null;
      final report = VideoReport.tryFromJson(jsonDecode(await jsonFile.readAsString()));
      if (report == null) return null;
      final thumb = await thumbnailFile(videoId);
      return StoredReport(report: report, video: video, thumbnail: thumb.existsSync() ? thumb : null);
    } catch (e) {
      debugPrint('VideoReportStorage: read failed — $e');
      return null;
    }
  }

  Future<bool> has(String videoId) async => (await read(videoId)) != null;

  Future<void> delete(String videoId) async {
    try {
      final dir = await _dir(videoId);
      if (dir.existsSync()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Picked up by [deleteAll] or the next delete.
    }
    notifyListeners();
  }

  Future<void> deleteAll() async {
    final root = Directory(p.join((await _documents()).path, folderName));
    if (root.existsSync()) await root.delete(recursive: true);
    await clearPending();
    notifyListeners();
  }

  // ── Reports in flight ─────────────────────────────────────────────────────
  // Up to [VideoReportRunner.maxAtOnce] at a time, oldest first. Each is saved as
  // soon as the server has it, so it survives the app being closed.

  Future<List<PendingReport>> pendingAll() async {
    try {
      final box = await Hive.openBox(_boxName);
      final out = <PendingReport>[];
      final raw = box.get(_pendingListKey);
      if (raw is List) {
        for (final m in raw) {
          final p = PendingReport.tryFromMap(m);
          if (p != null) out.add(p);
        }
      }
      // Saved by a version that made one report at a time.
      final old = PendingReport.tryFromMap(box.get(_pendingKey));
      if (old != null && !out.any((p) => p.jobId == old.jobId)) out.insert(0, old);
      return out;
    } catch (e) {
      debugPrint('VideoReportStorage: pending read failed — $e');
      return const [];
    }
  }

  /// The oldest report in flight, if any.
  Future<PendingReport?> pending() async {
    final all = await pendingAll();
    return all.isEmpty ? null : all.first;
  }

  Future<PendingReport?> pendingFor(String videoId) async {
    for (final p in await pendingAll()) {
      if (p.videoId == videoId) return p;
    }
    return null;
  }

  /// Remember a report in flight (replacing any earlier one for the same video).
  Future<void> setPending(PendingReport pending) async {
    final all = (await pendingAll()).where((p) => p.videoId != pending.videoId).toList()..add(pending);
    await _writePending(all);
  }

  /// Forget the report in flight for [videoId], or every one when it is null.
  Future<void> clearPending({String? videoId}) async {
    if (videoId == null) {
      await _writePending(const []);
      return;
    }
    await _writePending((await pendingAll()).where((p) => p.videoId != videoId).toList());
  }

  Future<void> _writePending(List<PendingReport> all) async {
    try {
      final box = await Hive.openBox(_boxName);
      await box.put(_pendingListKey, [for (final p in all) p.toMap()]);
      await box.delete(_pendingKey);
      await box.flush();
    } catch (e) {
      debugPrint('VideoReportStorage: pending write failed — $e');
    }
  }
}
