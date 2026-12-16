import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/video/views/video_report_flow.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// A video's report score ("82/100"), tapping through to the report. Shows
/// [orElse] while there is no report for the video, so a list can put its own
/// "Analyse" button or older rating there.
class VideoReportChip extends StatefulWidget {
  final ExerciseVideo video;
  final Widget orElse;
  final VideoReportStorage? storage;

  const VideoReportChip({super.key, required this.video, required this.orElse, this.storage});

  @override
  State<VideoReportChip> createState() => _VideoReportChipState();
}

class _VideoReportChipState extends State<VideoReportChip> {
  VideoReportStorage? _storage;
  int? _score;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? (sl.isRegistered<VideoReportStorage>() ? sl<VideoReportStorage>() : null);
    _storage?.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(VideoReportChip old) {
    super.didUpdateWidget(old);
    if (old.video.id != widget.video.id) _load();
  }

  @override
  void dispose() {
    _storage?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final s = _storage;
    if (s == null) return;
    final stored = await s.read(widget.video.id);
    if (!mounted) return;
    final score = stored?.report.setScore;
    if (score != _score) setState(() => _score = score);
  }

  @override
  Widget build(BuildContext context) {
    final score = _score;
    if (score == null) return widget.orElse;
    final color = reportScoreColor(score);
    return Semantics(
      button: true,
      label: 'Video report, score $score out of 100',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => openReport(context, widget.video, storage: _storage),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.insights_rounded, size: 14, color: color),
              const SizedBox(width: 6),
              Text('$score/100',
                  style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
