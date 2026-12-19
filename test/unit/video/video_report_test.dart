import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Map<String, dynamic> _fixture() =>
    jsonDecode(File('test/fixtures/video_report_incline_press.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('VideoReport.tryFromJson', () {
    test('reads what the server really sent for the incline press clip', () {
      final r = VideoReport.tryFromJson(_fixture())!;
      expect(r.setScore, 77);
      expect(r.repCount, 7);
      expect([for (final x in r.reps) x.score], [64, 88, 87, 88, 62, 75, 75]);
      expect(r.best?.rep, r.bestRep);
      expect(r.checks.map((c) => c.key), containsAll(['depth', 'lockout', 'lowering', 'hips', 'feet']));
      expect(r.checks.fold<int>(0, (a, c) => a + c.points), 100);
      expect(r.summary.wentWell, isNotEmpty);
      expect(r.summary.workOn, isNotEmpty);
      expect(r.summary.notSeen.single, contains('Smith'));
      expect(r.video.width, 1200);
      expect(r.video.height, 1280);
      expect(r.armCm, 60);
    });

    test('rep times are inside the report video, in order, so chips can seek', () {
      final r = VideoReport.tryFromJson(_fixture())!;
      for (final x in r.reps) {
        expect(x.startS, lessThan(x.bottomS));
        expect(x.bottomS, lessThan(x.endS));
        expect(x.endS, lessThanOrEqualTo(r.video.durationS));
      }
      expect(r.reps.first.start, Duration(milliseconds: (r.reps.first.startS * 1000).round()));
      expect(r.video.setStartS, lessThan(r.video.setEndS));
    });

    test('a damaged or empty report is skipped, never a crash', () {
      expect(VideoReport.tryFromJson(null), isNull);
      expect(VideoReport.tryFromJson('nope'), isNull);
      expect(VideoReport.tryFromJson({'set_score': 5}), isNull);
      expect(VideoReport.tryFromJson({..._fixture(), 'reps': []}), isNull);
      expect(VideoReport.tryFromJson({..._fixture(), 'video': null}), isNull);
    });

    test('average lowering is the mean of the reps', () {
      final r = VideoReport.tryFromJson(_fixture())!;
      final mean = r.reps.map((x) => x.loweringS).reduce((a, b) => a + b) / r.reps.length;
      expect(r.averageLowering, closeTo(mean, 1e-9));
    });
  });

  test('checks failing in most reps are errors, in some reps borderline', () {
    final r = VideoReport.tryFromJson(_fixture())!;
    final all = {...r.errors.map((c) => c.key), ...r.borderline.map((c) => c.key)};
    expect(r.errors.map((c) => c.key).toSet().intersection(r.borderline.map((c) => c.key).toSet()), isEmpty);
    for (final c in r.checks) {
      final judged = [for (final x in r.reps) x.checkScores[c.key]].whereType<double>();
      final failed = judged.where((v) => v < 0.99).length;
      expect(all.contains(c.key), failed > 0, reason: c.key);
      expect(r.errors.any((e) => e.key == c.key), failed * 2 > judged.length, reason: c.key);
    }
  });

  test('a movement report parses with its range and is marked as movement', () {
    final r = VideoReport.tryFromJson(jsonDecode(File('test/fixtures/video_report_movement_deadlift.json').readAsStringSync()))!;
    expect(r.isMovement, isTrue);
    expect(r.reps, isNotEmpty);
    expect(r.reps.first.rangeDeg, isNotNull);
    expect(VideoReport.tryFromJson(_fixture())!.isMovement, isFalse);
  });

  group('VideoReportService', () {
    test('parses a ready job with its report and links', () {
      final s = VideoReportService.parseStatus({
        'job_id': 'j1',
        'status': 'ready',
        'progress': 1.0,
        'report': _fixture(),
        'video_url': 'https://x/report.mp4',
        'thumb_url': 'https://x/thumb.jpg',
      });
      expect(s.isReady, isTrue);
      expect(s.isFinished, isTrue);
      expect(VideoReport.tryFromJson(s.reportJson), isNotNull);
      expect(s.videoUrl, 'https://x/report.mp4');
    });

    test('parses the place in line and the time estimate while queued', () {
      final s = VideoReportService.parseStatus(
          {'job_id': 'j', 'status': 'queued', 'queue_position': 2, 'eta_s': 185.0});
      expect(s.queuePosition, 2);
      expect(s.etaSeconds, 185);
      final none = VideoReportService.parseStatus({'job_id': 'j', 'status': 'processing'});
      expect(none.queuePosition, isNull);
      expect(none.etaSeconds, isNull);
    });

    test('parses progress and clamps it', () {
      final s = VideoReportService.parseStatus(
          {'job_id': 'j', 'status': 'processing', 'step': 'tracking', 'progress': 1.7, 'detail': '5 of 10 frames'});
      expect(s.progress, 1.0);
      expect(s.step, 'tracking');
      expect(s.detail, '5 of 10 frames');
      expect(s.isFinished, isFalse);
    });

    test('a failed job carries the worker\'s reason', () {
      final s = VideoReportService.parseStatus({
        'job_id': 'j',
        'status': 'failed',
        'error': {
          'code': 'body_not_visible',
          'message': 'm',
          'details': {'found_in_set_pct': 58},
        },
      });
      expect(s.isFailed, isTrue);
      expect(s.error!.failure, VideoReportFailure.bodyNotVisible);
      expect(s.error!.details['found_in_set_pct'], 58);
      expect(s.error!.isAboutTheClip, isTrue);
      expect(s.error!.canRetry, isFalse);
    });

    test('every backend error code maps to a failure', () {
      const expected = {
        'video_report_unavailable': VideoReportFailure.unavailable,
        'lift_not_supported': VideoReportFailure.liftNotSupported,
        'too_large': VideoReportFailure.tooLarge,
        'too_long': VideoReportFailure.tooLong,
        'job_in_progress': VideoReportFailure.busy,
        'queue_full': VideoReportFailure.queueFull,
        'rate_limited': VideoReportFailure.rateLimited,
        'premium_required': VideoReportFailure.notPro,
        'body_not_visible': VideoReportFailure.bodyNotVisible,
        'no_reps': VideoReportFailure.noReps,
        'bad_video': VideoReportFailure.badVideo,
        'could_not_start': VideoReportFailure.couldNotStart,
        'timed_out': VideoReportFailure.workerTimedOut,
        'internal': VideoReportFailure.other,
        'something_new': VideoReportFailure.other,
      };
      expected.forEach((code, failure) {
        expect(VideoReportService.fromCode(code, '').failure, failure, reason: code);
      });
    });

    DioException http(int status, Object? data) => DioException(
          requestOptions: RequestOptions(path: '/x'),
          response: Response(requestOptions: RequestOptions(path: '/x'), statusCode: status, data: data),
          type: DioExceptionType.badResponse,
        );

    test('HTTP errors become the right failure', () {
      final t = VideoReportService.translate;
      expect(t(http(503, {'detail': {'code': 'video_report_unavailable', 'message': 'off'}})).failure,
          VideoReportFailure.unavailable);
      expect(t(http(409, {'detail': {'code': 'job_in_progress', 'message': 'x', 'job_id': 'abc'}})).details['job_id'],
          'abc');
      expect(t(http(401, null)).failure, VideoReportFailure.signedOut);
      expect(t(http(403, null)).failure, VideoReportFailure.notPro);
      expect(t(http(404, null)).failure, VideoReportFailure.unavailable);
      expect(t(http(429, null)).failure, VideoReportFailure.rateLimited);
      expect(t(http(500, null)).failure, VideoReportFailure.other);
      expect(
          t(DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.connectionError)).failure,
          VideoReportFailure.offline);
      expect(
          t(DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.receiveTimeout)).failure,
          VideoReportFailure.timeout);
      expect(t(DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.cancel)).failure,
          VideoReportFailure.cancelled);
    });

    test('every failure says what was underneath, for the logs', () {
      final t = VideoReportService.translate;
      final gateway = t(http(502, '<html>tunnel</html>'));
      expect((gateway.cause, gateway.httpStatus), ('http_502', 502));
      final coded = t(http(409, {'detail': {'code': 'upload_missing', 'message': 'not yet'}}));
      expect((coded.cause, coded.httpStatus), ('upload_missing', 409));
      final dropped =
          t(DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.connectionError));
      expect(dropped.cause, 'connectionError');
      // A socket that died under the request (the app went to the background) is a lost connection.
      final socket = t(DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.unknown,
          error: const SocketException('Broken pipe')));
      expect(socket.failure, VideoReportFailure.offline);
    });

    test('only passing problems are worth sending again', () {
      final t = VideoReportService.translate;
      bool again(VideoReportException e) => e.isTransient;
      expect(again(t(http(502, null))), isTrue);
      expect(again(t(http(503, {'detail': 'Service Unavailable'}))), isTrue);
      expect(again(t(http(409, {'detail': {'code': 'upload_missing', 'message': ''}}))), isTrue);
      expect(again(t(DioException(requestOptions: RequestOptions(path: '/'), type: DioExceptionType.sendTimeout))),
          isTrue);
      expect(again(const VideoReportException(VideoReportFailure.other, '', cause: 'upload:StorageException')), isTrue);

      expect(again(t(http(404, {'detail': {'code': 'not_found', 'message': ''}}))), isFalse);
      expect(again(t(http(409, {'detail': {'code': 'queue_full', 'message': ''}}))), isFalse);
      expect(again(t(http(413, {'detail': {'code': 'too_large', 'message': ''}}))), isFalse);
      expect(again(t(http(429, null))), isFalse);
      // A report the server says failed is not a passing problem with the request.
      expect(again(VideoReportService.fromCode('internal', 'Something went wrong')), isFalse);
      expect(again(VideoReportService.fromCode('no_reps', '')), isFalse);
      expect(again(const VideoReportException(VideoReportFailure.other, 'The video file is missing.')), isFalse);
    });
  });

  group('local development mode', () {
    test('a local target PUTs the clip to the backend with the right headers', () async {
      final seen = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://backend.test'))
        ..httpClientAdapter = _Adapter((o) {
          seen.add(o);
          return ResponseBody.fromString('', 204);
        });
      final service = VideoReportService(dio: dio, download: Dio(), uploader: (_, __) async => fail('not Supabase'));
      final clip = File(p.join(Directory.systemTemp.createTempSync('vr_clip').path, 'c.mp4'))
        ..writeAsBytesSync(List.filled(2048, 7));

      await service.uploadClip(
        const ReportUploadTarget(
          jobId: 'j',
          bucket: 'local',
          signedUrl: '/api/v1/video-report/jobs/j/input',
          path: 'x',
          token: 'local',
          maxBytes: 1 << 20,
          contentType: 'video/mp4',
        ),
        clip,
      );

      expect(seen.single.method, 'PUT');
      expect(seen.single.uri.toString(), 'https://backend.test/api/v1/video-report/jobs/j/input');
      expect(seen.single.headers[Headers.contentLengthHeader], 2048);
      expect(seen.single.contentType, 'video/mp4');
    });

    test('the server is told this app can upload to Google, or it would say reports are off', () async {
      final seen = <Uri>[];
      final service = VideoReportService(
        dio: Dio(BaseOptions(baseUrl: 'https://backend.test'))
          ..httpClientAdapter = _Adapter((o) {
            seen.add(o.uri);
            return ResponseBody.fromString(
              '{"available": true, "job_id": "j", "max_bytes": 1, '
              '"upload": {"bucket": "b", "provider": "gcs", "path": "p", "token": "", "signed_url": "https://g/x", '
              '"headers": {"Content-Type": "video/mp4"}}}',
              200,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }),
        download: Dio(),
      );
      expect((await service.availability('Squat')).available, isTrue);
      final target = await service.createJob(
          exerciseName: 'Squat', sizeBytes: 1, duration: const Duration(seconds: 1));
      expect(seen.map((u) => u.queryParameters['uploads']), ['gcs', 'gcs']);
      expect(target.provider, 'gcs');
      expect(target.headers, {'Content-Type': 'video/mp4'});
    });

    group('a Google target', () {
      const target = ReportUploadTarget(
        jobId: 'j',
        bucket: 'bkt',
        provider: 'gcs',
        signedUrl: 'https://storage.googleapis.com/bkt/u/j/input.mp4?X-Goog-Credential=a%40b%2Fc&X-Goog-Signature=ab',
        headers: {'Content-Type': 'video/mp4', 'x-goog-content-length-range': '0,104857600'},
        path: 'u/j/input.mp4',
        token: '',
        maxBytes: 100 << 20,
        contentType: 'video/mp4',
      );
      File clip() => File(p.join(Directory.systemTemp.createTempSync('vr_gcs').path, 'c.mp4'))
        ..writeAsBytesSync(List.filled(2048, 7));
      VideoReportService service(ResponseBody Function(RequestOptions) google) => VideoReportService(
            dio: Dio(BaseOptions(headers: {'Authorization': 'Bearer user'}))
              ..httpClientAdapter = _Adapter((_) => fail('should not call the backend')),
            download: Dio()..httpClientAdapter = _Adapter(google),
            uploader: (_, __) async => fail('not Supabase'),
          );

      test('gets the clip at the signed address, with the signed headers and no sign-in', () async {
        late RequestOptions seen;
        await service((o) {
          seen = o;
          return ResponseBody.fromString('', 200);
        }).uploadClip(target, clip());
        expect(seen.method, 'PUT');
        expect(seen.uri.toString(), target.signedUrl);
        expect(seen.contentType, 'video/mp4');
        expect(seen.headers['x-goog-content-length-range'], '0,104857600');
        expect(seen.headers[Headers.contentLengthHeader], 2048);
        expect(seen.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      });

      test('a refusal is a failed upload, not a missing Pro plan, and only a passing one is sent again', () async {
        Future<VideoReportException> refused(int status) async {
          try {
            await service((_) => ResponseBody.fromString('<Error/>', status)).uploadClip(target, clip());
          } on VideoReportException catch (e) {
            return e;
          }
          return fail('should have thrown');
        }

        final denied = await refused(403);
        expect(denied.failure, VideoReportFailure.other);
        expect(denied.cause, 'upload:http_403');
        expect(denied.isTransient, isFalse);
        expect((await refused(503)).isTransient, isTrue);
      });

      test('a report link that is no longer good is a failed download', () async {
        final s = service((_) => ResponseBody.fromString('<Error/>', 403));
        await expectLater(
          s.downloadTo(target.signedUrl, File(p.join(Directory.systemTemp.createTempSync('vr_x').path, 'r'))),
          throwsA(isA<VideoReportException>().having((e) => e.cause, 'cause', 'download:http_403')),
        );
      });
    });

    test('a Supabase target goes to the Supabase uploader, not the backend', () async {
      var viaSupabase = false;
      final service = VideoReportService(
        dio: Dio()..httpClientAdapter = _Adapter((_) => fail('should not call the backend')),
        download: Dio(),
        uploader: (t, f) async => viaSupabase = t.bucket == 'video-reports',
      );
      await service.uploadClip(
        const ReportUploadTarget(
            jobId: 'j', bucket: 'video-reports', path: 'u/j/input.mp4', token: 't', maxBytes: 1, contentType: 'video/mp4'),
        File('unused'),
      );
      expect(viaSupabase, isTrue);
    });

    test('a backend path downloads through the backend (with sign-in), a full address does not', () async {
      final backend = <String>[];
      final storage = <String>[];
      final service = VideoReportService(
        dio: Dio(BaseOptions(baseUrl: 'https://backend.test'))
          ..httpClientAdapter = _Adapter((o) {
            backend.add(o.uri.toString());
            return ResponseBody.fromBytes([1, 2, 3], 200, headers: {Headers.contentLengthHeader: ['3']});
          }),
        download: Dio()
          ..httpClientAdapter = _Adapter((o) {
            storage.add(o.uri.toString());
            return ResponseBody.fromBytes([1, 2, 3], 200, headers: {Headers.contentLengthHeader: ['3']});
          }),
      );
      final dir = Directory.systemTemp.createTempSync('vr_dl');
      await service.downloadTo('/api/v1/video-report/jobs/j/files/report.mp4', File(p.join(dir.path, 'a')));
      await service.downloadTo('https://x.supabase.co/signed?token=1', File(p.join(dir.path, 'b')));
      expect(backend, ['https://backend.test/api/v1/video-report/jobs/j/files/report.mp4']);
      expect(storage, ['https://x.supabase.co/signed?token=1']);
    });
  });
}

/// A network adapter that answers from a function, so no real request is made.
class _Adapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions) answer;
  _Adapter(this.answer);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    if (requestStream != null) await requestStream.drain<void>();
    return answer(options);
  }

  @override
  void close({bool force = false}) {}
}
