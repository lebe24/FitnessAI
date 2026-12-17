import 'dart:io';

import 'package:fitness/data/services/analytics/video_analytics.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_tools.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/video/views/report_pdf.dart';
import 'package:fitness/ui/features/video/views/video_flow.dart';
import 'package:fitness/ui/features/video/views/video_report_visuals.dart';
import 'package:fitness/ui/features/video/views/video_widgets.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

export 'package:fitness/ui/features/video/views/video_report_visuals.dart' show reportScoreColor, reportGrade;

/// Watch a finished video report (designs 50 and 51): the rendered video with the
/// body tracked on it, a bar per rep that jumps to it, then the set summary. The
/// video can be saved to Photos and the report downloaded as a PDF.
class VideoReportPage extends StatefulWidget {
  final String videoId;
  final String title;

  /// For tests, in place of the real player.
  final VideoPlayerController Function(File file)? controllerFactory;
  final VideoReportStorage? storage;

  /// Saves the video to Photos; the app's own when null.
  final VideoTools? tools;

  /// Where the PDF is written before it is shared; the temp folder when null.
  final Future<Directory> Function()? pdfFolder;

  /// Hands files to the share sheet; SharePlus when null. For tests.
  final Future<void> Function(ShareParams params)? shareFiles;

  const VideoReportPage({
    super.key,
    required this.videoId,
    required this.title,
    this.controllerFactory,
    this.storage,
    this.tools,
    this.pdfFolder,
    this.shareFiles,
  });

  @override
  State<VideoReportPage> createState() => _VideoReportPageState();
}

class _VideoReportPageState extends State<VideoReportPage> {
  late final VideoReportStorage _storage = widget.storage ?? sl<VideoReportStorage>();

  StoredReport? _stored;
  VideoPlayerController? _controller;
  bool _loaded = false;
  bool _loadFailed = false;
  double _speed = 1;
  bool _savingVideo = false;
  bool _makingPdf = false;

  static const _speeds = [0.25, 0.5, 1.0];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stored = await _storage.read(widget.videoId);
    if (!mounted) return;
    if (stored == null) {
      setState(() => _loaded = true);
      return;
    }
    VideoAnalytics.reportViewed(stored.report);
    setState(() {
      _stored = stored;
      _loaded = true;
    });
    try {
      final c = widget.controllerFactory?.call(stored.video) ?? VideoPlayerController.file(stored.video);
      await c.initialize();
      await c.setLooping(false);
      // Open on the set, not on the walk-up to it.
      await c.seekTo(Duration(milliseconds: (stored.report.video.setStartS * 1000).round()));
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(_onTick);
      setState(() => _controller = c);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ?..removeListener(_onTick)
      ..dispose();
    super.dispose();
  }

  Future<void> _setSpeed(double s) async {
    await _controller?.setPlaybackSpeed(s);
    if (mounted) setState(() => _speed = s);
  }

  Future<void> _jumpTo(ReportRep rep) async {
    final c = _controller;
    if (c == null) return;
    await c.seekTo(rep.start);
    await c.play();
  }

  /// The rep the playhead is in, by the report's own times.
  ReportRep? _currentRep(VideoReport r) {
    final t = (_controller?.value.position.inMilliseconds ?? 0) / 1000;
    for (final rep in r.reps) {
      if (t >= rep.startS && t <= rep.endS) return rep;
    }
    return null;
  }

  Future<void> _shareFile(XFile file, String subject) async {
    final box = context.findRenderObject() as RenderBox?;
    final params = ShareParams(
      files: [file],
      subject: subject,
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    );
    try {
      final share = widget.shareFiles;
      if (share != null) {
        await share(params);
      } else {
        await SharePlus.instance.share(params);
      }
    } catch (e) {
      debugPrint('VideoReportPage: share failed — $e');
    }
  }

  /// The report video is a file on this phone: the share sheet sends it anywhere.
  Future<void> _shareVideo(File video) =>
      _shareFile(XFile(video.path, mimeType: 'video/mp4'), '${widget.title} video report');

