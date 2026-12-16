import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

/// Events for the workout video log and the form analysis.
///
/// Sent: how a video was added, how long it is, the rating, the camera view and
/// confidence, and why an analysis failed. **Never sent:** the exercise name
/// (users can add their own, and it is free text), the muscle the video was
/// filed under, or any sentence the AI wrote. Nothing from inside a clip is ever
/// sent to analytics.
abstract final class VideoAnalytics {
  static void added({required String source, required Duration duration}) =>
      Analytics.track(AnalyticsEvents.exerciseVideoAdded, {
        'source': source,
        'duration_s': duration.inSeconds,
      });

  static void played() => Analytics.track(AnalyticsEvents.exerciseVideoPlayed);

  static void deleted({required bool analysed}) =>
      Analytics.track(AnalyticsEvents.exerciseVideoDeleted, {'analysed': analysed});

  static void analysisStarted({required int frameCount}) =>
      Analytics.track(AnalyticsEvents.formAnalysisStarted, {'frame_count': frameCount});

  static void analysisCompleted(FormAnalysis a, {required Duration took}) =>
      Analytics.track(AnalyticsEvents.formAnalysisCompleted, {
        'overall_score': a.overallScore,
        'confidence': a.confidence.name,
        'camera_view': a.cameraView.name,
        'duration_ms': took.inMilliseconds,
      });

  static void analysisFailed(String reason) =>
      Analytics.track(AnalyticsEvents.formAnalysisFailed, {'reason': reason});

  static void resultViewed(FormAnalysis a) =>
      Analytics.track(AnalyticsEvents.formAnalysisResultViewed, {'overall_score': a.overallScore});

  // Video reports. Same rule: scores, counts and fixed reasons only. Never the
  // exercise name, the tips the report wrote, or anything from the clip.
  static void reportStarted({required int sizeBytes, required Duration duration}) =>
      Analytics.track(AnalyticsEvents.videoReportStarted, {
        'size_mb': (sizeBytes / (1024 * 1024)).round(),
        'duration_s': duration.inSeconds,
      });

  static void reportCompleted(VideoReport r, {required Duration took}) =>
      Analytics.track(AnalyticsEvents.videoReportCompleted, {
        'set_score': r.setScore,
        'rep_count': r.repCount,
        'duration_s': took.inSeconds,
      });

  /// A report that ended without one. [stage] is where the app was (preparing,
  /// uploading, queued, processing, downloading), [serverStep] the worker's last
  /// step; [willResume] means it carries on by itself once the connection is back.
  static void reportFailed(
    VideoReportException e, {
    required String stage,
    String? serverStep,
    int retries = 0,
    int? sentBytes,
    Duration? took,
    bool willResume = false,
    bool resumed = false,
  }) =>
      Analytics.track(AnalyticsEvents.videoReportFailed, {
        'reason': e.reason,
        'cause': e.cause,
        'http_status': e.httpStatus,
        'stage': stage,
        'server_step': serverStep,
        'retries': retries,
        'size_mb': sentBytes == null ? null : (sentBytes / (1024 * 1024)).round(),
        'took_s': took?.inSeconds,
        'will_resume': willResume,
        'resumed': resumed,
        'app_state': _appState(),
      });

  /// A passing problem the app rode out by trying again.
  static void reportRetried({required String stage, required VideoReportException error, required int attempt}) =>
      Analytics.track(AnalyticsEvents.videoReportRetried, {
        'stage': stage,
        'reason': error.reason,
        'cause': error.cause,
        'http_status': error.httpStatus,
        'attempt': attempt,
      });

  /// Reports picked up again: at launch, or when the app came back to the front.
  static void reportResumed({required String how, required int count}) =>
      Analytics.track(AnalyticsEvents.videoReportResumed, {'how': how, 'count': count});

  /// The clip could not be made smaller on the phone and was sent as it is.
  static void reportCompressSkipped(String code) =>
      Analytics.track(AnalyticsEvents.videoReportCompressSkipped, {'code': code});

  static String? _appState() {
    try {
      return WidgetsBinding.instance.lifecycleState?.name;
    } catch (_) {
      return null;
    }
  }

  static void reportViewed(VideoReport r) =>
      Analytics.track(AnalyticsEvents.videoReportViewed, {'set_score': r.setScore});

  /// [kind] is `video` (saved to Photos) or `pdf`.
  static void reportDownloaded(String kind) =>
      Analytics.track(AnalyticsEvents.videoReportDownloaded, {'kind': kind});

  static void muscleVideosOpened(String muscle) =>
      Analytics.track(AnalyticsEvents.muscleVideosOpened, {'muscle': muscle});
}
