import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/profile/views/workout_videos_page.dart';
import 'package:fitness/ui/features/video/views/video_catalog_card.dart';
import 'package:fitness/ui/features/video/views/video_flow.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

const _kCard = Color(0xFF111318);
const _kCard2 = Color(0xFF161B26);
const _kBorder = Color(0xFF1E2330);
const _kLime = Color(0xFFCCFF00);
const _kSub = Color(0x80FFFFFF);

/// The workout videos on this phone, on the Analytics page: the newest few in a
/// strip, and "See all" for the full catalog (which is where deleting them is).
/// Updates itself when a video is saved, analysed or deleted.
class WorkoutVideosCard extends StatefulWidget {
  final ExerciseVideoStorage? storage;

  /// How many videos the strip shows before "See all".
  static const shown = 6;

  const WorkoutVideosCard({super.key, this.storage});

  @override
  State<WorkoutVideosCard> createState() => _WorkoutVideosCardState();
}

class _WorkoutVideosCardState extends State<WorkoutVideosCard> {
  ExerciseVideoStorage? _storage;
  List<ExerciseVideo>? _videos;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? (sl.isRegistered<ExerciseVideoStorage>() ? sl<ExerciseVideoStorage>() : null);
    _storage?.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _storage?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final s = _storage;
    if (s == null) {
      if (mounted) setState(() => _videos = const []);
      return;
    }
    try {
      final all = await s.all();
      if (mounted) setState(() => _videos = all);
    } catch (_) {
      if (mounted) setState(() => _videos = const []);
    }
  }

  void _seeAll() => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => WorkoutVideosPage(storage: _storage)),
      );

  @override
  Widget build(BuildContext context) {
    final videos = _videos;
    final n = videos?.length ?? 0;
    final bytes = videos?.fold<int>(0, (t, v) => t + v.sizeBytes) ?? 0;
    final size = bytes < 1024 * 1024 ? '${(bytes / 1024).round()} KB' : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _kBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _kLime.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _kLime.withValues(alpha: 0.25)),
            ),
            child: const Icon(Icons.videocam_rounded, color: _kLime, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Workout videos',
                  style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
              Text(
                videos == null
                    ? 'On this phone'
                    : n == 0
                        ? 'None yet'
                        : '$n video${n == 1 ? '' : 's'} · $size on this phone',
                style: GoogleFonts.inter(fontSize: 11, color: _kSub),
              ),
            ]),
          ),
          if (n > 0)
            GestureDetector(
              onTap: _seeAll,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: _kLime.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _kLime.withValues(alpha: 0.3)),
                ),
                child: Text('See all',
                    style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: _kLime)),
              ),
            ),
        ]),
        const SizedBox(height: 16),
        if (videos == null)
          const SizedBox(
            height: 120,
            child: Center(
              child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(_kLime)),
            ),
          )
        else if (videos.isEmpty)
          const _Empty()
        else
          SizedBox(
            height: kVideoCatalogCardHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: n > WorkoutVideosCard.shown ? WorkoutVideosCard.shown + 1 : n,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                if (i == WorkoutVideosCard.shown) return _MoreTile(count: n - WorkoutVideosCard.shown, onTap: _seeAll);
                return SizedBox(
                  width: 156,
                  child: VideoCatalogCard(
                    video: videos[i],
                    storage: _storage!,
                    onTap: () => openVideo(context, videos[i]),
                  ),
                );
              },
            ),
          ),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Container(
        height: 120,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: _kCard2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _kLime.withValues(alpha: 0.15)),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.videocam_outlined, size: 32, color: _kLime.withValues(alpha: 0.4)),
          const SizedBox(height: 8),
          Text('Film a set to check your form',
              style: GoogleFonts.poppins(
                  fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.45))),
          const SizedBox(height: 4),
          Text('Record from any exercise. Your videos show up here.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 11, color: Colors.white.withValues(alpha: 0.28))),
        ]),
      );
}

class _MoreTile extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const _MoreTile({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'See all, $count more',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 110,
            decoration: BoxDecoration(
              color: _kCard2,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: _kBorder),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('+$count', style: GoogleFonts.poppins(fontSize: 22, fontWeight: FontWeight.w700, color: _kLime)),
              const SizedBox(height: 4),
              Text('See all', style: GoogleFonts.inter(fontSize: 12, color: _kSub)),
            ]),
          ),
        ),
      );
}
