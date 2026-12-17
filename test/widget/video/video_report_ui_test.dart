import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_tools.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_report_chip.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:fitness/ui/features/video/views/video_report_sheets.dart';
import 'package:fitness/ui/features/video/views/video_report_visuals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../../support/synthetic_clip.dart';

Map<String, dynamic> _json() =>
    jsonDecode(File('test/fixtures/video_report_incline_press.json').readAsStringSync()) as Map<String, dynamic>;

VideoReport _report() => VideoReport.tryFromJson(_json())!;

/// A video platform that records what the player is told, so the test can check
/// that tapping a rep chip really seeks there.
class _FakePlayer extends VideoPlayerPlatform with MockPlatformInterfaceMixin {
  final seeks = <Duration>[];
  var playing = false;
  final speeds = <double>[];
  Duration position = Duration.zero;
  final _events = StreamController<VideoEvent>.broadcast();

  @override
  Future<void> init() async {}
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<int?> create(DataSource dataSource) async => 1;
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    scheduleMicrotask(() => _events.add(VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 28),
          size: const Size(1200, 1280),
        )));
    return _events.stream;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> play(int playerId) async => playing = true;
  @override
  Future<void> pause(int playerId) async => playing = false;
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> seekTo(int playerId, Duration p) async {
    seeks.add(p);
    position = p;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async => speeds.add(speed);
  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Widget buildView(int playerId) => const SizedBox.expand();
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

/// Storage with no file IO: real IO needs real time, which a widget test's fake
/// clock does not give, and which lets the font loader run and fail.
class _MemoryReports extends VideoReportStorage {
  final Map<String, StoredReport> held = {};
  final deleted = <String>[];

  @override
  Future<StoredReport?> read(String videoId) async => held[videoId];
  @override
  Future<bool> has(String videoId) async => held.containsKey(videoId);
  @override
  Future<void> delete(String videoId) async {
    deleted.add(videoId);
    held.remove(videoId);
    notifyListeners();
  }
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('report chip', () {
    final video = ExerciseVideo(
      id: 'v1', recordedAt: DateTime(2026, 12, 12), durationMs: 60000, sizeBytes: 1, exerciseName: 'Conventional Deadlift',
      exerciseKey: 'deadlift', muscles: const [], filePath: 'v.mp4', thumbnailPath: 't.jpg',
    );

    testWidgets('shows the fallback until a report exists, then the score', (t) async {
      final storage = _MemoryReports();
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: VideoReportChip(video: video, storage: storage, orElse: const Text('Analyse'))),
      ));
      await t.pump();
      expect(find.text('Analyse'), findsOneWidget);

      storage.held['v1'] = StoredReport(report: _report(), video: File('report.mp4'));
      storage.notifyListeners();
      await t.pump();
      await t.pump();
      expect(find.text('Analyse'), findsNothing);
      expect(find.text('${_report().setScore}/100'), findsOneWidget);
    });
  });

  group('progress', () {
    test('stages follow the server step', () {
      ReportStage s(ReportPhase p, [String? step]) => stageOf(ReportJob.seeded('v', phase: p, step: step));
      expect(s(ReportPhase.preparing), ReportStage.upload);
      expect(s(ReportPhase.uploading), ReportStage.upload);
      expect(s(ReportPhase.processing, 'tracking'), ReportStage.tracking);
      expect(s(ReportPhase.processing, 'measuring'), ReportStage.measuring);
      expect(s(ReportPhase.processing, 'scoring'), ReportStage.measuring);
      expect(s(ReportPhase.processing, 'rendering'), ReportStage.drawing);
      expect(s(ReportPhase.processing, 'uploading'), ReportStage.drawing);
      expect(s(ReportPhase.downloading), ReportStage.drawing);
    });

    testWidgets('shows the stage, the percent and the worker\'s own detail', (t) async {
      final job = ReportJob.seeded('v',
          phase: ReportPhase.processing, step: 'tracking', progress: 0.43, detail: '312 of 720 frames');
      await t.pumpWidget(_host(ReportProgressView(job: job, onCancel: () {})));
      expect(find.text('Tracking your body'), findsWidgets);
      expect(find.text('43%'), findsOneWidget);
      expect(find.text('312 of 720 frames'), findsOneWidget);
      expect(find.text('Sent'), findsOneWidget);

      job.debugSet(step: 'rendering', progress: 0.9, detail: '');
      await t.pump();
      expect(find.text('90%'), findsOneWidget);
      expect(find.text('Drawing your video report'), findsOneWidget);
    });

    testWidgets('while sending, there is no percentage to show', (t) async {
      final job = ReportJob.seeded('v', phase: ReportPhase.uploading);
      await t.pumpWidget(_host(ReportProgressView(job: job, onCancel: () {})));
      expect(find.text('Sending your clip'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('says so when it picked up a report after the app was closed', (t) async {
      final job = ReportJob.seeded('v', phase: ReportPhase.processing, resumed: true);
      await t.pumpWidget(_host(ReportProgressView(job: job, onCancel: () {})));
      expect(find.textContaining('Picked up where it left off'), findsOneWidget);
    });

    testWidgets('Cancel report calls back', (t) async {
      var cancelled = false;
      final job = ReportJob.seeded('v', phase: ReportPhase.processing);
      await t.pumpWidget(_host(ReportProgressView(job: job, onCancel: () => cancelled = true)));
      await t.ensureVisible(find.text('Cancel report'));
      await t.tap(find.text('Cancel report'));
      expect(cancelled, isTrue);
    });
  });

  group('failure wording', () {
    test('a body that was not seen says how much was, and every failure has words', () {
      const e = VideoReportException(VideoReportFailure.bodyNotVisible, 'x', details: {'found_pct': 58});
      expect(reportFailureTitle(e), 'We could not see you well enough');
      expect(reportFailureBody(e), contains('58%'));
      for (final f in VideoReportFailure.values) {
        final ex = VideoReportException(f, '');
        expect(reportFailureTitle(ex), isNotEmpty, reason: f.name);
        expect(reportFailureBody(ex), isNotEmpty, reason: f.name);
      }
    });

    Future<FailureAction?> show(WidgetTester t, VideoReportException e, String tap) async {
      FailureAction? got;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => got = await showReportFailureSheet(context, e),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(tap));
      await t.tap(find.text(tap));
      await t.pumpAndSettle();
      return got;
    }

    testWidgets('a clip problem says how to film it, that it did not count, and offers the quick check', (t) async {
      const e = VideoReportException(VideoReportFailure.noReps, 'x');
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showReportFailureSheet(context, e), child: const Text('open')),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('SET UP THE PHONE LIKE THIS'), findsOneWidget);
      expect(find.text('Record again'), findsOneWidget);
      expect(find.text('Try a quick check instead'), findsOneWidget);
      expect(find.text('This did not count towards your 10 reports.'), findsOneWidget);
    });

    testWidgets('the quick check button returns that action', (t) async {
      final got = await show(t, const VideoReportException(VideoReportFailure.noReps, 'x'), 'Try a quick check instead');
      expect(got, FailureAction.quickCheck);
    });

    testWidgets('a connection problem offers Try again, not "record again"', (t) async {
      final got = await show(t, const VideoReportException(VideoReportFailure.offline, 'x'), 'Try again');
      expect(got, FailureAction.retry);
    });

    testWidgets('running out of reports does not promise it did not count', (t) async {
      const e = VideoReportException(VideoReportFailure.monthlyCap, 'x', used: 10, cap: 10);
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showReportFailureSheet(context, e), child: const Text('open')),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.textContaining('did not count'), findsNothing);
      expect(find.text('Use the quick check'), findsOneWidget);
    });
  });

  group('summary', () {
    testWidgets('reads like a technique sheet: gauge, verdict, every check, tempo, how it was measured', (t) async {
      final r = _report();
      await t.pumpWidget(_host(ReportSummaryView(report: r)));
      await t.pumpAndSettle(); // the score counts up and the sections draw in
      expect(find.text('TECHNIQUE ANALYSIS'), findsOneWidget);
      expect(find.byKey(const Key('set-score')), findsOneWidget);
      expect(find.text('77'), findsOneWidget);
      expect(find.bySemanticsLabel('Set score 77 out of 100'), findsOneWidget);
      expect(find.text('A good base'), findsOneWidget);
      expect(find.byKey(const Key('verdict')), findsOneWidget);
      expect(find.text('WHAT WENT WELL'), findsOneWidget);
      for (final line in r.summary.wentWell) {
        expect(find.text(line), findsOneWidget);
      }
      expect(find.text('NEXT SESSION', skipOffstage: false), findsOneWidget);
      expect(find.text('Where the points went', skipOffstage: false), findsOneWidget);
      for (final c in r.checks) {
        expect(find.text(c.label, skipOffstage: false), findsOneWidget);
      }
      expect(find.text('How each rep was timed', skipOffstage: false), findsOneWidget);
      expect(find.text('Peak speed up, rep by rep', skipOffstage: false), findsOneWidget);
      expect(find.text('Rep by rep', skipOffstage: false), findsOneWidget);
      expect(find.text('How it was measured', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('assuming a 60 cm arm', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('not medical advice', skipOffstage: false), findsOneWidget);
    });

    testWidgets('with reduce motion on, everything is at its final value straight away', (t) async {
      final r = _report();
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(body: SingleChildScrollView(child: ReportSummaryView(report: r))),
        ),
      ));
      expect(find.text('77'), findsOneWidget);
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('the grid colours each check by how the rep did', (t) async {
      expect(ReportCheckGrid.cellColor(1.0), const Color(0xFFCCFF00));
      expect(ReportCheckGrid.cellColor(0.7), const Color(0xFFFFAA00));
      expect(ReportCheckGrid.cellColor(0.2), const Color(0xFFFF6B6B));
      expect(ReportCheckGrid.cellColor(null), Colors.transparent);
    });

    testWidgets('a movement report talks about range and 3D angles, not bar speed', (t) async {
      final r = VideoReport.tryFromJson(
          jsonDecode(File('test/fixtures/video_report_movement_deadlift.json').readAsStringSync()))!;
      await t.pumpWidget(_host(ReportSummaryView(report: r)));
      await t.pumpAndSettle();
      expect(find.text('General movement check'), findsOneWidget);
      expect(find.text('Range used, rep by rep', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('m/s', skipOffstage: false), findsNothing);
      expect(find.textContaining('3D estimate', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('cm arm', skipOffstage: false), findsNothing);
      expect(find.text('DOWN', skipOffstage: false), findsOneWidget);
    });

    test('the verdict names the main error and the borderline checks', () {
      final r = _report();
      final v = ReportSummaryView.verdict(r);
      expect(v, startsWith(r.setScore >= 85 ? 'Solid' : (r.setScore >= 70 ? 'A good base' : 'This set needs work')));
      for (final c in r.errors) {
        expect(v.toLowerCase(), contains(c.label.toLowerCase()));
      }
    });

    test('score colours match the video\'s bands', () {
      expect(reportScoreColor(90), const Color(0xFFCCFF00));
      expect(reportScoreColor(85), const Color(0xFFCCFF00));
      expect(reportScoreColor(77), const Color(0xFFFFAA00));
      expect(reportScoreColor(70), const Color(0xFFFFAA00));
      expect(reportScoreColor(62), const Color(0xFFFF6B6B));
    });

    testWidgets('a bar per rep, tapping one hands back that rep', (t) async {
      final r = _report();
      ReportRep? tapped;
      await t.pumpWidget(_host(ReportRepBars(reps: r.reps, current: 4, onTap: (x) => tapped = x)));
      await t.pumpAndSettle();
      expect(find.text('Rep 1'), findsOneWidget);
      expect(find.text('64'), findsOneWidget);
      expect(find.bySemanticsLabel('Rep 1, score 64'), findsOneWidget);
      await t.tap(find.text('Rep 2'));
      expect(tapped?.rep, 2);
    });
  });

  group('report page', () {
    late _MemoryReports storage;
    late _FakePlayer player;
    late VideoPlayerPlatform previous;

    setUp(() {
      previous = VideoPlayerPlatform.instance;
      player = _FakePlayer();
      VideoPlayerPlatform.instance = player;
      storage = _MemoryReports()..held['v1'] = StoredReport(report: _report(), video: File('report.mp4'));
    });

    tearDown(() => VideoPlayerPlatform.instance = previous);

    // A phone-sized screen: the report video is nearly square, so on the test
    // default (800x600) the controls and summary would sit off-screen.
    void phone(WidgetTester t) {
      t.view.physicalSize = const Size(390 * 3, 844 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    late FakeVideoTools tools;
    late List<ShareParams> shared;

    Future<void> open(WidgetTester t, {String id = 'v1', String title = 'Incline Smith Press'}) async {
      phone(t);
      tools = FakeVideoTools();
      shared = [];
      await t.pumpWidget(MaterialApp(
        home: VideoReportPage(
          videoId: id,
          title: title,
          storage: storage,
          tools: tools,
          shareFiles: (p) async => shared.add(p),
        ),
      ));
      await t.pump();
      await t.pump();
    }

    testWidgets('opens on the set, and a rep chip jumps to that rep and plays', (t) async {
      await open(t);
      final r = _report();
      expect(find.text('Incline Smith Press'), findsWidgets); // header and the sheet's title
      expect(find.text('Video report'), findsOneWidget);
      expect(find.byKey(const Key('set-score')), findsOneWidget);
      // opened on the set, not the walk-up
      expect(player.seeks.first, Duration(milliseconds: (r.video.setStartS * 1000).round()));

      await t.tap(find.text('Rep 3'));
      await t.pump();
      expect(player.seeks.last, r.reps[2].start);
      expect(player.playing, isTrue);
    });

    testWidgets('slow motion buttons change the playback speed', (t) async {
      await open(t);
      await t.tap(find.text('Rep 1')); // the player applies speed while playing
      await t.pump();
      await t.tap(find.text('0.25×'));
      await t.pump();
      expect(player.speeds.last, 0.25);
    });

    testWidgets('a report that is gone from the phone says so instead of crashing', (t) async {
      await open(t, id: 'nope');
      expect(find.textContaining("isn't on this phone any more"), findsOneWidget);
    });

    testWidgets('Delete this report asks first, and deleting removes it from the phone', (t) async {
      await open(t);
      await t.scrollUntilVisible(find.text('Delete this report'), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Delete this report'));
      await t.pumpAndSettle();
      expect(find.text('Delete this report?'), findsOneWidget);
      await t.tap(find.text('Keep'));
      await t.pumpAndSettle();
      expect(storage.deleted, isEmpty);

      await t.tap(find.text('Delete this report'));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(storage.deleted, ['v1']);
    });

    Future<void> openDownloads(WidgetTester t) async {
      await t.tap(find.byTooltip('Download'));
      await t.pumpAndSettle();
      expect(find.text('Save video to Photos'), findsOneWidget);
      expect(find.text('Download report as PDF'), findsOneWidget);
      expect(find.text('Share video'), findsOneWidget);
    }

    testWidgets('Download, Save video to Photos puts the report video in Photos', (t) async {
      await open(t);
      await openDownloads(t);
      await t.tap(find.text('Save video to Photos'));
      await t.pumpAndSettle();
      expect(tools.savedToPhotos, ['report.mp4']);
      expect(find.text('Saved to Photos'), findsOneWidget);
      expect(shared, isEmpty);
    });

    testWidgets('no Photos access says where to allow it', (t) async {
      await open(t);
      tools.saveError = const VideoToolsException('denied', 'no');
      await openDownloads(t);
      await t.tap(find.text('Save video to Photos'));
      await t.pumpAndSettle();
      expect(find.textContaining('Allow it in Settings'), findsOneWidget);
    });

    testWidgets('where Photos cannot be reached, the video goes to the share sheet instead', (t) async {
      await open(t);
      tools.saveError = const VideoToolsUnavailable();
      await openDownloads(t);
      await t.tap(find.text('Save video to Photos'));
      await t.pumpAndSettle();
      expect(shared.single.files!.single.path, 'report.mp4');
    });

    testWidgets('Share video hands the video to the share sheet', (t) async {
      await open(t);
      await openDownloads(t);
      await t.tap(find.text('Share video'));
      await t.pumpAndSettle();
      expect(shared.single.files!.single.mimeType, 'video/mp4');
    });

    testWidgets('Save video and PDF report sit under the verdict', (t) async {
      await open(t);
      await t.ensureVisible(find.text('Save video'));
      await t.pumpAndSettle();
      expect(find.text('PDF report'), findsOneWidget);
      await t.tap(find.text('Save video'));
      await t.pumpAndSettle();
      expect(tools.savedToPhotos, ['report.mp4']);
    });
  });
}
