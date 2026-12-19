import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/data/services/analytics/video_analytics.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/data/services/video/video_tools.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum ReportPhase {
  /// Checking the allowance and asking the server for an upload link.
  preparing,

  /// Sending the clip to storage.
  uploading,

  /// The server has it and a worker is starting.
  queued,

  /// Tracking, measuring, scoring, drawing. [ReportJob.step] says which.
  processing,

  /// Bringing the finished report video back to the phone.
  downloading,

  done,
  failed,
  cancelled,
}

/// One report in flight (or just finished). Outlives the screen that started it.
class ReportJob extends ChangeNotifier {
  final String videoId;

  /// As named in the app, for the "your report is ready" alert.
  final String exerciseName;
  final CancelToken _cancel = CancelToken();

  /// A screen is showing this job's progress and will open the result itself, so
  /// the app-wide "ready" alert stays quiet. Set while the progress sheet is open.
  bool watched = false;
  int? _queuePosition;
  DateTime? _readyAt;

  ReportPhase _phase = ReportPhase.preparing;
  String? _jobId;
  String? _step;
  double _progress = 0;
  String _detail = '';
  VideoReportException? _error;
  VideoReport? _report;
  bool _resumed = false;

  // For the failure logs: how many passing problems were ridden out, and the
  // size of what was sent.
  int _retries = 0;
  int? _sentBytes;

  ReportJob(this.videoId, {this.exerciseName = ''});

  /// A job in a given state, for widget tests of the screens that show one.
  @visibleForTesting
  ReportJob.seeded(
    this.videoId, {
    this.exerciseName = '',
    ReportPhase phase = ReportPhase.processing,
    String? step,
    double progress = 0,
    String detail = '',
    bool resumed = false,
    int? queuePosition,
    DateTime? readyAt,
    VideoReport? report,
    VideoReportException? error,
  })  : _phase = phase,
        _step = step,
        _progress = progress,
        _detail = detail,
        _resumed = resumed,
        _queuePosition = queuePosition,
        _readyAt = readyAt,
        _report = report,
        _error = error;

  @visibleForTesting
  void debugSet({ReportPhase? phase, String? step, double? progress, String? detail}) =>
      _update(phase: phase, step: step, progress: progress, detail: detail);

  ReportPhase get phase => _phase;
  String? get jobId => _jobId;

  /// `preparing`, `tracking`, `measuring`, `scoring`, `rendering`, `uploading`.
  String? get step => _step;

  /// 0 to 1 across the whole run on the server.
  double get progress => _progress;

  /// Short text from the worker, e.g. "312 of 720 frames".
  String get detail => _detail;
  VideoReportException? get error => _error;
  VideoReport? get report => _report;

  /// While waiting on the server: 1 = next to start. Null once it is being made.
  int? get queuePosition => _queuePosition;

  /// When the server expects the report to be ready. Null if it cannot tell.
  DateTime? get readyAt => _readyAt;

  void _setQueue(int? position, DateTime? readyAt) {
    if (position == _queuePosition && readyAt == _readyAt) return;
    _queuePosition = position;
    _readyAt = readyAt;
    notifyListeners();
  }

  /// True when this job was picked up again after the app was closed.
  bool get wasResumed => _resumed;

  bool get isRunning => switch (_phase) {
        ReportPhase.done || ReportPhase.failed || ReportPhase.cancelled => false,
        _ => true,
      };

  bool get isCancelled => _cancel.isCancelled;