  /// Straight into Photos where the phone can (iPhone), else the share sheet.
  Future<void> _saveVideo(File video) async {
    if (_savingVideo) return;
    final tools = widget.tools ?? (sl.isRegistered<VideoTools>() ? sl<VideoTools>() : null);
    if (tools == null) return _shareVideo(video);
    setState(() => _savingVideo = true);
    try {
      await tools.saveVideoToPhotos(video.path);
      VideoAnalytics.reportDownloaded('video');
      if (mounted) videoSnack(context, 'Saved to Photos');
    } on VideoToolsUnavailable {
      await _shareVideo(video);
    } on VideoToolsException catch (e) {
      if (!mounted) return;
      videoSnack(
        context,
        e.code == 'denied'
            ? 'BeFit can\'t add to Photos. Allow it in Settings, BeFit AI, Photos.'
            : 'Couldn\'t save the video. Try Share instead.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _savingVideo = false);
    }
  }

  /// Draw the report as a PDF and hand it to the share sheet: Save to Files,
  /// AirDrop, Mail, print.
  Future<void> _downloadPdf(StoredReport stored) async {
    if (_makingPdf) return;
    setState(() => _makingPdf = true);
    try {
      final thumb = await ReportPdf.loadThumbnail(stored.thumbnail);
      final dir = await (widget.pdfFolder ?? getTemporaryDirectory)();
      final file = await ReportPdf().writeTo(dir, stored.report, thumbnail: thumb);
      thumb?.dispose();
      VideoAnalytics.reportDownloaded('pdf');
      await _shareFile(XFile(file.path, mimeType: 'application/pdf'), '${widget.title} video report');
    } catch (e) {
      debugPrint('VideoReportPage: PDF failed — $e');
      if (mounted) videoSnack(context, 'Couldn\'t make the PDF. Try again.', error: true);
    } finally {
      if (mounted) setState(() => _makingPdf = false);
    }
  }

  Future<void> _openDownloads(StoredReport stored) async {
    final choice = await showVideoSheet<_Download>(
      context,
      builder: (context) => const _DownloadSheet(),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case _Download.video:
        await _saveVideo(stored.video);
      case _Download.pdf:
        await _downloadPdf(stored);
      case _Download.share:
        await _shareVideo(stored.video);
    }
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0D0F14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Delete this report?',
            style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
        content: Text('The report video and its numbers will be removed from this phone. Your own video stays.',
            style: GoogleFonts.inter(fontSize: 13.5, height: 1.45, color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Keep', style: GoogleFonts.inter(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Delete', style: GoogleFonts.inter(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _storage.delete(widget.videoId);
    navigator.maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final stored = _stored;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _Header(
              title: widget.title,
              subtitle: 'Video report',
              onBack: () => Navigator.of(context).maybePop(),
              onDownload: stored == null ? null : () => _openDownloads(stored),
            ),
            Expanded(
              child: !_loaded
                  ? const Center(child: CircularProgressIndicator(color: kVideoLime))
                  : stored == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Text("This report isn't on this phone any more.",
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(color: Colors.white70)),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.only(bottom: 32),
                          children: [
                            _PlayerArea(
                              report: stored.report,
                              controller: _controller,
                              failed: _loadFailed,
                              speed: _speed,
                              speeds: _speeds,
                              onSpeed: _setSpeed,
                            ),
                            ReportRepBars(
                              reps: stored.report.reps,
                              current: _currentRep(stored.report)?.rep,
                              onTap: _jumpTo,
                            ),
                            ReportSummaryView(
                              report: stored.report,
                              actions: _DownloadButtons(
                                savingVideo: _savingVideo,
                                makingPdf: _makingPdf,
                                onVideo: () => _saveVideo(stored.video),
                                onPdf: () => _downloadPdf(stored),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Center(
                                child: TextButton(
                                  onPressed: _delete,
                                  child: Text('Delete this report',
                                      style: GoogleFonts.inter(fontSize: 13, color: Colors.white38)),
                                ),
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onBack;
  final VoidCallback? onDownload;
  const _Header({required this.title, required this.subtitle, required this.onBack, this.onDownload});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              onPressed: onBack,
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white)),
                  Text(subtitle, style: GoogleFonts.inter(fontSize: 12, color: kVideoDim)),
                ],
              ),
            ),
            if (onDownload != null)
              IconButton(
                tooltip: 'Download',
                onPressed: onDownload,
                icon: const Icon(Icons.download_rounded, color: Colors.white),
              ),
          ],
        ),
      );
}

enum _Download { video, pdf, share }

/// What can be taken off the report: the video into Photos, the report as a PDF,
/// or the video to anywhere through the share sheet.
class _DownloadSheet extends StatelessWidget {
  const _DownloadSheet();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Download',
                style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 4),
            Text('Your report stays on this phone too.', style: GoogleFonts.inter(fontSize: 13, color: kVideoDim)),
            const SizedBox(height: 18),
            _DownloadRow(
              icon: Icons.video_library_rounded,
              title: 'Save video to Photos',
              detail: 'The video with your body tracked on it',
              onTap: () => Navigator.of(context).pop(_Download.video),
            ),
            _DownloadRow(
              icon: Icons.picture_as_pdf_rounded,
              title: 'Download report as PDF',
              detail: 'Scores, every check, tempo and what to work on',
              onTap: () => Navigator.of(context).pop(_Download.pdf),
            ),
            _DownloadRow(
              icon: Icons.ios_share_rounded,
              title: 'Share video',
              detail: 'Send it to your coach or a friend',
              onTap: () => Navigator.of(context).pop(_Download.share),
            ),
          ],
        ),
      );
}

