import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_service.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/data/services/video/video_tools.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;

import '../../fakes/recording_analytics.dart';
import '../../support/synthetic_clip.dart';

Map<String, dynamic> _reportJson() =>
    jsonDecode(File('test/fixtures/video_report_incline_press.json').readAsStringSync()) as Map<String, dynamic>;

/// A backend that answers from a script. Each poll takes the next item: a
/// [ReportJobStatus] is returned, an exception is thrown.
class _FakeService extends VideoReportService {
  _FakeService() : super(dio: Dio(), download: Dio(), uploader: (_, __) async {});

  final polls = <Object>[];
  final calls = <String>[];
  int? createdSize;
  Duration? createdDuration;
  int? uploadedBytes;
  String? uploadedPath;
  Object? createError;
  Completer<void>? pollGate;

  /// Thrown by the next calls, one per call, before they succeed.
  final uploadErrors = <Object>[];
  final startErrors = <Object>[];
  final downloadErrors = <Object>[];

  /// The gate only holds polls after this many have been answered.
  int gateAfter = 0;
  int _answered = 0;

  @override
  Future<ReportUploadTarget> createJob({
    required String exerciseName,
    required int sizeBytes,
    required Duration duration,
    String contentType = 'video/mp4',
    CancelToken? cancel,
  }) async {
    calls.add('create');
    createdSize = sizeBytes;
    createdDuration = duration;
    if (createError != null) throw createError!;
    return const ReportUploadTarget(
        jobId: 'job-1', bucket: 'b', path: 'u/job-1/input.mp4', token: 't', maxBytes: 1 << 20, contentType: 'video/mp4');
  }

  @override
  Future<void> uploadClip(ReportUploadTarget target, File file) async {
    calls.add('upload');
    if (uploadErrors.isNotEmpty) throw uploadErrors.removeAt(0);
    uploadedBytes = file.lengthSync();
    uploadedPath = file.path;
  }

  @override
  Future<ReportJobStatus> start(String jobId) async {
    calls.add('start');
    if (startErrors.isNotEmpty) throw startErrors.removeAt(0);
    return const ReportJobStatus(jobId: 'job-1', status: 'queued');
  }

  @override
  Future<ReportJobStatus> status(String jobId, {CancelToken? cancel}) async {
    calls.add('status');
    if (pollGate != null && _answered++ >= gateAfter) {
      await pollGate!.future;
      if (cancel?.isCancelled ?? false) throw const VideoReportException(VideoReportFailure.cancelled, 'Cancelled');
    }
    final next = polls.isEmpty ? const ReportJobStatus(jobId: 'job-1', status: 'processing') : polls.removeAt(0);
    if (next is ReportJobStatus) return next;
    throw next;
  }

  @override
  Future<void> delete(String jobId) async => calls.add('delete:$jobId');

  @override
  Future<void> downloadTo(String url, File dest, {CancelToken? cancel, void Function(double)? onProgress}) async {
    calls.add('download');
    if (downloadErrors.isNotEmpty) throw downloadErrors.removeAt(0);
    dest.writeAsBytesSync([1, 2, 3, 4]);
  }
}

ReportJobStatus _processing(String step, double progress, [String detail = '']) =>
    ReportJobStatus(jobId: 'job-1', status: 'processing', step: step, progress: progress, detail: detail);

ReportJobStatus _ready() => ReportJobStatus(
      jobId: 'job-1',
      status: 'ready',
      progress: 1,
      reportJson: _reportJson(),
      videoUrl: 'https://x/report.mp4',
      thumbUrl: 'https://x/thumb.jpg',
    );