  void _update({ReportPhase? phase, String? step, double? progress, String? detail}) {
    var changed = false;
    if (phase != null && phase != _phase) {
      _phase = phase;
      changed = true;
    }
    if (step != null && step != _step) {
      _step = step;
      changed = true;
    }
    if (progress != null && progress != _progress) {
      _progress = progress;
      changed = true;
    }
    if (detail != null && detail != _detail) {
      _detail = detail;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}

/// Makes video reports: sends a clip, follows the server's progress, brings the
/// finished report home and tells the server to forget it.
///
/// Up to [maxAtOnce] at a time: the server queues them and makes them in turn.
/// Each job id is saved as soon as it exists, so a report survives the app being
/// closed: [resume] picks them up on the next launch. Every report that finishes
/// (ready, or failed for good) is announced on [finished], which the app-wide
/// alert listens to, so the user can carry on with something else meanwhile.
class VideoReportRunner extends ChangeNotifier {
  /// The server's limit per account (VIDEO_REPORT_MAX_QUEUED).
  static const maxAtOnce = 3;

  final ExerciseVideoStorage videos;
  final VideoReportStorage storage;
  final VideoReportService service;
  final VideoReportUsage usage;

  /// Makes the small copy that is uploaded. Null sends the saved clip as it is.
  final VideoTools? tools;
  final Future<Directory> Function() _temp;
  final DateTime Function() _now;
  final Duration pollEvery;

  /// A request that fails on a passing problem (signal lost, app sent to the
  /// background, the server or tunnel answering 5xx) is tried this many times in
  /// all, [retryDelay] apart (growing), before the report fails.
  final int networkTries;
  final Duration retryDelay;

  /// Resolves once the app is in front. Retries wait for it: iOS cuts network
  /// and video encoding off while the app is in the background.
  final Future<void> Function() _foreground;

  /// How long to keep waiting before giving up. The server times a silent
  /// worker out on its own; this only covers a server that stopped answering.
  final Duration giveUpAfter;

  final Map<String, ReportJob> _jobs = {};
  final StreamController<ReportJob> _finished = StreamController<ReportJob>.broadcast();

  /// Each report as it finishes: [ReportJob.phase] is done or failed.
  Stream<ReportJob> get finished => _finished.stream;

  int? used;
  int get cap => VideoReportUsage.monthlyCap;

  VideoReportRunner({
    required this.videos,
    required this.storage,
    required this.service,
    VideoReportUsage? usage,
    DateTime Function()? now,
    this.tools,
    Future<Directory> Function()? tempDirectory,
    this.pollEvery = const Duration(seconds: 3),
    this.giveUpAfter = const Duration(minutes: 25),
    this.networkTries = 3,
    this.retryDelay = const Duration(seconds: 2),
    Future<void> Function()? waitForeground,
  })  : usage = usage ?? VideoReportUsage(now: now),
        _foreground = waitForeground ?? _appInFront,
        _temp = tempDirectory ?? getTemporaryDirectory,
        _now = now ?? DateTime.now;

  /// The longest part of a clip that is sent (the server's VIDEO_REPORT_MAX_SECONDS).
  static const maxUpload = Duration(seconds: 120);

  ReportJob? jobFor(String videoId) => _jobs[videoId];

  static Future<void> _appInFront() async {
    final WidgetsBinding binding;
    try {
      binding = WidgetsBinding.instance;
    } catch (_) {
      return; // no Flutter binding (plain unit tests)
    }
    final state = binding.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return;
    final back = Completer<void>();
    final listener = AppLifecycleListener(
      binding: binding,
      onResume: () => back.isCompleted ? null : back.complete(),
    );
    try {
      await back.future;
    } finally {
      listener.dispose();
    }
  }

  /// [call], tried again on a passing problem. Every retry is logged, so the
  /// failures that were ridden out show up as well as those that were not.
  Future<T> _retrying<T>(ReportJob job, String stage, Future<T> Function() call) async {
    for (var attempt = 1;; attempt++) {
      try {
        return await call();
      } on VideoReportException catch (e) {
        if (!e.isTransient || attempt >= networkTries || job.isCancelled) rethrow;
        job._retries++;
        VideoAnalytics.reportRetried(stage: stage, error: e, attempt: attempt);
        debugPrint('VideoReportRunner: $stage failed (${e.reason}, ${e.cause}), trying again');
        await _foreground();
        await Future<void>.delayed(retryDelay * attempt);
        _check(job);
      }
    }
  }

  ReportJob? get running {
    for (final j in _jobs.values) {
      if (j.isRunning) return j;
    }
    return null;
  }

  /// Every report on its way, oldest first.
  List<ReportJob> get runningJobs => [for (final j in _jobs.values) if (j.isRunning) j];

  bool get busy => running != null;

  /// Room for another report: fewer than [maxAtOnce] on the way.
  bool get canStart => runningJobs.length < maxAtOnce;

  ReportJob start(ExerciseVideo video) {
    final existing = _jobs[video.id];
    if (existing != null && existing.isRunning) return existing;
    final job = ReportJob(video.id, exerciseName: video.exerciseName);
    _jobs[video.id] = job;
    notifyListeners();
    _run(job, video);
    return job;
  }

  /// Pick up the reports that were in flight when the app closed, or that lost
  /// their connection while it was in the background. Safe to call on every
  /// launch and every return to the app: does nothing when there are none, and
  /// leaves reports that are still running alone. Returns the oldest.
  Future<ReportJob?> resume({String how = 'launch'}) async {
    ReportJob? first;
    var picked = 0;
    for (final pending in await storage.pendingAll()) {
      final already = _jobs[pending.videoId];
      if (already != null && already.isRunning) {
        first ??= already;
        continue;
      }
      final video = await videos.byId(pending.videoId);
      if (video == null) {
        // The clip was deleted while its report was being made.
        await service.delete(pending.jobId);
        await storage.clearPending(videoId: pending.videoId);
        continue;
      }
      if (_now().difference(pending.startedAt) > const Duration(hours: 2)) {
        await service.delete(pending.jobId);
        await storage.clearPending(videoId: pending.videoId);
        continue;
      }
      final job = ReportJob(pending.videoId, exerciseName: video.exerciseName)
        .._jobId = pending.jobId
        .._resumed = true
        .._phase = ReportPhase.processing;
      _jobs[pending.videoId] = job;
      first ??= job;
      picked++;
      notifyListeners();
      unawaited(_follow(job, video, started: pending.startedAt));
    }
    if (picked > 0) VideoAnalytics.reportResumed(how: how, count: picked);
    return first;
  }

  void cancel(String videoId) {
    final job = _jobs[videoId];
    if (job == null || !job.isRunning) return;
    job._cancel.cancel();
  }

  void dismiss(String videoId) {
    final job = _jobs[videoId];
    if (job != null && !job.isRunning) {
      _jobs.remove(videoId);
      notifyListeners();
    }
  }

  Future<void> _run(ReportJob job, ExerciseVideo video) async {
    final started = _now();
    try {
      final already = await usage.usedThisMonth();
      used = already;
      // Reports still on the way will count when they finish.
      final onTheWay = runningJobs.where((j) => j != job).length;
      if (already + onTheWay >= VideoReportUsage.monthlyCap) {
        throw VideoReportException(
          VideoReportFailure.monthlyCap,
          'All ${VideoReportUsage.monthlyCap} video reports used this month.',
          used: already,
          cap: VideoReportUsage.monthlyCap,
        );
      }
      // The same clip already has a report on its way (the connection dropped
      // earlier): rejoin it instead of starting, and paying for, another.
      final earlier = await storage.pendingFor(video.id);
      if (earlier != null) {
        job
          .._jobId = earlier.jobId
          .._update(phase: ReportPhase.processing);
        await _follow(job, video, started: earlier.startedAt);
        return;
      }

      final file = await videos.videoFile(video);
      if (!file.existsSync()) {
        throw const VideoReportException(VideoReportFailure.other, 'The video file is missing.');
      }

      // A saved clip can be 50+ MB a minute; the server takes 100 MB. Send a small copy.
      final upload = await _prepare(job, video, file);
      final ReportUploadTarget target;
      try {
        final size = await upload.file.length();
        job._sentBytes = size;
        target = await _retrying(
          job,
          'create',
          () => service.createJob(
            exerciseName: video.exerciseName,
            sizeBytes: size,
            duration: upload.duration,
            cancel: job._cancel,
          ),
        );
        job._jobId = target.jobId;
        VideoAnalytics.reportStarted(sizeBytes: size, duration: upload.duration);
        _check(job);

        job._update(phase: ReportPhase.uploading, progress: 0, detail: '');
        // Sending again overwrites what a broken attempt left.
        await _retrying(job, 'upload', () => service.uploadClip(target, upload.file));
        _check(job);
      } finally {
        if (upload.copy) await _deleteQuietly(upload.file);
      }

      job._update(phase: ReportPhase.queued);
      // Starting twice is harmless on the server.
      final first = await _retrying(job, 'start', () => service.start(target.jobId));
      // Only now is there a report to come back for, so only now is it remembered.
      await storage.setPending(PendingReport(
        videoId: video.id,
        jobId: target.jobId,
        exerciseName: video.exerciseName,
        startedAt: started,
      ));
      _queueFrom(job, first);
      job._update(
        phase: first.status == 'processing' ? ReportPhase.processing : ReportPhase.queued,
        step: first.step,
        progress: first.progress,
      );
      await _follow(job, video, started: started);
    } on VideoReportException catch (e) {
      await _fail(job, e, started: started);
    } catch (e) {
      await _fail(job, VideoReportException(VideoReportFailure.other, '$e', cause: 'app:${e.runtimeType}'),
          started: started);
    } finally {
      notifyListeners();
    }
  }

  /// Poll until the report is ready or failed, then finish the job.
  Future<void> _follow(ReportJob job, ExerciseVideo video, {required DateTime started}) async {
    final id = job._jobId!;
    try {
      var misses = 0;
      while (true) {
        _check(job);
        if (_now().difference(started) > giveUpAfter) {
          throw const VideoReportException(
              VideoReportFailure.workerTimedOut, 'The report took too long and was stopped.');
        }
        ReportJobStatus s;
        try {
          s = await service.status(id, cancel: job._cancel);
          misses = 0;
        } on VideoReportException catch (e) {
          // A dropped connection while waiting is normal on a phone: keep going,
          // unless it keeps happening or the job is simply gone.
          if (e.failure == VideoReportFailure.cancelled ||
              e.failure == VideoReportFailure.signedOut ||
              e.failure == VideoReportFailure.notPro) {
            rethrow;
          }
          if (e.failure == VideoReportFailure.unavailable) {
            throw const VideoReportException(VideoReportFailure.other, 'The report was lost. Please try again.');
          }
          if (++misses >= 20) rethrow;
          await Future<void>.delayed(pollEvery);
          continue;
        }

        if (s.isFailed) throw s.error ?? const VideoReportException(VideoReportFailure.other, 'The report failed.');
        if (s.isReady) {
          await _finish(job, video, s, started);
          return;
        }
        _queueFrom(job, s);
        job._update(
          phase: s.status == 'processing' ? ReportPhase.processing : ReportPhase.queued,
          step: s.step,
          progress: s.progress,
          detail: s.detail,
        );
        await Future<void>.delayed(pollEvery);
      }
    } on VideoReportException catch (e) {
      await _fail(job, e, started: started);
    } catch (e) {
      await _fail(job, VideoReportException(VideoReportFailure.other, '$e', cause: 'app:${e.runtimeType}'),
          started: started);
    } finally {
      notifyListeners();
    }
  }

  Future<void> _finish(ReportJob job, ExerciseVideo video, ReportJobStatus s, DateTime started) async {
    final json = s.reportJson;
    final report = VideoReport.tryFromJson(json);
    if (json == null || report == null || s.videoUrl == null) {
      throw const VideoReportException(VideoReportFailure.other, 'The report came back incomplete.');
    }
    job._update(phase: ReportPhase.downloading, progress: 1);

    final videoPart = await storage.scratch(video.id, 'report');
    File? thumbPart;
    await _retrying(job, 'download', () => service.downloadTo(s.videoUrl!, videoPart, cancel: job._cancel));
    if (s.thumbUrl != null) {
      thumbPart = await storage.scratch(video.id, 'thumb');
      try {
        await _retrying(job, 'download', () => service.downloadTo(s.thumbUrl!, thumbPart!, cancel: job._cancel));
      } on VideoReportException catch (e) {
        if (e.failure == VideoReportFailure.cancelled) rethrow;
        thumbPart = null; // the preview is a nicety; the report is what counts
      }
    }
    _check(job);

    // Nothing is counted or kept until the whole report is on the phone.
    if (await videos.byId(video.id) == null) {
      // The clip was deleted while this ran: keep nothing.
      await storage.delete(video.id);
      job._update(phase: ReportPhase.cancelled);
      await _forget(job);
      return;
    }
    await storage.commit(video.id, video: videoPart, thumb: thumbPart, json: json);
    used = await usage.record();
    job
      .._report = report
      .._setQueue(null, null)
      .._update(phase: ReportPhase.done, progress: 1);
    VideoAnalytics.reportCompleted(report, took: _now().difference(started));
    await _forget(job);
    _finished.add(job);
  }

  /// The server no longer needs this job, and neither does the next launch.
  Future<void> _forget(ReportJob job) async {
    final id = job._jobId;
    await storage.clearPending(videoId: job.videoId);
    if (id != null) await service.delete(id);
  }

  /// The file to send: a small copy made on the phone, or the saved clip itself
  /// when that cannot be done here (no native tools), with the length it covers.
  Future<({File file, Duration duration, bool copy})> _prepare(
      ReportJob job, ExerciseVideo video, File original) async {
    final asItIs = (file: original, duration: video.duration, copy: false);
    final t = tools;
    if (t == null) return asItIs;

    job._update(phase: ReportPhase.preparing, progress: 0, detail: 'Making your clip smaller to send');
    final out = File(p.join((await _temp()).path, 'befit_report_${video.id}_${_now().microsecondsSinceEpoch}.mp4'));
    // iOS stops the video encoder when the app goes to the background, so a
    // shrink cut off that way is run again once the app is back in front, rather
    // than sending the full-size clip (which the server may turn down as too big).
    for (var attempt = 1;; attempt++) {
      try {
        await t.compressForUpload(
          original.path,
          out.path,
          maxMs: maxUpload.inMilliseconds,
          onProgress: (v) => job._update(progress: v),
          cancelled: job._cancel.whenCancel.then((_) {}),
        );
        break;
      } on VideoExportCancelled {
        await _deleteQuietly(out);
        throw const VideoReportException(VideoReportFailure.cancelled, 'Cancelled');
      } on VideoToolsUnavailable {
        await _deleteQuietly(out);
        return asItIs;
      } on VideoToolsException catch (e) {
        await _deleteQuietly(out);
        if (attempt < 2 && !job.isCancelled) {
          job._retries++;
          VideoAnalytics.reportRetried(
              stage: 'compress', error: VideoReportException(VideoReportFailure.other, '', cause: e.code), attempt: attempt);
          await _foreground();
          _check(job);
          job._update(progress: 0);
          continue;
        }
        // This file will not re-encode here: send it as it is, and the server
        // says if it is too big.
        debugPrint('VideoReportRunner: could not compress (${e.code}), sending the clip as it is');
        VideoAnalytics.reportCompressSkipped(e.code);
        return asItIs;
      }
    }
    _check(job);
    final small = out.existsSync() ? await out.length() : 0;
    if (small == 0 || (small >= await original.length() && video.duration <= maxUpload)) {
      // Nothing gained: the saved clip was already small.
      await _deleteQuietly(out);
      return asItIs;
    }
    return (file: out, duration: video.duration > maxUpload ? maxUpload : video.duration, copy: true);
  }

  Future<void> _deleteQuietly(File f) async {
    try {
      if (f.existsSync()) await f.delete();
    } on FileSystemException {
      // The OS clears the temp folder anyway.
    }
  }

  void _check(ReportJob job) {
    if (job.isCancelled) {
      throw const VideoReportException(VideoReportFailure.cancelled, 'Cancelled');
    }
  }

  Future<void> _fail(ReportJob job, VideoReportException e, {DateTime? started}) async {
    final stage = job._phase; // where it was when it failed
    job._error = e;
    final cancelled = e.failure == VideoReportFailure.cancelled;
    // A failed or cancelled report costs nothing and leaves nothing behind.
    // (A connection problem leaves the job pending so [resume] can still finish it.)
    final keepPending = e.failure == VideoReportFailure.offline ||
        e.failure == VideoReportFailure.timeout ||
        e.failure == VideoReportFailure.signedOut;
    job._update(phase: cancelled ? ReportPhase.cancelled : ReportPhase.failed);
    if (!cancelled) {
      VideoAnalytics.reportFailed(
        e,
        stage: stage.name,
        serverStep: job._step,
        retries: job._retries,
        sentBytes: job._sentBytes,
        took: started == null ? null : _now().difference(started),
        willResume: keepPending && job._jobId != null,
        resumed: job._resumed,
      );
    }
    if (!keepPending || cancelled) await _forget(job);
    // Tell the user, wherever they are, unless it was them who stopped it or it
    // will carry on by itself once the connection is back.
    if (!cancelled && !keepPending) _finished.add(job);
  }

  void _queueFrom(ReportJob job, ReportJobStatus s) {
    final eta = s.etaSeconds;
    job._setQueue(s.queuePosition, eta == null ? null : _now().add(Duration(seconds: eta)));
  }

  @override
  void dispose() {
    _finished.close();
    super.dispose();
  }
}