class _DownloadRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;
  const _DownloadRow({required this.icon, required this.title, required this.detail, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: kVideoCard,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: kVideoBorder),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: kVideoLime.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(icon, color: kVideoLime, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w600, color: Colors.white)),
                        const SizedBox(height: 2),
                        Text(detail, style: GoogleFonts.inter(fontSize: 12, color: kVideoDim)),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white38),
                ],
              ),
            ),
          ),
        ),
      );
}

/// "Save video" and "PDF report", under the verdict.
class _DownloadButtons extends StatelessWidget {
  final bool savingVideo;
  final bool makingPdf;
  final VoidCallback onVideo;
  final VoidCallback onPdf;
  const _DownloadButtons({
    required this.savingVideo,
    required this.makingPdf,
    required this.onVideo,
    required this.onPdf,
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: _PillButton(
              icon: Icons.download_rounded,
              label: savingVideo ? 'Saving…' : 'Save video',
              busy: savingVideo,
              primary: true,
              onTap: onVideo,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _PillButton(
              icon: Icons.picture_as_pdf_rounded,
              label: makingPdf ? 'Making PDF…' : 'PDF report',
              busy: makingPdf,
              onTap: onPdf,
            ),
          ),
        ],
      );
}

class _PillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool busy;
  final bool primary;
  final VoidCallback onTap;
  const _PillButton({
    required this.icon,
    required this.label,
    required this.busy,
    required this.onTap,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = primary ? const Color(0xFF0A0C12) : Colors.white;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: busy ? null : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: 48,
          decoration: BoxDecoration(
            color: primary ? kVideoLime.withValues(alpha: busy ? 0.7 : 1) : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
            border: primary ? null : Border.all(color: const Color(0xFF2A3040)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
              else
                Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8),
              Text(label, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w600, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerArea extends StatelessWidget {
  final VideoReport report;
  final VideoPlayerController? controller;
  final bool failed;
  final double speed;
  final List<double> speeds;
  final ValueChanged<double> onSpeed;
  const _PlayerArea({
    required this.report,
    required this.controller,
    required this.failed,
    required this.speed,
    required this.speeds,
    required this.onSpeed,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: report.video.aspectRatio,
          child: failed
              ? Center(
                  child: Text("This report video can't be played.",
                      style: GoogleFonts.inter(color: Colors.white70)))
              : c == null
                  ? const Center(child: CircularProgressIndicator(color: kVideoLime))
                  : GestureDetector(
                      onTap: () => c.value.isPlaying ? c.pause() : c.play(),
                      child: VideoPlayer(c),
                    ),
        ),
        if (c != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: c.value.isPlaying ? 'Pause' : 'Play',
                  iconSize: 30,
                  color: Colors.white,
                  icon: Icon(c.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  onPressed: () => c.value.isPlaying ? c.pause() : c.play(),
                ),
                Expanded(
                  child: Slider(
                    value: c.value.position.inMilliseconds
                        .clamp(0, c.value.duration.inMilliseconds.clamp(1, 1 << 30))
                        .toDouble(),
                    min: 0,
                    max: c.value.duration.inMilliseconds.clamp(1, 1 << 30).toDouble(),
                    activeColor: kVideoLime,
                    inactiveColor: Colors.white24,
                    onChanged: (x) => c.seekTo(Duration(milliseconds: x.round())),
                  ),
                ),
                for (final s in speeds)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: GestureDetector(
                      onTap: () => onSpeed(s),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                        decoration: BoxDecoration(
                          color: speed == s ? kVideoLime : Colors.white.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(s == 1 ? '1×' : '$s×',
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: speed == s ? Colors.black : Colors.white70)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The written report under the video: the score gauge, the verdict, what went
/// well and what to work on, then every check on every rep, the tempo, the range
/// or speed trend and the numbers. Each part animates in as it comes into view.
/// Pure: only reads the report. [blocks] are the same parts the PDF prints.
class ReportSummaryView extends StatelessWidget {
  final VideoReport report;

  /// Shown under the verdict, e.g. the download buttons.
  final Widget? actions;
  const ReportSummaryView({super.key, required this.report, this.actions});

  /// A check's label inside a sentence: lower case first letter, no full stop
  /// of its own ("Left and right even, est." would end the sentence twice).
  static String _lower(String s) {
    final t = s.endsWith('.') ? s.substring(0, s.length - 1) : s;
    return t.isEmpty ? t : t[0].toLowerCase() + t.substring(1);
  }

  static String _join(List<String> xs) =>
      xs.length <= 1 ? xs.join() : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';

  /// One paragraph, written only from what was measured.
  static String verdict(VideoReport r) {
    final band = r.setScore >= 85
        ? 'Solid, repeatable technique.'
        : r.setScore >= 70
            ? 'A good base with a few things to tidy up.'
            : 'This set needs work.';
    final parts = <String>[band];
    if (r.summary.wentWell.isNotEmpty) parts.add('${r.summary.wentWell.first}.');
    final errors = r.errors;
    if (errors.isNotEmpty) {
      parts.add('The main thing to fix shows up in most reps: ${_lower(errors.first.label)}.');
    }
    final border = r.borderline;
    if (border.isNotEmpty) parts.add('Borderline: ${_join([for (final c in border) _lower(c.label)])}.');
    if (errors.isEmpty && border.isEmpty) parts.add('Every scored check passed.');
    return parts.join(' ');
  }

  /// The parts of the report, top to bottom.
  static List<Widget> blocks(VideoReport r, {Widget? actions}) {
    final next = [for (final t in r.summary.workOn) if (!t.startsWith('Nothing stood out')) t].take(3).toList();
    return [
      ReportScoreHero(report: r),
      _Verdict(report: r),
      if (actions != null) actions,
      if (r.summary.wentWell.isNotEmpty)
        ReportPanel(
          eyebrow: 'WHAT WENT WELL',
          child: _Bullets(color: kVideoLime, items: r.summary.wentWell),
        ),
      ReportPanel(
        eyebrow: 'NEXT SESSION',
        title: next.isEmpty ? 'Nothing stood out' : '${next.length} thing${next.length == 1 ? '' : 's'} to work on',
        child: next.isEmpty
            ? Text('Keep it up.', style: GoogleFonts.inter(fontSize: 13.5, color: Colors.white70))
            : _Numbered(items: next),
      ),
      ReportCheckGrid(report: r),
      ReportTempoBars(report: r),
      ReportTrendChart(report: r),
      ReportPanel(eyebrow: 'THE NUMBERS', title: 'Rep by rep', child: _RepTable(report: r)),
      _Measured(report: r),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    final parts = blocks(r, actions: actions);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TECHNIQUE ANALYSIS',
              style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: kVideoDim)),
          const SizedBox(height: 4),
          Text(r.exerciseName.isEmpty ? 'Your set' : r.exerciseName,
              style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.w700, height: 1.15, color: Colors.white)),
          const SizedBox(height: 6),
          Text('Filmed with one phone, ${r.repCount} rep${r.repCount == 1 ? '' : 's'} in one set.',
              style: GoogleFonts.inter(fontSize: 13, color: Colors.white70)),
          const SizedBox(height: 16),
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            parts[i],
          ],
        ],
      ),
    );
  }
}

class _Verdict extends StatelessWidget {
  final VideoReport report;
  const _Verdict({required this.report});

  @override
  Widget build(BuildContext context) {
    final color = reportScoreColor(report.setScore);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: 'Verdict  ', style: GoogleFonts.inter(fontWeight: FontWeight.w700, color: color)),
          TextSpan(text: ReportSummaryView.verdict(report)),
        ]),
        key: const Key('verdict'),
        style: GoogleFonts.inter(fontSize: 14.5, height: 1.55, color: Colors.white.withValues(alpha: 0.9)),
      ),
    );
  }
}

