import 'dart:async';

import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/premium_feature.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/core/widgets/premium_gate.dart';
import 'package:fitness/ui/features/video/views/video_flow.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:fitness/ui/features/video/views/video_report_sheets.dart';
import 'package:flutter/material.dart';

/// Ask for a video report: the paywall, then (when the server can do it) the
/// choice between the report and the quick check, the upload notice, and the run.
///
/// Opens the finished report itself when it completes and the progress sheet is
/// still open. Up to [VideoReportRunner.maxAtOnce] can be on the way: once the user
/// leaves the sheet, the app-wide alert ([VideoReportAlerts]) tells them when it
/// is ready, wherever they are, and the report stays on the video.
Future<void> reportFlow(
  BuildContext context,
  ExerciseVideo video, {
  VideoReportRunner? runner,
  VideoReportStorage? storage,
  VideoReportService? service,
  VideoReportUsage? usage,
}) async {
  final r = runner ?? sl<VideoReportRunner>();
  final reports = storage ?? sl<VideoReportStorage>();

  if (await reports.has(video.id)) {
    if (context.mounted) await openReport(context, video, storage: reports);
    return;
  }
  if (!context.mounted) return;

  final running = r.jobFor(video.id);
  if (running != null && running.isRunning) {
    await watchReport(context, video, running, r, reports: reports);
    return;
  }
  if (!r.canStart) {
    const full = VideoReportException(VideoReportFailure.queueFull, '');
    videoSnack(context, '${reportFailureTitle(full)}. ${reportFailureBody(full)}', error: true);
    return;
  }

  await requirePremium(context, PremiumFeature.formAnalysis, () async {
    if (!context.mounted) return;
    final svc = service ?? sl<VideoReportService>();

    // Ask the server first, so nobody picks "Video report" only to be told it is off.
    try {
      final a = await svc.availability(video.exerciseName);
      if (!context.mounted) return;
      if (!a.available) {
        if (a.reason == 'lift_not_supported') {
          videoSnack(context, reportFailureBody(const VideoReportException(VideoReportFailure.liftNotSupported, '')),
              error: true);
        } else {
          // Not switched on: the quick check still works, so offer it rather than a dead end.
          videoSnack(context, 'Video reports are not switched on yet. Using the quick check.');
          await analyseFlow(context, video);
        }
        return;
      }
    } on VideoReportException catch (e) {
      if (!context.mounted) return;
      if (e.failure == VideoReportFailure.offline || e.failure == VideoReportFailure.timeout) {
        videoSnack(context, reportFailureTitle(e), error: true);
        return;
      }
      // Anything else (an old server, say): fall back to the quick check.
      await analyseFlow(context, video);
      return;
    }
    if (!context.mounted) return;

    // The video report is the form check now. The runner enforces the monthly cap
    // and says so if it is reached.
    if (!await ensureReportNotice(context)) return;
    if (!context.mounted) return;

    r.dismiss(video.id);
    final job = r.start(video);
    await watchReport(context, video, job, r, reports: reports);
  });
}

/// Show a running report's progress, then what came of it: the report, or why not.
///
/// While the sheet is open this screen owns the outcome ([ReportJob.watched]). If
/// the user leaves it, the app-wide alert announces the result instead.
Future<void> watchReport(
  BuildContext context,
  ExerciseVideo video,
  ReportJob job,
  VideoReportRunner runner, {
  VideoReportStorage? reports,
}) async {
  job.watched = true;
  await showReportProgressSheet(context, job, onCancel: () => runner.cancel(video.id));

  if (job.isRunning || !context.mounted) {
    // Sent to the background, or the screen went away as it finished.
    job.watched = false;
    return;
  }

  switch (job.phase) {
    case ReportPhase.done:
      await openReport(context, video, storage: reports);
    case ReportPhase.failed:
      final e = job.error!;
      final action = await showReportFailureSheet(context, e);
      if (!context.mounted) return;
      if (action == FailureAction.retry) {
        runner.dismiss(video.id);
        final again = runner.start(video);
        await watchReport(context, video, again, runner, reports: reports);
      } else if (action == FailureAction.quickCheck) {
        await analyseFlow(context, video);
      }
    default:
      break; // cancelled: nothing to say
  }
}

Future<void> openReport(BuildContext context, ExerciseVideo video, {VideoReportStorage? storage}) {
  return Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => VideoReportPage(videoId: video.id, title: video.exerciseName, storage: storage),
  ));
}
