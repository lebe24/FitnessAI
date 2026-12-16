import 'package:fitness/data/services/video/video_notice_storage.dart';
import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_sheets.dart';
import 'package:fitness/ui/features/video/views/video_widgets.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class _Bullet extends StatelessWidget {
  final String text;
  const _Bullet(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            const Icon(Icons.check_rounded, size: 16, color: kVideoLime),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: GoogleFonts.inter(fontSize: 13, color: Colors.white70))),
          ],
        ),
      );
}

// ── Consent ───────────────────────────────────────────────────────────────────

/// True once the user has accepted the upload notice (now or earlier). The quick
/// check's notice says the video never leaves the phone; this one must not.
Future<bool> ensureReportNotice(BuildContext context) async {
  if (await VideoNoticeStorage.reportNoticeAccepted()) return true;
  if (!context.mounted) return false;
  final ok = await showVideoSheet<bool>(
    context,
    builder: (context) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Before your first video report',
              style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 14),
          const VideoTip(Icons.cloud_upload_outlined, 'Your whole clip is uploaded',
              'Unlike the quick check, this sends the video to our servers so every frame can be analysed. '
              'It is sent over an encrypted connection to private storage.'),
          const VideoTip(Icons.delete_outline_rounded, 'It is deleted as soon as your report is made',
              'The clip is removed from our servers the moment your report is finished, a few minutes after you '
              'send it. The finished report is removed once it is on your phone, and in any case within a day. '
              'Nothing is used to train anything.'),
          const VideoTip(Icons.mic_off_outlined, 'No sound is kept',
              'Your report video has no audio, so voices in the gym are not part of it.'),
          const VideoTip(Icons.groups_outlined, 'Other people in the shot',
              'They would be in the clip you upload. Try not to film other people.'),
          const VideoTip(Icons.health_and_safety_outlined, 'Guidance, not medical advice',
              'Measured from one camera. Stop if something hurts and see a professional.'),
          const SizedBox(height: 10),
          VideoPrimaryButton(label: 'Continue', onTap: () => Navigator.of(context).pop(true)),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text('Not now', style: GoogleFonts.inter(color: Colors.white54)),
            ),
          ),
        ],
      ),
    ),
  );
  if (ok == true) {
    await VideoNoticeStorage.markReportNoticeAccepted();
    return true;
  }
  return false;
}

// ── Progress ──────────────────────────────────────────────────────────────────

/// Which of the four stages a job is in, for the checklist.
@visibleForTesting
enum ReportStage { upload, tracking, measuring, drawing }

@visibleForTesting
ReportStage stageOf(ReportJob job) {
  switch (job.phase) {
    case ReportPhase.preparing:
    case ReportPhase.uploading:
      return ReportStage.upload;
    case ReportPhase.downloading:
    case ReportPhase.done:
      return ReportStage.drawing;
    default:
      return switch (job.step) {
        'measuring' || 'scoring' => ReportStage.measuring,
        'rendering' || 'uploading' => ReportStage.drawing,
        'tracking' => ReportStage.tracking,
        _ => ReportStage.tracking,
      };
  }
}

/// Watches a running report (design 48). Closes itself when the job finishes, so
/// the caller can carry on to the report or the failure sheet.
Future<void> showReportProgressSheet(BuildContext context, ReportJob job, {required VoidCallback onCancel}) {
  return showVideoSheet<void>(
    context,
    builder: (context) => ReportProgressView(job: job, onCancel: onCancel),
  );
}

class ReportProgressView extends StatefulWidget {
  final ReportJob job;
  final VoidCallback onCancel;
  const ReportProgressView({super.key, required this.job, required this.onCancel});

  @override
  State<ReportProgressView> createState() => _ReportProgressViewState();
}