void main() {
  late Directory docs;
  late Directory scratch;
  late ExerciseVideoStorage videos;
  late VideoReportStorage storage;
  late _FakeService service;
  late VideoReportRunner runner;
  late ExerciseVideo video;
  var foregroundWaits = 0;

  Future<ExerciseVideo> addVideo(String id, {String name = 'Incline Smith Press', int durationMs = 42000}) async {
    final src = File(p.join(scratch.path, '$id.mp4'))..writeAsBytesSync(List.filled(64, 1));
    final thumb = File(p.join(scratch.path, '$id.jpg'))..writeAsBytesSync([1]);
    return videos.save(
      id: id,
      video: src,
      thumbnail: thumb,
      durationMs: durationMs,
      exerciseName: name,
      muscles: const ['chest'],
    );
  }

  VideoReportRunner makeRunner(
          {DateTime Function()? now, Duration giveUp = const Duration(minutes: 25), VideoTools? tools}) =>
      VideoReportRunner(
        tools: tools,
        tempDirectory: () async => scratch,
        videos: videos,
        storage: storage,
        service: service,
        usage: VideoReportUsage(now: now),
        now: now,
        pollEvery: Duration.zero,
        giveUpAfter: giveUp,
        retryDelay: Duration.zero,
        waitForeground: () async => foregroundWaits++,
      );

  Future<void> finished(ReportJob job) async {
    if (!job.isRunning) return;
    final done = Completer<void>();
    void l() {
      if (!job.isRunning && !done.isCompleted) done.complete();
    }

    job.addListener(l);
    await done.future.timeout(const Duration(seconds: 10));
    job.removeListener(l);
    // let the runner's own cleanup (forget, notify) finish
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  setUp(() async {
    docs = Directory.systemTemp.createTempSync('vr_docs');
    scratch = Directory.systemTemp.createTempSync('vr_scratch');
    Hive.init(Directory.systemTemp.createTempSync('vr_hive').path);
    await Hive.openBox<Map>(ExerciseVideoStorage.boxName);
    await Hive.openBox('app_settings');
    videos = ExerciseVideoStorage(documents: () async => docs);
    storage = VideoReportStorage(documents: () async => docs);
    service = _FakeService();
    runner = makeRunner();
    video = await addVideo('v1');
  });

  tearDown(() async {
    await Hive.close();
    for (final d in [docs, scratch]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  test('a clean run: upload, follow progress, bring the report home, tell the server to forget it', () async {
    service.polls.addAll([
      _processing('tracking', 0.3, '100 of 300 frames'),
      _processing('rendering', 0.9),
      _ready(),
    ]);
    final job = runner.start(video);
    final seen = <ReportPhase>[];
    job.addListener(() => seen.add(job.phase));
    await finished(job);

    expect(job.phase, ReportPhase.done);
    expect(job.report!.setScore, 77);
    expect(job.error, isNull);
    expect(service.calls, containsAllInOrder(['create', 'upload', 'start', 'status', 'download', 'delete:job-1']));
    expect(seen, contains(ReportPhase.processing));
    expect(seen, contains(ReportPhase.downloading));

    // kept on the phone, whole
    final stored = (await storage.read(video.id))!;
    expect(stored.report.repCount, 7);
    expect(stored.video.existsSync(), isTrue);
    expect(stored.thumbnail?.existsSync(), isTrue);
    expect(Directory(p.dirname(stored.video.path)).listSync().where((f) => f.path.endsWith('.part')), isEmpty);

    // counted once, nothing left pending
    expect(await VideoReportUsage().usedThisMonth(), 1);
    expect(await storage.pending(), isNull);
  });

  test('the step, progress and detail from the server are readable while it runs', () async {
    service.gateAfter = 1;
    service.pollGate = Completer<void>();
    service.polls.add(_processing('tracking', 0.4, '312 of 720 frames'));
    final job = runner.start(video);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(job.isRunning, isTrue);
    expect(job.phase, ReportPhase.processing);
    expect(job.step, 'tracking');
    expect(job.progress, 0.4);
    expect(job.detail, '312 of 720 frames');

    service.polls.add(_ready());
    service.pollGate!.complete();
    await finished(job);
    expect(job.phase, ReportPhase.done);
    expect(job.progress, 1);
  });

  test('a report the server could not make costs nothing and leaves nothing', () async {
    service.polls.add(ReportJobStatus(
      jobId: 'job-1',
      status: 'failed',
      error: const VideoReportException(VideoReportFailure.bodyNotVisible, 'x', details: {'found_in_set_pct': 58}),
    ));
    final job = runner.start(video);
    await finished(job);

    expect(job.phase, ReportPhase.failed);
    expect(job.error!.failure, VideoReportFailure.bodyNotVisible);
    expect(job.error!.details['found_in_set_pct'], 58);
    expect(await VideoReportUsage().usedThisMonth(), 0);
    expect(await storage.read(video.id), isNull);
    expect(await storage.pending(), isNull);
    expect(service.calls, contains('delete:job-1'));
  });

  test('the monthly allowance is checked before anything is sent', () async {
    final usage = VideoReportUsage();
    for (var i = 0; i < VideoReportUsage.monthlyCap; i++) {
      await usage.record();
    }
    final job = runner.start(video);
    await finished(job);

    expect(job.error!.failure, VideoReportFailure.monthlyCap);
    expect(job.error!.cap, 10);
    expect(service.calls, isEmpty);
  });

  test('a refusal at the start (not switched on) is reported and nothing is kept', () async {
    service.createError = const VideoReportException(VideoReportFailure.unavailable, 'off');
    final job = runner.start(video);
    await finished(job);
    expect(job.error!.failure, VideoReportFailure.unavailable);
    expect(await storage.pending(), isNull);
    expect(await VideoReportUsage().usedThisMonth(), 0);
  });

  test('cancelling stops the wait, tells the server, and is not counted as a failure', () async {
    service.pollGate = Completer<void>();
    final job = runner.start(video);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    runner.cancel(video.id);
    service.pollGate!.complete();
    await finished(job);

    expect(job.phase, ReportPhase.cancelled);
    expect(service.calls, contains('delete:job-1'));
    expect(await storage.pending(), isNull);
    expect(await VideoReportUsage().usedThisMonth(), 0);
  });

  test('a dropped connection while waiting is ridden out', () async {
    service.polls.addAll([
      const VideoReportException(VideoReportFailure.offline, 'off'),
      const VideoReportException(VideoReportFailure.timeout, 'slow'),
      _processing('rendering', 0.9),
      _ready(),
    ]);
    final job = runner.start(video);
    await finished(job);
    expect(job.phase, ReportPhase.done);
  });

  test('a job the server has lost is reported, not waited on forever', () async {
    service.polls.add(const VideoReportException(VideoReportFailure.unavailable, 'gone'));
    final job = runner.start(video);
    await finished(job);
    expect(job.phase, ReportPhase.failed);
    expect(job.error!.failure, VideoReportFailure.other);
    expect(await storage.pending(), isNull);
  });

  test('a silent server is given up on after the limit', () async {
    var clock = DateTime(2026, 12, 1, 9);
    runner = makeRunner(now: () => clock, giveUp: const Duration(minutes: 25));
    service.polls.add(_processing('tracking', 0.2));
    final job = runner.start(video);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    clock = clock.add(const Duration(minutes: 30));
    await finished(job);
    expect(job.error!.failure, VideoReportFailure.workerTimedOut);
  });

  test('the report is remembered once the server has the clip, so closing the app loses nothing', () async {
    service.pollGate = Completer<void>();
    runner.start(video);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final pending = (await storage.pending())!;
    expect(pending.videoId, video.id);
    expect(pending.jobId, 'job-1');
    runner.cancel(video.id);
    service.pollGate!.complete();
    await finished(runner.jobFor(video.id)!);
  });

  test('resume picks up a report that was in flight and finishes it', () async {
    await storage.setPending(PendingReport(
        videoId: video.id, jobId: 'job-1', exerciseName: video.exerciseName, startedAt: DateTime.now()));
    service.polls.addAll([_processing('rendering', 0.9), _ready()]);
    final fresh = makeRunner();
    final job = (await fresh.resume())!;
    expect(job.wasResumed, isTrue);
    await finished(job);

    expect(job.phase, ReportPhase.done);
    expect(service.calls.where((c) => c == 'create'), isEmpty); // did not start a second report
    expect(await storage.has(video.id), isTrue);
    expect(await storage.pending(), isNull);
  });

  test('resume with nothing pending does nothing', () async {
    expect(await runner.resume(), isNull);
    expect(service.calls, isEmpty);
  });

  test('resume for a clip that was deleted cleans up the server copy', () async {
    await storage.setPending(
        PendingReport(videoId: 'gone', jobId: 'job-9', exerciseName: 'x', startedAt: DateTime.now()));
    expect(await runner.resume(), isNull);
    expect(service.calls, ['delete:job-9']);
    expect(await storage.pending(), isNull);
  });

  test('resume gives up on a report from long ago', () async {
    await storage.setPending(PendingReport(
        videoId: video.id,
        jobId: 'job-old',
        exerciseName: 'x',
        startedAt: DateTime.now().subtract(const Duration(hours: 5))));
    expect(await runner.resume(), isNull);
    expect(service.calls, ['delete:job-old']);
  });

  test('trying again for the same clip rejoins the report on its way instead of paying for a second', () async {
    await storage.setPending(PendingReport(
        videoId: video.id, jobId: 'job-1', exerciseName: video.exerciseName, startedAt: DateTime.now()));
    service.polls.add(_ready());
    final job = runner.start(video);
    await finished(job);
    expect(job.phase, ReportPhase.done);
    expect(service.calls, isNot(contains('create')));
  });

  test('if the clip is deleted while the report is made, nothing is kept or counted', () async {
    service.pollGate = Completer<void>();
    service.polls.add(_ready());
    final job = runner.start(video);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await videos.delete(video.id);
    service.pollGate!.complete();
    await finished(job);

    expect(await storage.read(video.id), isNull);
    expect(await VideoReportUsage().usedThisMonth(), 0);
    expect(service.calls, contains('delete:job-1'));
  });

  test('only one report runs at a time and start() returns the running one', () async {
    service.pollGate = Completer<void>();
    final a = runner.start(video);
    final b = runner.start(video);
    expect(identical(a, b), isTrue);
    expect(runner.busy, isTrue);
    runner.cancel(video.id);
    service.pollGate!.complete();
    await finished(a);
    expect(runner.busy, isFalse);
  });

  test('dismiss forgets a finished job so a retry starts clean', () async {
    service.createError = const VideoReportException(VideoReportFailure.other, 'x');
    final job = runner.start(video);
    await finished(job);
    expect(runner.jobFor(video.id), same(job));
    runner.dismiss(video.id);
    expect(runner.jobFor(video.id), isNull);
  });

  test('up to three reports at once; a fourth is refused by canStart', () async {
    service.pollGate = Completer<void>();
    final more = [await addVideo('v2'), await addVideo('v3'), await addVideo('v4')];
    runner.start(video);
    runner.start(more[0]);
    expect(runner.canStart, isTrue);
    runner.start(more[1]);
    expect(runner.runningJobs.length, 3);
    expect(runner.canStart, isFalse);
    expect(runner.running!.videoId, video.id); // the oldest
    final jobs = runner.runningJobs.toList();
    for (final j in jobs) {
      runner.cancel(j.videoId);
    }
    service.pollGate!.complete();
    for (final j in jobs) {
      await finished(j);
    }
  });

  test('every report on the way is remembered, and each is forgotten on its own', () async {
    final v2 = await addVideo('v2');
    final t = DateTime.now();
    await storage.setPending(PendingReport(videoId: video.id, jobId: 'a', exerciseName: 'A', startedAt: t));
    await storage.setPending(PendingReport(videoId: v2.id, jobId: 'b', exerciseName: 'B', startedAt: t));
    expect([for (final p in await storage.pendingAll()) p.jobId], ['a', 'b']);
    expect((await storage.pendingFor(v2.id))!.jobId, 'b');

    await storage.clearPending(videoId: video.id);
    expect([for (final p in await storage.pendingAll()) p.jobId], ['b']);
  });

  test('a report saved by the one-at-a-time version is still picked up', () async {
    final box = await Hive.openBox('app_settings');
    await box.put(
        'video_report_pending',
        PendingReport(videoId: video.id, jobId: 'old', exerciseName: 'X', startedAt: DateTime.now()).toMap());
    final all = await storage.pendingAll();
    expect(all.single.jobId, 'old');

    // Saving again moves it to the new list, with no copy left under the old key.
    final v2 = await addVideo('v2');
    await storage.setPending(PendingReport(videoId: v2.id, jobId: 'new', exerciseName: 'Y', startedAt: DateTime.now()));
    expect([for (final p in await storage.pendingAll()) p.jobId], ['old', 'new']);
    expect(box.get('video_report_pending'), isNull);
  });

  test('resume picks up every report that was on the way', () async {
    final v2 = await addVideo('v2');
    final t = DateTime.now();
    await storage.setPending(PendingReport(videoId: video.id, jobId: 'job-1', exerciseName: 'A', startedAt: t));
    await storage.setPending(PendingReport(videoId: v2.id, jobId: 'job-1', exerciseName: 'B', startedAt: t));
    service.polls.addAll([_ready(), _ready()]);
    final fresh = makeRunner();
    final first = (await fresh.resume())!;
    expect(first.videoId, video.id);
    expect(fresh.runningJobs.length, 2);
    for (final j in fresh.runningJobs.toList()) {
      await finished(j);
    }
    expect(await storage.has(video.id), isTrue);
    expect(await storage.has(v2.id), isTrue);
    expect(await storage.pendingAll(), isEmpty);
  });

  test('the place in line and the time estimate reach the job', () async {
    final now = DateTime(2026, 12, 14, 18, 30);
    runner = makeRunner(now: () => now);
    service.polls.addAll([
      const ReportJobStatus(jobId: 'job-1', status: 'queued', queuePosition: 2, etaSeconds: 180),
      _ready(),
    ]);
    final job = runner.start(video);
    final seen = <int?>[];
    final eta = <DateTime?>[];
    job.addListener(() {
      seen.add(job.queuePosition);
      eta.add(job.readyAt);
    });
    await finished(job);
    expect(seen, contains(2));
    expect(eta, contains(now.add(const Duration(minutes: 3))));
    expect(job.queuePosition, isNull); // cleared once done
  });

  group('the upload', () {
    test('a small copy is made on the phone, sent, then deleted', () async {
      final tools = FakeVideoTools()..compressedBytes = 16;
      runner = makeRunner(tools: tools);
      service.polls.add(_ready());
      final phases = <ReportPhase>[];
      final job = runner.start(video);
      job.addListener(() => phases.add(job.phase));
      await finished(job);

      expect(job.phase, ReportPhase.done);
      expect(tools.compressCalls, 1);
      expect(service.createdSize, 16); // the copy, not the 64-byte saved clip
      expect(service.uploadedBytes, 16);
      expect(File(service.uploadedPath!).existsSync(), isFalse); // the copy is gone
      expect(phases.first, ReportPhase.preparing);
      expect(File((await videos.videoFile(video)).path).existsSync(), isTrue); // the saved clip is untouched
    });

    test('a clip over two minutes sends only the first two', () async {
      final long = await addVideo('long', durationMs: 180000);
      final tools = FakeVideoTools();
      runner = makeRunner(tools: tools);
      service.polls.add(_ready());
      await finished(runner.start(long));
      expect(tools.lastCompressMaxMs, 120000);
      expect(service.createdDuration, const Duration(seconds: 120));
    });

    test('where the phone cannot compress, the saved clip is sent as it is', () async {
      final tools = FakeVideoTools()..compressError = const VideoToolsUnavailable();
      runner = makeRunner(tools: tools);
      service.polls.add(_ready());
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.done);
      expect(service.uploadedBytes, 64);
    });

    test('a copy that is no smaller is not used', () async {
      final tools = FakeVideoTools()..compressedBytes = 500;
      runner = makeRunner(tools: tools);
      service.polls.add(_ready());
      await finished(runner.start(video));
      expect(service.uploadedBytes, 64);
      expect(scratch.listSync().where((f) => p.basename(f.path).startsWith('befit_report_')), isEmpty);
    });

    test('cancelling while it is made stops it, and nothing reaches the server', () async {
      final tools = FakeVideoTools();
      tools.duringCompress = (cancelled) async {
        await cancelled;
        throw const VideoExportCancelled();
      };
      runner = makeRunner(tools: tools);
      final job = runner.start(video);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(job.phase, ReportPhase.preparing);
      runner.cancel(video.id);
      await finished(job);
      expect(job.phase, ReportPhase.cancelled);
      expect(service.calls.contains('create'), isFalse);
    });
  });

  group('finished', () {
    test('announces a report that is ready', () async {
      service.polls.add(_ready());
      final announced = runner.finished.first;
      final job = runner.start(video);
      final got = await announced.timeout(const Duration(seconds: 10));
      expect(got, same(job));
      expect(got.phase, ReportPhase.done);
      expect(job.exerciseName, video.exerciseName);
    });

    test('announces a report that failed for good', () async {
      service.polls.add(ReportJobStatus(
          jobId: 'job-1',
          status: 'failed',
          error: const VideoReportException(VideoReportFailure.noReps, 'no reps')));
      // Wait for the announcement itself: it comes after the job is cleared
      // from storage, which can take a while when the whole suite is running.
      final announced = runner.finished.first;
      runner.start(video);
      final got = await announced.timeout(const Duration(seconds: 10));
      expect(got.phase, ReportPhase.failed);
      expect(got.error!.failure, VideoReportFailure.noReps);
    });

    test('says nothing when the user cancelled it', () async {
      service.pollGate = Completer<void>();
      final got = <ReportJob>[];
      final sub = runner.finished.listen(got.add);
      final job = runner.start(video);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      runner.cancel(video.id);
      service.pollGate!.complete();
      await finished(job);
      await sub.cancel();
      expect(got, isEmpty);
    });
  });

  group('passing problems', () {
    late RecordingAnalytics rec;
    setUp(() {
      rec = RecordingAnalytics();
      Analytics.use(rec);
      foregroundWaits = 0;
    });
    tearDown(() => Analytics.use(NoopAnalyticsService()));

    List<Map<String, Object?>> events(String name) => [for (final e in rec.events) if (e.$1 == name) e.$2 ?? {}];

    const dropped = VideoReportException(VideoReportFailure.offline, 'You are offline.', cause: 'connectionError');
    const tunnel502 = VideoReportException(VideoReportFailure.other, 'Bad gateway', cause: 'http_502', httpStatus: 502);

    test('a dropped upload is sent again, after the app is back in front, and the report is made', () async {
      service
        ..uploadErrors.addAll([dropped, tunnel502])
        ..polls.add(_ready());
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.done);
      expect(service.calls.where((c) => c == 'upload').length, 3);
      expect(foregroundWaits, 2);
      final retried = events('video_report_retried');
      expect([for (final e in retried) e['stage']], ['upload', 'upload']);
      expect(retried.last['http_status'], 502);
      expect(events('video_report_failed'), isEmpty);
    });

    test('start and the download are tried again too', () async {
      service
        ..startErrors.add(dropped)
        ..downloadErrors.add(const VideoReportException(VideoReportFailure.timeout, 'slow', cause: 'receiveTimeout'))
        ..polls.add(_ready());
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.done);
      expect([for (final e in events('video_report_retried')) e['stage']], ['start', 'download']);
    });

    test('a problem that is not passing fails at once, and the log says where', () async {
      service.uploadErrors.add(const VideoReportException(VideoReportFailure.other, 'No such report.',
          cause: 'not_found', httpStatus: 404));
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.failed);
      expect(service.calls.where((c) => c == 'upload').length, 1);
      final failed = events('video_report_failed').single;
      expect(failed['reason'], 'other');
      expect(failed['cause'], 'not_found');
      expect(failed['http_status'], 404);
      expect(failed['stage'], 'uploading');
      expect(failed['retries'], 0);
      expect(failed['will_resume'], false);
    });

    test('after three tries the report fails, and the log counts the retries', () async {
      service.uploadErrors.addAll([dropped, dropped, dropped]);
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.failed);
      expect(service.calls.where((c) => c == 'upload').length, 3);
      final failed = events('video_report_failed').single;
      expect(failed['reason'], 'offline');
      expect(failed['retries'], 2);
      expect(failed['size_mb'], isNotNull);
    });

    test('a connection lost while waiting leaves the report to carry on, and coming back picks it up', () async {
      service.polls.addAll(List.filled(20, dropped));
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.failed);
      expect(events('video_report_failed').single['will_resume'], true);
      expect(events('video_report_failed').single['stage'], 'queued');

      service.polls.add(_ready());
      final again = await runner.resume(how: 'foreground');
      expect(again, isNotNull);
      await finished(again!);
      expect(again.phase, ReportPhase.done);
      expect(events('video_report_resumed').single, {'how': 'foreground', 'count': 1});
    });

    test('a shrink cut off by the background runs again instead of sending the full clip', () async {
      final tools = FakeVideoTools()..compressError = const VideoToolsException('failed', 'interrupted');
      var calls = 0;
      tools.duringCompress = (_) async {
        if (++calls == 2) tools.compressError = null;
      };
      runner = makeRunner(tools: tools);
      service.polls.add(_ready());
      final job = runner.start(video);
      await finished(job);
      expect(job.phase, ReportPhase.done);
      expect(calls, 2);
      expect(service.uploadedBytes, tools.compressedBytes); // the small copy, not the original
      expect(events('video_report_retried').single['stage'], 'compress');
    });
  });

  group('VideoReportStorage', () {
    test('a report is whole or absent; deleting the clip folder removes it', () async {
      expect(await storage.read('nope'), isNull);
      final v = await storage.scratch('a', 'report')
        ..writeAsBytesSync([1]);
      await storage.commit('a', video: v, json: _reportJson());
      expect(await storage.has('a'), isTrue);
      await storage.delete('a');
      expect(await storage.has('a'), isFalse);
    });

    test('a damaged json is treated as no report', () async {
      final v = await storage.scratch('b', 'report')
        ..writeAsBytesSync([1]);
      await storage.commit('b', video: v, json: {'broken': true});
      expect(await storage.read('b'), isNull);
    });

    test('ids cannot climb out of the reports folder', () async {
      final f = await storage.videoFile('../../etc');
      expect(p.isWithin(p.join(docs.path, VideoReportStorage.folderName), f.path), isTrue);
    });

    test('deleteAll clears reports and the pending marker', () async {
      final v = await storage.scratch('c', 'report')
        ..writeAsBytesSync([1]);
      await storage.commit('c', video: v, json: _reportJson());
      await storage.setPending(PendingReport(videoId: 'c', jobId: 'j', exerciseName: 'x', startedAt: DateTime.now()));
      await storage.deleteAll();
      expect(await storage.has('c'), isFalse);
      expect(await storage.pending(), isNull);
    });
  });

  group('VideoReportUsage', () {
    test('counts this month only, and a new month starts at zero', () async {
      var now = DateTime.utc(2026, 11, 30);
      final u = VideoReportUsage(now: () => now);
      await u.record();
      await u.record();
      expect(await u.usedThisMonth(), 2);
      expect(await u.remaining(), 8);
      now = DateTime.utc(2026, 12, 1);
      expect(await u.usedThisMonth(), 0);
      await u.record();
      expect(await u.usedThisMonth(), 1);
    });
  });
}
