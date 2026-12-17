import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/data/services/video/video_report_notifier.dart';
import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/domain/models/exercise_video.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_report_alert.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:fitness/ui/features/video/views/video_report_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../unit/notifications/fakes.dart';

VideoReport _report() => VideoReport.tryFromJson(
    jsonDecode(File('test/fixtures/video_report_incline_press.json').readAsStringSync()) as Map<String, dynamic>)!;

final _video = ExerciseVideo(
  id: 'v1',
  recordedAt: DateTime(2026, 12, 14),
  durationMs: 40000,
  sizeBytes: 1000,
  exerciseName: 'Incline Smith Press',
  exerciseKey: 'incline smith press',
  muscles: const ['chest'],
  filePath: '/x/v1.mp4',
  thumbnailPath: '/x/v1.jpg',
);

class _Videos extends ExerciseVideoStorage {
  final Map<String, ExerciseVideo> byIds;
  _Videos(this.byIds) : super(documents: () async => Directory.systemTemp);

  @override
  Future<ExerciseVideo?> byId(String id) async => byIds[id];
}

/// A runner whose finished reports the test announces itself.
class _Runner extends VideoReportRunner {
  final controller = StreamController<ReportJob>.broadcast();
  final started = <String>[];

  _Runner(ExerciseVideoStorage videos)
      : super(
          videos: videos,
          storage: VideoReportStorage(documents: () async => Directory.systemTemp),
          service: VideoReportService(dio: Dio(), download: Dio(), uploader: (_, __) async {}),
        );

  @override
  Stream<ReportJob> get finished => controller.stream;

  @override
  ReportJob start(ExerciseVideo video) {
    started.add(video.id);
    return ReportJob.seeded(video.id, exerciseName: video.exerciseName);
  }

  final resumedHow = <String>[];

  @override
  Future<ReportJob?> resume({String how = 'launch'}) async {
    resumedHow.add(how);
    return null;
  }
}

class _Notifier extends VideoReportNotifier {
  final shown = <String>[];

