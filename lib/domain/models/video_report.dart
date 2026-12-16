/// The server-side form report for one clip: every rep measured and scored from
/// the tracked body, plus the rendered video that goes with it.
///
/// Parsed from the backend's report JSON (doc/video_report.md in the backend),
/// stored next to the video file so reopening it is instant and free.
class VideoReport {
  final int version;
  final String lift;
  final String exerciseName;
  final int setScore;
  final int bestRep;
  final List<ReportRep> reps;
  final List<ReportCheck> checks;
  final ReportSummary summary;
  final int foundInSetPct;
  final ReportVideo video;
  final int armCm;

  const VideoReport({
    required this.version,
    required this.lift,
    required this.exerciseName,
    required this.setScore,
    required this.bestRep,
    required this.reps,
    required this.checks,
    required this.summary,
    required this.foundInSetPct,
    required this.video,
    required this.armCm,
  });

  int get repCount => reps.length;

  ReportRep? get best {
    for (final r in reps) {
      if (r.rep == bestRep) return r;
    }
    return null;
  }

  /// `press` reports were built for bench and incline presses; `movement` is the
  /// general report every other lift gets (range, control, balance, footing, rhythm).
  bool get isMovement => lift == 'movement';

  /// Checks that failed in most reps: the thing to fix.
  List<ReportCheck> get errors => _checksFailing((failed, judged) => failed * 2 > judged);

  /// Checks that failed in some reps but not most: worth watching.
  List<ReportCheck> get borderline => _checksFailing((failed, judged) => failed > 0 && failed * 2 <= judged);

  List<ReportCheck> _checksFailing(bool Function(int failed, int judged) test) => [
        for (final c in checks)
          if (() {
            final judged = [for (final r in reps) r.checkScores[c.key]].whereType<double>().toList();
            return judged.isNotEmpty && test(judged.where((v) => v < 0.99).length, judged.length);
          }())
            c,
      ];

  /// Mean peak speed on the way up (press reports), m/s.
  double get averagePeakSpeed =>
      reps.isEmpty ? 0 : reps.map((r) => r.peakSpeed).reduce((a, b) => a + b) / reps.length;

  double get averageLowering =>
      reps.isEmpty ? 0 : reps.map((r) => r.loweringS).reduce((a, b) => a + b) / reps.length;

  /// Null when the JSON is not a report this app understands, so a damaged or
  /// newer-format file is skipped, never a crash.
  static VideoReport? tryFromJson(Object? raw) {
    try {
      if (raw is! Map) return null;
      final m = Map<String, dynamic>.from(raw);
      final reps = [for (final r in (m['reps'] as List)) ReportRep.fromJson(Map<String, dynamic>.from(r as Map))];
      if (reps.isEmpty) return null;
      final quality = (m['quality'] as Map?) ?? const {};
      final est = (m['estimates'] as Map?) ?? const {};
      return VideoReport(
        version: (m['version'] as num?)?.toInt() ?? 1,
        lift: m['lift'] as String? ?? 'press',
        exerciseName: m['exercise_name'] as String? ?? '',
        setScore: (m['set_score'] as num).toInt(),
        bestRep: (m['best_rep'] as num?)?.toInt() ?? reps.first.rep,
        reps: reps,
        checks: [
          for (final c in (m['checks'] as List? ?? const []))
            ReportCheck.fromJson(Map<String, dynamic>.from(c as Map)),
        ],
        summary: ReportSummary.fromJson(Map<String, dynamic>.from((m['summary'] as Map?) ?? const {})),
        foundInSetPct: (quality['found_in_set_pct'] as num?)?.toInt() ?? 100,
        video: ReportVideo.fromJson(Map<String, dynamic>.from(m['video'] as Map)),
        armCm: (est['arm_cm'] as num?)?.toInt() ?? 60,
      );
    } catch (_) {
      return null;
    }
  }
}

class ReportRep {
  final int rep;
  final int score;

