import 'dart:async';

import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/data/services/video/video_report_notifier.dart';
import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:fitness/ui/features/video/views/video_report_sheets.dart';
import 'package:fitness/ui/features/video/views/video_sheets.dart';
import 'package:fitness/ui/features/video/views/video_widgets.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Tells the user when a video report finishes, wherever they are in the app
/// (designs 54 and 54b), so they can do something else while it is made.
///
/// Reports that a screen is already watching ([ReportJob.watched]) are left to
/// that screen. If the app is in the background, a phone notification is sent
/// too, and the dialog waits until the app is open again. One dialog at a time.
class VideoReportAlerts with WidgetsBindingObserver {
  final VideoReportRunner runner;
  final GlobalKey<NavigatorState> navigatorKey;
  final ExerciseVideoStorage videos;
  final VideoReportNotifier? notifier;

  /// Where the finished reports are kept; the report page's own default when null.
  final VideoReportStorage? reports;

  /// The inbox, which keeps a note of every finished report.
  final NotificationCenter? inbox;

  /// False while the app is on a screen a dialog must not cover (the splash, sign
  /// in, onboarding): the dialog waits until it is true.
  final bool Function() canShow;

  /// How long to wait before looking again when the dialog cannot be shown yet.
  final Duration retryEvery;

  final List<ReportJob> _waiting = [];
  StreamSubscription<ReportJob>? _sub;
  Timer? _retry;
  bool _showing = false;

  VideoReportAlerts({
    required this.runner,
    required this.navigatorKey,
    required this.videos,
    this.notifier,
    this.reports,
    this.inbox,
    bool Function()? canShow,
    this.retryEvery = const Duration(seconds: 2),
  }) : canShow = canShow ?? (() => true);

  void start() {
    if (_sub != null) return;
    _sub = runner.finished.listen(_onFinished);
    WidgetsBinding.instance.addObserver(this);
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _retry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }

  bool get _inForeground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  void _onFinished(ReportJob job) {
    unawaited(_record(job));
    if (job.watched) return;
    if (!_inForeground) unawaited(_notify(job));
    _waiting.add(job);
    unawaited(_flush());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_flush());
      // A report that lost its connection while the app was away carries on now,
      // instead of waiting for the next launch (or for the user to run it again).
      unawaited(runner.resume(how: 'foreground').catchError((Object e) {
        debugPrint('VideoReportAlerts: could not resume reports: $e');
        return null;
      }));
    }
  }

  Future<void> _notify(ReportJob job) async {
    final n = notifier;
    if (n == null) return;
    final name = _name(job);
    final report = job.report;
    if (job.phase == ReportPhase.done) {
      await n.show(
        videoId: job.videoId,
        title: 'Your $name report is ready',
        body: report == null
            ? 'Tap to watch it.'
            : '${_reps(report.repCount)} · set score ${report.setScore}/100. Tap to watch it.',
      );
    } else if (job.error != null) {
      await n.show(
        videoId: job.videoId,
        title: "We couldn't make your $name report",
        body: reportFailureTitle(job.error!),
      );
    }
  }

  /// Into the inbox, read already when the user watched it finish.
  Future<void> _record(ReportJob job) async {
    final inbox = this.inbox;
    if (inbox == null) return;
    final name = _name(job);
    final report = job.report;
    // One notice per run of the report, however many times it is announced.
    final run = job.jobId ?? '${DateTime.now().millisecondsSinceEpoch ~/ 60000}';
    final AppNotification notice;
    if (job.phase == ReportPhase.done) {
      notice = AppNotification(
        id: 'report-${job.videoId}-$run',
        kind: NotificationKind.report,
        title: 'Your $name report is ready',
        body: report == null
            ? 'Tap to watch it with the tracking drawn on.'
            : '${_reps(report.repCount)} · set score ${report.setScore}/100.',
        at: DateTime.now(),
        read: job.watched,
        action: 'report:${job.videoId}',
      );
    } else if (job.phase == ReportPhase.failed && job.error != null) {
      notice = AppNotification(
        id: 'report-${job.videoId}-$run-failed',
        kind: NotificationKind.report,
        title: "We couldn't make your $name report",
        body: reportFailureTitle(job.error!),
        at: DateTime.now(),
        read: job.watched,
        action: '/workout-videos',
      );
    } else {
      return;
    }
    try {
      await inbox.add(notice);
    } catch (e) {
      debugPrint('VideoReportAlerts: could not add to the inbox: $e');
    }
  }

  Future<void> _flush() async {
    if (_showing || _waiting.isEmpty) return;
    final context = navigatorKey.currentContext;
    if (!_inForeground || context == null || !canShow()) {
      // Not now: try again shortly (and on the next resume).
      _retry?.cancel();
      if (_inForeground) _retry = Timer(retryEvery, () => unawaited(_flush()));
      return;
    }
    _showing = true;
    try {
      final job = _waiting.removeAt(0);
      final video = await videos.byId(job.videoId);
      final ctx = navigatorKey.currentContext;
      // A deleted clip has nothing to show; a report someone opened meanwhile needs no alert.
      if (video == null || ctx == null || !ctx.mounted || job.watched) return;
      if (job.phase == ReportPhase.done) {
        await _ready(ctx, job, video);
      } else if (job.phase == ReportPhase.failed && job.error != null) {
        await _failed(ctx, job, video);
      }
    } finally {
      _showing = false;
    }
    unawaited(_flush());
  }

  Future<void> _ready(BuildContext context, ReportJob job, ExerciseVideo video) async {
    final view = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) => ReportReadyDialog(exerciseName: video.exerciseName, report: job.report),
    );
    if (view == true) {
      await navigatorKey.currentState?.push(MaterialPageRoute(
        builder: (_) => VideoReportPage(videoId: video.id, title: video.exerciseName, storage: reports),
      ));
    }
  }

  Future<void> _failed(BuildContext context, ReportJob job, ExerciseVideo video) async {
    final e = job.error!;
    final next = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) => ReportFailedDialog(exerciseName: video.exerciseName, error: e),
    );
    final ctx = navigatorKey.currentContext;
    if (next != true || ctx == null || !ctx.mounted) return;
    if (e.isAboutTheClip) {
      await showRecordingTips(ctx);
    } else {
      runner.dismiss(video.id);
      runner.start(video);
    }
  }

  String _name(ReportJob job) => job.exerciseName.isEmpty ? 'video' : job.exerciseName;
}

String _reps(int n) => n == 1 ? '1 rep' : '$n reps';

const _kDialogBg = Color(0xFF14171F);
const _kDialogLine = Color(0xFF1E2330);

/// "Your squat report is ready" (design 54). Pops true for "View report".
class ReportReadyDialog extends StatelessWidget {
  final String exerciseName;
  final VideoReport? report;
  const ReportReadyDialog({super.key, required this.exerciseName, this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    final tip = r == null
        ? null
        : r.summary.workOn.isNotEmpty
            ? r.summary.workOn.first
            : (r.summary.wentWell.isNotEmpty ? r.summary.wentWell.first : null);
    return _AlertCard(
      children: [
        if (r != null) _ScoreRing(score: r.setScore) else const _ReadyIcon(),
        const SizedBox(height: 16),
        Text('VIDEO REPORT READY',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
                fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: kVideoLime)),
        const SizedBox(height: 8),
        Text('Your $exerciseName report is ready',
            textAlign: TextAlign.center,
            style: GoogleFonts.poppins(fontSize: 20, height: 1.3, fontWeight: FontWeight.w700, color: Colors.white)),
        if (r != null) ...[
          const SizedBox(height: 8),
          Text('${_reps(r.repCount)} · set score ${r.setScore}/100',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
          if (r.reps.isNotEmpty) ...[
            const SizedBox(height: 14),
            _RepChips(reps: r.reps),
          ],
        ],
        if (tip != null) ...[
          const SizedBox(height: 12),
          Text(tip,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: kVideoDim)),
        ],
        const SizedBox(height: 22),
        _Buttons(secondary: 'Later', primary: 'View report'),
      ],
    );
  }
}