class _ReportProgressViewState extends State<ReportProgressView> {
  @override
  void initState() {
    super.initState();
    widget.job.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.job.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (!widget.job.isRunning) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final stage = stageOf(job);
    final uploading = stage == ReportStage.upload;
    final percent = (job.progress * 100).round();
    final waiting = job.phase == ReportPhase.queued;
    final eta = etaLabel(job.readyAt);

    _Step step(ReportStage s, String title, String detail) {
      final done = s.index < stage.index;
      final active = s == stage;
      return _Step(title: title, detail: active && job.detail.isNotEmpty ? job.detail : detail, done: done, active: active);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Video report',
              style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  switch (job.phase) {
                    ReportPhase.preparing => 'Getting your clip ready',
                    ReportPhase.uploading => 'Sending your clip',
                    ReportPhase.queued => queueLabel(job.queuePosition),
                    ReportPhase.downloading => 'Bringing it to your phone',
                    _ => 'Tracking your body',
                  },
                  style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white),
                ),
              ),
              if (eta != null && !uploading)
                Text(eta, style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: kVideoLime))
              else if (!uploading && !waiting)
                Text('$percent%',
                    style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: kVideoLime)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              // Indeterminate until the server reports real progress.
              value: uploading || job.phase == ReportPhase.queued ? null : job.progress,
              minHeight: 6,
              color: kVideoLime,
              backgroundColor: Colors.white12,
            ),
          ),
          if (waiting && (job.queuePosition ?? 0) > 1 || job.readyAt != null) ...[
            const SizedBox(height: 8),
            Text(
              [
                if (waiting && (job.queuePosition ?? 0) > 1) _aheadText(job.queuePosition! - 1),
                if (job.readyAt != null) 'Ready at about ${_clock(context, job.readyAt!)}.',
              ].join(' '),
              style: GoogleFonts.inter(fontSize: 12.5, height: 1.4, color: kVideoDim),
            ),
          ],
          const SizedBox(height: 18),
          step(ReportStage.upload, 'Sent', 'Your clip is on its way to be analysed'),
          step(ReportStage.tracking, 'Tracking your body', '33 points in every frame'),
          step(ReportStage.measuring, 'Measuring every rep', 'Depth, lockout, tempo and speed'),
          step(ReportStage.drawing, 'Drawing your video report', 'Skeleton, numbers and scores'),
          const SizedBox(height: 8),
          if (job.wasResumed) ...[
            Text('Picked up where it left off.',
                style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: kVideoDim)),
            const SizedBox(height: 10),
          ],
          const _CarryOnCard(),
          const SizedBox(height: 16),
          VideoPrimaryButton(label: 'Keep using BeFit', onTap: () => Navigator.of(context).pop()),
          Center(
            child: TextButton(
              onPressed: () {
                widget.onCancel();
              },
              child: Text('Cancel report', style: GoogleFonts.inter(color: Colors.white54)),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Next in line", "2nd in line" … while a report waits its turn on the server.
String queueLabel(int? position) => switch (position) {
      null || <= 1 => 'Next in line',
      2 => 'In line, 2nd',
      3 => 'In line, 3rd',
      final n => 'In line, ${n}th',
    };

/// "~3 min" (or "Under a minute") until [readyAt]; null when unknown.
String? etaLabel(DateTime? readyAt, {DateTime? now}) {
  if (readyAt == null) return null;
  final left = readyAt.difference(now ?? DateTime.now());
  if (left.inSeconds < 60) return 'Under a minute';
  return '~${(left.inSeconds / 60).round()} min';
}

String _aheadText(int ahead) =>
    ahead == 1 ? 'One report is being made before yours.' : '$ahead reports are being made before yours.';

String _clock(BuildContext context, DateTime t) =>
    MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(t),
        alwaysUse24HourFormat: MediaQuery.maybeOf(context)?.alwaysUse24HourFormat ?? false);

class _CarryOnCard extends StatelessWidget {
  const _CarryOnCard();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF171C10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF2C3A10)),
        ),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(color: kVideoLime, shape: BoxShape.circle),
              child: const Icon(Icons.arrow_forward_rounded, size: 17, color: Color(0xFF0A0C12)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Carry on with your workout',
                      style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text("We'll tell you when it's ready, wherever you are in BeFit.",
                      style: GoogleFonts.inter(fontSize: 12, height: 1.35, color: kVideoDim)),
                ],
              ),
            ),
          ],
        ),
      );
}

class _Step extends StatelessWidget {
  final String title;
  final String detail;
  final bool done;
  final bool active;
  const _Step({required this.title, required this.detail, required this.done, required this.active});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: done
                  ? const Icon(Icons.check_circle_rounded, color: kVideoLime, size: 22)
                  : active
                      ? const Padding(
                          padding: EdgeInsets.all(2),
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: kVideoLime),
                        )
                      : Icon(Icons.circle_outlined, color: Colors.white.withValues(alpha: 0.25), size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: GoogleFonts.poppins(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: done || active ? Colors.white : Colors.white38)),
                  const SizedBox(height: 2),
                  Text(detail,
                      style: GoogleFonts.inter(
                          fontSize: 12.5, color: active || done ? kVideoDim : Colors.white24)),
                ],
              ),
            ),
          ],
        ),
      );
}

// ── Could not analyse ─────────────────────────────────────────────────────────