  /// Seconds into the **report video**, so a chip can seek straight to it.
  final double startS;
  final double bottomS;
  final double endS;

  final double loweringS;
  final double pauseS;
  final double pressS;
  final double travelCm;
  final double peakSpeed;
  final int speedDropPct;

  /// Movement reports only: how far the working joint moved, in degrees.
  final int? rangeDeg;

  /// Each check's result for this rep, 0 to 1 (1 = passed). Null when the check
  /// could not be judged, such as feet out of the picture.
  final Map<String, double?> checkScores;
  final String cue;

  /// `good`, `watch` or `fix`.
  final String cueLevel;

  const ReportRep({
    required this.rep,
    required this.score,
    required this.startS,
    required this.bottomS,
    required this.endS,
    required this.loweringS,
    required this.pauseS,
    required this.pressS,
    required this.travelCm,
    required this.peakSpeed,
    required this.speedDropPct,
    this.rangeDeg,
    this.checkScores = const {},
    required this.cue,
    required this.cueLevel,
  });

  Duration get start => Duration(milliseconds: (startS * 1000).round());

  factory ReportRep.fromJson(Map<String, dynamic> j) => ReportRep(
        rep: (j['rep'] as num).toInt(),
        score: (j['score'] as num).toInt(),
        startS: (j['start_s'] as num).toDouble(),
        bottomS: (j['bottom_s'] as num).toDouble(),
        endS: (j['end_s'] as num).toDouble(),
        loweringS: (j['lowering_s'] as num).toDouble(),
        pauseS: (j['pause_s'] as num).toDouble(),
        pressS: (j['press_s'] as num).toDouble(),
        travelCm: (j['travel_cm'] as num).toDouble(),
        peakSpeed: (j['peak_speed'] as num).toDouble(),
        speedDropPct: (j['speed_drop_pct'] as num?)?.toInt() ?? 0,
        rangeDeg: (j['range_deg'] as num?)?.toInt(),
        checkScores: {
          for (final e in ((j['checks'] as Map?) ?? const {}).entries)
            '${e.key}': ((e.value as Map?)?['score'] as num?)?.toDouble(),
        },
        cue: j['cue'] as String? ?? '',
        cueLevel: j['cue_level'] as String? ?? 'good',
      );
}

class ReportCheck {
  final String key;
  final String label;
  final int points;
  const ReportCheck({required this.key, required this.label, required this.points});

  factory ReportCheck.fromJson(Map<String, dynamic> j) => ReportCheck(
        key: j['key'] as String,
        label: j['label'] as String,
        points: (j['points'] as num).toInt(),
      );
}

class ReportSummary {
  final List<String> wentWell;
  final List<String> workOn;
  final List<String> notSeen;
  const ReportSummary({this.wentWell = const [], this.workOn = const [], this.notSeen = const []});

  static List<String> _list(Object? v) => [for (final s in (v as List? ?? const [])) '$s'];

  factory ReportSummary.fromJson(Map<String, dynamic> j) => ReportSummary(
        wentWell: _list(j['went_well']),
        workOn: _list(j['work_on']),
        notSeen: _list(j['not_seen']),
      );
}

class ReportVideo {
  final int width;
  final int height;
  final double durationS;
  final double setStartS;
  final double setEndS;
  const ReportVideo({
    required this.width,
    required this.height,
    required this.durationS,
    required this.setStartS,
    required this.setEndS,
  });

  double get aspectRatio => height == 0 ? 1 : width / height;

  factory ReportVideo.fromJson(Map<String, dynamic> j) => ReportVideo(
        width: (j['width'] as num).toInt(),
        height: (j['height'] as num).toInt(),
        durationS: (j['duration_s'] as num).toDouble(),
        setStartS: (j['set_start_s'] as num?)?.toDouble() ?? 0,
        setEndS: (j['set_end_s'] as num?)?.toDouble() ?? 0,
      );
}

/// Why a report was not produced. [code] strings match the backend's.
enum VideoReportFailure {
  offline,
  timeout,
  monthlyCap,
  rateLimited,
  signedOut,
  notPro,