/// "We couldn't make your squat report" (design 54b). Pops true for the main action:
/// the filming tips when the clip was the problem, otherwise trying again.
class ReportFailedDialog extends StatelessWidget {
  final String exerciseName;
  final VideoReportException error;
  const ReportFailedDialog({super.key, required this.exerciseName, required this.error});

  @override
  Widget build(BuildContext context) => _AlertCard(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(color: Color(0xFF2A2112), shape: BoxShape.circle),
            child: const Icon(Icons.priority_high_rounded, color: kVideoAmber, size: 32),
          ),
          const SizedBox(height: 18),
          Text("We couldn't make your $exerciseName report",
              textAlign: TextAlign.center,
              style:
                  GoogleFonts.poppins(fontSize: 20, height: 1.3, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 12),
          Text(reportFailureBody(error),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 13, height: 1.5, color: kVideoDim)),
          if (error.failure != VideoReportFailure.monthlyCap) ...[
            const SizedBox(height: 12),
            // A failed report is never counted (see VideoReportUsage).
            Text('This did not count towards your ${VideoReportUsage.monthlyCap} reports.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white)),
          ],
          const SizedBox(height: 22),
          _Buttons(secondary: 'Close', primary: error.isAboutTheClip ? 'How to film' : 'Try again'),
        ],
      );
}

class _AlertCard extends StatelessWidget {
  final List<Widget> children;
  const _AlertCard({required this.children});

  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: _kDialogBg,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: const BorderSide(color: _kDialogLine),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
}

class _Buttons extends StatelessWidget {
  final String secondary;
  final String primary;
  const _Buttons({required this.secondary, required this.primary});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            flex: 136,
            child: VideoSecondaryButton(label: secondary, onTap: () => Navigator.of(context).pop(false)),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 156,
            child: VideoPrimaryButton(label: primary, onTap: () => Navigator.of(context).pop(true)),
          ),
        ],
      );
}

class _ScoreRing extends StatelessWidget {
  final int score;
  const _ScoreRing({required this.score});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 88,
        height: 88,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: (score / 100).clamp(0.0, 1.0),
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                color: kVideoLime,
                backgroundColor: const Color(0xFF222A12),
              ),
            ),
            Text('$score', style: GoogleFonts.poppins(fontSize: 28, fontWeight: FontWeight.w700, color: kVideoLime)),
          ],
        ),
      );
}

class _ReadyIcon extends StatelessWidget {
  const _ReadyIcon();

  @override
  Widget build(BuildContext context) => Container(
        width: 64,
        height: 64,
        decoration: const BoxDecoration(color: Color(0xFF222A12), shape: BoxShape.circle),
        child: const Icon(Icons.play_arrow_rounded, color: kVideoLime, size: 36),
      );
}

class _RepChips extends StatelessWidget {
  final List<ReportRep> reps;
  const _RepChips({required this.reps});

  @override
  Widget build(BuildContext context) {
    const most = 6;
    final shown = reps.length > most ? reps.take(most - 1).toList() : reps;
    final more = reps.length - shown.length;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final r in shown) _chip('rep ${r.rep}', '${r.score}', r.score >= 85 ? kVideoLime : kVideoAmber),
        if (more > 0) _chip('more', '+$more', kVideoDim),
      ],
    );
  }

  Widget _chip(String top, String value, Color color) => Container(
        width: 50,
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: BoxDecoration(
          color: kVideoCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color),
        ),
        child: Column(
          children: [
            Text(top, style: GoogleFonts.inter(fontSize: 9, fontWeight: FontWeight.w500, color: kVideoDim)),
            Text(value, style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      );
}