/// What to tell the user about a failed report. Plain, and says whether it was
/// counted. A failed report never is.
String reportFailureTitle(VideoReportException e) => switch (e.failure) {
      VideoReportFailure.bodyNotVisible => 'We could not see you well enough',
      VideoReportFailure.noReps => 'We could not find your reps',
      VideoReportFailure.badVideo => 'We could not read this video',
      VideoReportFailure.tooLong => 'This clip is too long',
      VideoReportFailure.tooLarge => 'This clip is too big',
      VideoReportFailure.monthlyCap => 'No video reports left this month',
      VideoReportFailure.offline => 'You are offline',
      VideoReportFailure.timeout => 'That took too long',
      VideoReportFailure.workerTimedOut => 'The report took too long',
      VideoReportFailure.unavailable => 'Video reports are not switched on yet',
      VideoReportFailure.liftNotSupported => 'Not available for this exercise yet',
      VideoReportFailure.busy => 'A report is already being made',
      VideoReportFailure.queueFull => 'Three reports are already on the way',
      VideoReportFailure.rateLimited => 'Too many reports at once',
      VideoReportFailure.signedOut => 'Please sign in again',
      VideoReportFailure.notPro => 'Video reports are part of Pro',
      VideoReportFailure.cancelled => 'Cancelled',
      _ => 'Something went wrong',
    };

String reportFailureBody(VideoReportException e) {
  final found = e.details['found_pct'];
  return switch (e.failure) {
    VideoReportFailure.bodyNotVisible => found is num
        ? 'Your body was found in $found% of the frames. We need at least 90% of the set to score every rep fairly.'
        : 'We need to see your whole body for at least 90% of the set to score every rep fairly.',
    VideoReportFailure.noReps =>
      'We need at least one full rep, filmed from the side with your whole body in frame for the whole set.',
    VideoReportFailure.badVideo => 'The file could not be read, or it is too short. Try recording it again.',
    VideoReportFailure.tooLong => 'Video reports work on clips up to 2 minutes. Trim it to one set.',
    VideoReportFailure.tooLarge => 'Try a shorter clip, or record at a lower quality.',
    VideoReportFailure.monthlyCap => e.cap != null
        ? 'You have used all ${e.cap} video reports for this month. They reset on the 1st.'
        : 'You have used all of this month\'s video reports. They reset on the 1st.',
    VideoReportFailure.offline => 'Check your connection and try again. A report already on its way will not be lost.',
    VideoReportFailure.timeout || VideoReportFailure.workerTimedOut =>
      'Give it another go in a moment.',
    VideoReportFailure.unavailable => 'This is not turned on on the server yet. Try again after the next update.',
    VideoReportFailure.liftNotSupported =>
      'This exercise cannot get a video report.',
    VideoReportFailure.busy => 'Wait for your current report to finish, then try again.',
    VideoReportFailure.queueFull => 'Wait for one of them to finish, then try again.',
    VideoReportFailure.rateLimited => 'Try again in a few minutes.',
    VideoReportFailure.signedOut => 'Sign in again to make a video report.',
    VideoReportFailure.notPro => 'Upgrade to make video reports.',
    _ => 'Please try again.',
  };
}

enum FailureAction { retry, quickCheck, close }

/// The "we could not analyse this" sheet (design 53). Returns what to do next.
Future<FailureAction?> showReportFailureSheet(BuildContext context, VideoReportException e) {
  final clip = e.isAboutTheClip;
  return showVideoSheet<FailureAction>(
    context,
    builder: (context) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(reportFailureTitle(e),
              style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 8),
          Text(reportFailureBody(e),
              style: GoogleFonts.inter(fontSize: 13.5, height: 1.5, color: Colors.white70)),
          if (clip) ...[
            const SizedBox(height: 18),
            Text('SET UP THE PHONE LIKE THIS',
                style: GoogleFonts.inter(
                    fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, color: kVideoDim)),
            const SizedBox(height: 8),
            const _Bullet('Side on to you, 2 to 3 m away'),
            const _Bullet('Phone at hip height, propped so it stays still'),
            const _Bullet('Head to feet in frame for the whole set'),
            const _Bullet('Good light, and nobody walking in front'),
          ],
          const SizedBox(height: 18),
          if (e.canRetry || clip)
            VideoPrimaryButton(
              label: clip ? 'Record again' : 'Try again',
              onTap: () => Navigator.of(context).pop(clip ? FailureAction.close : FailureAction.retry),
            ),
          if (e.failure != VideoReportFailure.cancelled && e.failure != VideoReportFailure.monthlyCap) ...[
            const SizedBox(height: 10),
            VideoSecondaryButton(
              label: 'Try a quick check instead',
              onTap: () => Navigator.of(context).pop(FailureAction.quickCheck),
            ),
          ] else if (e.failure == VideoReportFailure.monthlyCap) ...[
            VideoSecondaryButton(
              label: 'Use the quick check',
              onTap: () => Navigator.of(context).pop(FailureAction.quickCheck),
            ),
          ],
          const SizedBox(height: 8),
          if (clip || e.canRetry)
            Center(
              child: Text(
                'This did not count towards your ${VideoReportUsage.monthlyCap} reports.',
                style: GoogleFonts.inter(fontSize: 12, color: kVideoDim),
              ),
            ),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(FailureAction.close),
              child: Text('Close', style: GoogleFonts.inter(color: Colors.white54)),
            ),
          ),
        ],
      ),
    ),
  );
}