  /// Not switched on at the server yet (no worker deployed).
  unavailable,
  liftNotSupported,
  tooLarge,
  tooLong,

  /// Another report is already running for this account (servers before the queue).
  busy,

  /// This account already has the most reports on the way that the server allows.
  queueFull,

  /// The worker ran but could not see a set: [VideoReportException.details] says why.
  bodyNotVisible,
  noReps,
  badVideo,
  couldNotStart,
  workerTimedOut,
  cancelled,
  other,
}

class VideoReportException implements Exception {
  final VideoReportFailure failure;
  final String message;
  final Map<String, dynamic> details;
  final int? used;
  final int? cap;

  /// For the logs: a fixed label for what went wrong underneath, such as the
  /// server's error code, `connectionError` or `http_502`. Never user content.
  final String? cause;

  /// The HTTP status the server (or the tunnel in front of it) answered, if any.
  final int? httpStatus;

  const VideoReportException(this.failure, this.message,
      {this.details = const {}, this.used, this.cap, this.cause, this.httpStatus});

  VideoReportException withCause({String? cause, int? httpStatus}) => VideoReportException(failure, message,
      details: details, used: used, cap: cap, cause: cause ?? this.cause, httpStatus: httpStatus ?? this.httpStatus);

  /// A passing problem with the connection or the server, worth trying the same
  /// request again in a moment: the phone lost signal, the app was sent to the
  /// background mid-request, the tunnel or server answered 5xx, or storage had
  /// not caught up with an upload yet.
  bool get isTransient => switch (failure) {
        VideoReportFailure.offline || VideoReportFailure.timeout => true,
        // No status: only a request that broke underneath (not a report the
        // server says failed, which carries its code and no status).
        VideoReportFailure.other => httpStatus == null
            ? (cause == 'unknown' || (cause?.startsWith('upload:') ?? false))
            : (httpStatus! >= 500 || cause == 'upload_missing'),
        _ => false,
      };

  /// Retrying the same clip could plausibly work.
  bool get canRetry => switch (failure) {
        VideoReportFailure.offline ||
        VideoReportFailure.timeout ||
        VideoReportFailure.rateLimited ||
        VideoReportFailure.couldNotStart ||
        VideoReportFailure.workerTimedOut ||
        VideoReportFailure.other =>
          true,
        _ => false,
      };

  /// Fixed label for analytics, no detail in it.
  String get reason => failure.name;

  /// A failure the clip caused (so another take is the fix), as opposed to a
  /// problem with the connection or the server.
  bool get isAboutTheClip => switch (failure) {
        VideoReportFailure.bodyNotVisible ||
        VideoReportFailure.noReps ||
        VideoReportFailure.badVideo ||
        VideoReportFailure.tooLarge ||
        VideoReportFailure.tooLong =>
          true,
        _ => false,
      };

  @override
  String toString() => 'VideoReportException(${failure.name}): $message';
}

/// What the backend says about one job.
class ReportJobStatus {
  final String jobId;

  /// `awaiting_upload`, `queued`, `processing`, `ready` or `failed`.
  final String status;
  final String? step;
  final double progress;
  final String detail;
  final VideoReportException? error;
  final Map<String, dynamic>? reportJson;
  final String? videoUrl;
  final String? thumbUrl;

  /// While queued on the server: 1 = next to start. Null once it is being made.
  final int? queuePosition;

  /// The server's estimate of the seconds until the report is ready. Null if unknown.
  final int? etaSeconds;

  const ReportJobStatus({
    required this.jobId,
    required this.status,
    this.step,
    this.progress = 0,
    this.detail = '',
    this.error,
    this.reportJson,
    this.videoUrl,
    this.thumbUrl,
    this.queuePosition,
    this.etaSeconds,
  });

  bool get isReady => status == 'ready';
  bool get isFailed => status == 'failed';
  bool get isFinished => isReady || isFailed;
}