  @override
  Future<void> show({required String videoId, required String title, required String body}) async =>
      shown.add('$title | $body');
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('the ready dialog', () {
    testWidgets('shows the score, the reps and the thing to work on; View report pops true', (t) async {
      final report = _report();
      bool? result;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(
                context: context,
                builder: (_) => ReportReadyDialog(exerciseName: 'Incline Smith Press', report: report)),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();

      expect(find.text('Your Incline Smith Press report is ready'), findsOneWidget);
      expect(find.text('${report.setScore}'), findsOneWidget);
      expect(find.text('${report.repCount} reps · set score ${report.setScore}/100'), findsOneWidget);
      expect(find.text('rep 1'), findsOneWidget);
      if (report.summary.workOn.isNotEmpty) expect(find.text(report.summary.workOn.first), findsOneWidget);

      await t.tap(find.text('View report'));
      await t.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('without the report in hand it still says it is ready', (t) async {
      await t.pumpWidget(const MaterialApp(home: ReportReadyDialog(exerciseName: 'Squat')));
      expect(find.text('Your Squat report is ready'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
    });
  });

  group('the failed dialog', () {
    testWidgets('a clip problem offers how to film, and says it did not count', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: ReportFailedDialog(
          exerciseName: 'Squat',
          error: VideoReportException(VideoReportFailure.bodyNotVisible, '', details: {'found_pct': 40}),
        ),
      ));
      expect(find.text("We couldn't make your Squat report"), findsOneWidget);
      expect(find.textContaining('40%'), findsOneWidget);
      expect(find.text('How to film'), findsOneWidget);
      expect(find.textContaining('did not count'), findsOneWidget);
    });

    testWidgets('a server problem offers Try again', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: ReportFailedDialog(
            exerciseName: 'Squat', error: VideoReportException(VideoReportFailure.workerTimedOut, '')),
      ));
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('VideoReportAlerts', () {
    late _Runner runner;
    late _Notifier notifier;
    late GlobalKey<NavigatorState> key;
    late VideoReportAlerts alerts;
    late NotificationCenter inbox;
    var allowed = true;

    Future<void> pumpApp(WidgetTester t) async {
      runner = _Runner(_Videos({'v1': _video}));
      notifier = _Notifier();
      key = GlobalKey<NavigatorState>();
      allowed = true;
      inbox = NotificationCenter(store: MemoryStore(), cloud: FakeCloud(), alerts: FakeAlerts());
      addTearDown(inbox.dispose);
      alerts = VideoReportAlerts(
        runner: runner,
        navigatorKey: key,
        videos: runner.videos,
        notifier: notifier,
        reports: runner.storage,
        inbox: inbox,
        canShow: () => allowed,
        retryEvery: const Duration(milliseconds: 100),
      )..start();
      addTearDown(alerts.stop);
      await t.pumpWidget(MaterialApp(navigatorKey: key, home: const Scaffold(body: Text('Home'))));
    }

    ReportJob done({bool watched = false}) => ReportJob.seeded('v1',
        exerciseName: 'Incline Smith Press', phase: ReportPhase.done, report: _report())
      ..watched = watched;

    testWidgets('shows the dialog over whatever screen is open', (t) async {
      await pumpApp(t);
      runner.controller.add(done());
      await t.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Your Incline Smith Press report is ready'), findsOneWidget);
      expect(notifier.shown, isEmpty); // the app is open: no phone notification
    });

    testWidgets('a finished report goes in the inbox, opening the report', (t) async {
      await pumpApp(t);
      runner.controller.add(done());
      await t.pumpAndSettle();
      final n = inbox.items.single;
      expect(n.kind, NotificationKind.report);
      expect(n.title, 'Your Incline Smith Press report is ready');
      expect(n.action, 'report:v1');
      expect(n.read, isFalse);
    });

    testWidgets('one watched as it finished goes in the inbox already read', (t) async {
      await pumpApp(t);
      runner.controller.add(done(watched: true));
      await t.pumpAndSettle();
      expect(inbox.items.single.read, isTrue);
      expect(inbox.unread, 0);
    });

    testWidgets('a failed report goes in the inbox, opening the videos', (t) async {
      await pumpApp(t);
      runner.controller.add(ReportJob.seeded('v1',
          exerciseName: 'Incline Smith Press',
          phase: ReportPhase.failed,
          error: const VideoReportException(VideoReportFailure.other, 'x')));
      await t.pumpAndSettle();
      expect(inbox.items.single.title, "We couldn't make your Incline Smith Press report");
      expect(inbox.items.single.action, '/workout-videos');
    });

    testWidgets('leaves a report alone while its own screen is showing it', (t) async {
      await pumpApp(t);
      runner.controller.add(done(watched: true));
      await t.pumpAndSettle();
      expect(find.byType(ReportReadyDialog), findsNothing);
    });

    testWidgets('waits until the user is past sign-in', (t) async {
      await pumpApp(t);
      allowed = false;
      runner.controller.add(done());
      await t.pumpAndSettle();
      expect(find.byType(ReportReadyDialog), findsNothing);

      allowed = true;
      await t.pump(const Duration(milliseconds: 150));
      await t.pumpAndSettle();
      expect(find.byType(ReportReadyDialog), findsOneWidget);
    });

    testWidgets('two finished reports show one after the other', (t) async {
      await pumpApp(t);
      runner.controller
        ..add(done())
        ..add(ReportJob.seeded('v1',
            exerciseName: 'Incline Smith Press',
            phase: ReportPhase.failed,
            error: const VideoReportException(VideoReportFailure.noReps, '')));
      await t.pumpAndSettle();
      expect(find.byType(ReportReadyDialog), findsOneWidget);
      expect(find.byType(ReportFailedDialog), findsNothing);

      await t.tap(find.text('Later'));
      await t.pumpAndSettle();
      expect(find.byType(ReportFailedDialog), findsOneWidget);
    });

    testWidgets('View report opens the report page', (t) async {
      await pumpApp(t);
      runner.controller.add(done());
      await t.pumpAndSettle();
      await t.tap(find.text('View report'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(ReportReadyDialog), findsNothing);
      expect(find.byType(VideoReportPage), findsOneWidget);
    });

    testWidgets('a server failure can be tried again from the dialog', (t) async {
      await pumpApp(t);
      runner.controller.add(ReportJob.seeded('v1',
          exerciseName: 'Incline Smith Press',
          phase: ReportPhase.failed,
          error: const VideoReportException(VideoReportFailure.workerTimedOut, '')));
      await t.pumpAndSettle();
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(runner.started, ['v1']);
    });

    testWidgets('in the background: a phone notification now, the dialog when the app is back', (t) async {
      await pumpApp(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      runner.controller.add(done());
      await t.pump();
      await t.pump();
      expect(notifier.shown.single, startsWith('Your Incline Smith Press report is ready |'));
      expect(find.byType(ReportReadyDialog), findsNothing);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byType(ReportReadyDialog), findsOneWidget);
      // and reports that lost their connection while away carry on
      expect(runner.resumedHow, ['foreground']);
    });
  });

  group('queue wording', () {
    test('place in line', () {
      expect(queueLabel(null), 'Next in line');
      expect(queueLabel(1), 'Next in line');
      expect(queueLabel(2), 'In line, 2nd');
      expect(queueLabel(3), 'In line, 3rd');
    });

    test('time left', () {
      final now = DateTime(2026, 12, 14, 18, 0);
      expect(etaLabel(null, now: now), isNull);
      expect(etaLabel(now.add(const Duration(seconds: 40)), now: now), 'Under a minute');
      expect(etaLabel(now.add(const Duration(seconds: 170)), now: now), '~3 min');
    });

    testWidgets('the sheet shows the place in line, the time left and Keep using BeFit', (t) async {
      final job = ReportJob.seeded('v',
          phase: ReportPhase.queued, queuePosition: 2, readyAt: DateTime.now().add(const Duration(minutes: 3)));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: ReportProgressView(job: job, onCancel: () {})))));
      expect(find.text('In line, 2nd'), findsOneWidget);
      expect(find.textContaining('~3 min'), findsOneWidget);
      expect(find.textContaining('One report is being made before yours.'), findsOneWidget);
      expect(find.text('Keep using BeFit'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });
  });
}