class _Numbered extends StatelessWidget {
  final List<String> items;
  const _Numbered({required this.items});

  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: kVideoAmber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('${i + 1}',
                      style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: kVideoAmber)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(items[i],
                      style: GoogleFonts.inter(fontSize: 14, height: 1.45, color: Colors.white.withValues(alpha: 0.88))),
                ),
              ],
            ),
          ),
      ]);
}

class _Measured extends StatelessWidget {
  final VideoReport report;
  const _Measured({required this.report});

  @override
  Widget build(BuildContext context) {
    final r = report;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _Section(
        color: Colors.white24,
        title: 'How it was measured',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in [
              'MediaPipe Pose Landmarker (heavy) found your body in ${r.foundInSetPct}% of the frames in the set, '
                  '33 points on every frame.',
              if (r.isMovement)
                'Joint angles come from the 3D estimate of your body, so where the phone stood matters less. '
                    'The joint that moved most was taken as the working joint.'
              else
                'Angles and positions are measured in the picture. Speed and bar travel are estimates, '
                    'assuming a ${r.armCm} cm arm.',
              'Each check is scored on every rep. A check that fails in most reps is an error; '
                  'one that fails in some is borderline.',
              ...r.summary.notSeen,
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(t, style: GoogleFonts.inter(fontSize: 12.5, height: 1.45, color: Colors.white60)),
              ),
            const SizedBox(height: 4),
            Text(
              'Measured from one phone camera. Treat the numbers as a guide. '
              'General fitness guidance, not medical advice.',
              style: GoogleFonts.inter(fontSize: 11.5, height: 1.4, color: kVideoDim),
            ),
          ],
        ),
      ),
    );
  }
}

/// A titled block with a coloured rule above it.
class _Section extends StatelessWidget {
  final Color color;
  final String title;
  final Widget child;
  const _Section({required this.color, required this.title, required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: 3, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 10),
            Text(title, style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white)),
            const SizedBox(height: 10),
            child,
          ],
        ),
      );
}

class _Bullets extends StatelessWidget {
  final Color color;
  final List<String> items;
  const _Bullets({required this.color, required this.items});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(Icons.check_rounded, size: 16, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(items[i],
                          style: GoogleFonts.inter(fontSize: 13.5, height: 1.45, color: Colors.white.withValues(alpha: 0.85)))),
                ],
              ),
            ),
        ],
      );
}

class _RepTable extends StatelessWidget {
  final VideoReport report;
  const _RepTable({required this.report});

  @override
  Widget build(BuildContext context) {
    TextStyle head() => GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: kVideoDim);
    TextStyle cell() => GoogleFonts.inter(fontSize: 13, color: Colors.white);
    final move = report.isMovement;
    Widget c(String t, TextStyle s, {int flex = 1, TextAlign align = TextAlign.left}) =>
        Expanded(flex: flex, child: Text(t, style: s, textAlign: align));
    return Column(
        children: [
          Row(children: [
            c('REP', head()),
            c('SCORE', head()),
            c(move ? 'DOWN' : 'LOWERING', head(), flex: move ? 1 : 2),
            c(move ? 'UP' : 'PRESS', head()),
            c(move ? 'RANGE' : 'SPEED', head(), flex: 2),
          ]),
          const SizedBox(height: 8),
          for (final r in report.reps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  c('${r.rep}', cell()),
                  Expanded(
                    child: Text('${r.score}',
                        style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: reportScoreColor(r.score))),
                  ),
                  c('${r.loweringS.toStringAsFixed(1)} s', cell(), flex: move ? 1 : 2),
                  c('${r.pressS.toStringAsFixed(1)} s', cell()),
                  c(
                      move
                          ? (r.rangeDeg == null ? '-' : '${r.rangeDeg}°')
                          : (r.speedDropPct > 0
                              ? '${r.peakSpeed.toStringAsFixed(2)}  -${r.speedDropPct}%'
                              : '${r.peakSpeed.toStringAsFixed(2)}  best'),
                      cell(),
                      flex: 2),
                ],
              ),
            ),
        ],
    );
  }
}
