import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Headers, MultipartFile;

/// Where to upload a clip, as the backend hands it out.
class ReportUploadTarget {
  final String jobId;

  /// `local` when the backend takes the clip itself (development only); otherwise
  /// the storage bucket to upload to.
  final String bucket;

  /// Whose storage it is: `gcs` (Google Cloud Storage), `supabase` or `local`.
  final String provider;

  /// For `gcs`: the address to PUT the clip to. For `local`: the backend path.
  final String signedUrl;

  /// For `gcs`: signed into the address, so they must be sent exactly as given.
  final Map<String, String> headers;
  final String path;
  final String token;
  final int maxBytes;
  final String contentType;
  const ReportUploadTarget({
    required this.jobId,
    required this.bucket,
    this.provider = 'supabase',
    this.signedUrl = '',
    this.headers = const {},
    required this.path,
    required this.token,
    required this.maxBytes,
    required this.contentType,
  });
}

/// Whether the server can make a report for an exercise right now.
class ReportAvailability {
  final bool available;

  /// `disabled` (no worker deployed) or `lift_not_supported`.
  final String? reason;
  final int maxBytes;
  final int maxSeconds;
  const ReportAvailability({
    required this.available,
    this.reason,
    required this.maxBytes,
    required this.maxSeconds,
  });
}

/// Puts a file at a signed Supabase Storage address. A function so tests can
/// replace it, and so the Supabase client is not needed to test the runner.
typedef ClipUploader = Future<void> Function(ReportUploadTarget target, File file);

/// Talks to `/api/v1/video-report` and downloads the finished report.
///
/// The clip goes straight to storage (it can be 100 MB, over what the API takes in
/// one request); the API only validates, starts the worker and reports status.
class VideoReportService {
  final Dio _dio;
  final Dio _download;
  final ClipUploader _upload;

  VideoReportService({Dio? dio, Dio? download, ClipUploader? uploader})
      : _dio = dio ?? _defaultDio(),
        _download = download ?? Dio(BaseOptions(receiveTimeout: const Duration(minutes: 3))),
        _upload = uploader ?? _supabaseUpload;

  /// Tells the server this app can upload to Google Cloud Storage. Without it the
  /// server says reports are off: the first app to have them (1.0.2, build 16) cannot.
  static const _uploads = {'uploads': 'gcs'};

  static Dio _defaultDio() {
    final dio = Dio(BaseOptions(
      baseUrl: Constant.backendUrl,
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 45),
    ));
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) {
          options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        }
        handler.next(options);
      },
      // A report takes minutes, and the app may sit in the background meanwhile:
      // the sign-in can expire under it. Refresh it once and send again.
      onError: (e, handler) async {
        final o = e.requestOptions;
        if (e.response?.statusCode != 401 || o.extra['befit_refreshed'] == true) return handler.next(e);
        try {
          final session = (await Supabase.instance.client.auth.refreshSession()).session;
          if (session == null) return handler.next(e);
          o
            ..extra['befit_refreshed'] = true
            ..headers['Authorization'] = 'Bearer ${session.accessToken}';
          handler.resolve(await dio.fetch<dynamic>(o));
        } catch (_) {
          handler.next(e);
        }
      },
    ));
    return dio;
  }

  static Future<void> _supabaseUpload(ReportUploadTarget t, File file) async {
    await Supabase.instance.client.storage.from(t.bucket).uploadToSignedUrl(
          t.path,
          t.token,
          file,
          FileOptions(contentType: t.contentType, upsert: true),
        );
  }

  Future<ReportAvailability> availability(String exerciseName) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>(
        '/api/v1/video-report/availability',
        queryParameters: {'exercise_name': exerciseName, ..._uploads},
      );
      final b = r.data ?? const {};
      return ReportAvailability(
        available: b['available'] == true,
        reason: b['reason'] as String?,
        maxBytes: (b['max_bytes'] as num?)?.toInt() ?? 100 * 1024 * 1024,
        maxSeconds: (b['max_seconds'] as num?)?.toInt() ?? 120,
      );
    } on DioException catch (e) {
      // An older backend has no such endpoint: the feature is simply not there.
      if (e.response?.statusCode == 404) {
        return const ReportAvailability(
            available: false, reason: 'disabled', maxBytes: 0, maxSeconds: 0);
      }
      throw translate(e);
    }
  }

  Future<ReportUploadTarget> createJob({
    required String exerciseName,
    required int sizeBytes,
    required Duration duration,
    String contentType = 'video/mp4',
    CancelToken? cancel,
  }) async {
    try {
      final r = await _dio.post<Map<String, dynamic>>(
        '/api/v1/video-report/jobs',
        queryParameters: _uploads,
        data: {
          'exercise_name': exerciseName,
          'size_bytes': sizeBytes,
          'content_type': contentType,
          'duration_s': duration.inMilliseconds / 1000,
        },
        cancelToken: cancel,
      );
      final b = r.data!;
      final u = Map<String, dynamic>.from(b['upload'] as Map);
      return ReportUploadTarget(
        jobId: b['job_id'] as String,
        bucket: u['bucket'] as String,
        provider: u['provider'] as String? ?? 'supabase',
        signedUrl: u['signed_url'] as String? ?? '',
        headers: {for (final h in (u['headers'] as Map? ?? const {}).entries) '${h.key}': '${h.value}'},
        path: u['path'] as String,
        token: u['token'] as String,
        maxBytes: (b['max_bytes'] as num?)?.toInt() ?? 0,
        contentType: u['content_type'] as String? ?? contentType,
      );
    } on DioException catch (e) {
      throw translate(e);
    }
  }

  Future<void> uploadClip(ReportUploadTarget target, File file) async {
    try {
      if (target.bucket == 'local') {
        // Development: no Supabase, so the backend itself takes the clip.
        await _dio.put<void>(
          target.signedUrl,
          data: file.openRead(),
          options: Options(
            contentType: target.contentType,
            headers: {Headers.contentLengthHeader: await file.length()},
            sendTimeout: const Duration(minutes: 10),
            receiveTimeout: const Duration(minutes: 2),
          ),
        );
        return;
      }
      if (target.provider == 'gcs') return await _googleUpload(target, file);
      await _upload(target, file);
    } on DioException catch (e) {
      throw translate(e);
    } on VideoReportException {
      rethrow;
    } catch (e) {
      final cause = 'upload:${e.runtimeType}';
      final status = e is StorageException ? int.tryParse(e.statusCode ?? '') : null;
      final text = '$e'.toLowerCase();
      if (e is SocketException || text.contains('socket') || text.contains('connection') || text.contains('network')) {
        throw VideoReportException(VideoReportFailure.offline, 'You are offline.', cause: cause, httpStatus: status);
      }
      throw VideoReportException(VideoReportFailure.other, 'The video could not be uploaded.',
          cause: cause, httpStatus: status);
    }
  }

  /// Sent without the user's sign-in: the address itself is the permission.
  Future<void> _googleUpload(ReportUploadTarget target, File file) async {
    try {
      await _download.put<void>(
        target.signedUrl,
        data: file.openRead(),
        options: Options(
          contentType: target.contentType,
          headers: {...target.headers, Headers.contentLengthHeader: await file.length()},
          sendTimeout: const Duration(minutes: 10),
          receiveTimeout: const Duration(minutes: 2),
        ),
      );
    } on DioException catch (e) {
      throw _storageError(e, 'upload', 'The video could not be uploaded.');
    }
  }

  /// A refusal from storage. Its statuses do not mean what the backend's do: a 403
  /// is a link that is no longer good, not an account without Pro.
  static VideoReportException _storageError(DioException e, String stage, String message) {
    final status = e.response?.statusCode;
    if (status == null) return translate(e);
    return VideoReportException(VideoReportFailure.other, message, cause: '$stage:http_$status', httpStatus: status);
  }

  Future<ReportJobStatus> start(String jobId) => _status(() => _dio.post<Map<String, dynamic>>(
        '/api/v1/video-report/jobs/$jobId/start',
      ));

  Future<ReportJobStatus> status(String jobId, {CancelToken? cancel}) =>
      _status(() => _dio.get<Map<String, dynamic>>('/api/v1/video-report/jobs/$jobId', cancelToken: cancel));

  /// Remove the job's files on the server. Best effort: the server also sweeps
  /// anything older than a day, so a failure here is not worth surfacing.
  Future<void> delete(String jobId) async {
    try {
      await _dio.delete('/api/v1/video-report/jobs/$jobId');
    } on DioException {
      // see above
    }
  }

  Future<void> downloadTo(String url, File dest, {CancelToken? cancel, void Function(double)? onProgress}) async {
    final fromBackend = url.startsWith('/');
    try {
      // A path (not a full address) is a file the backend serves itself, in
      // development: it needs the sign-in header and the backend's host.
      await (fromBackend ? _dio : _download).download(
        url,
        dest.path,
        cancelToken: cancel,
        onReceiveProgress: onProgress == null ? null : (got, total) => onProgress(total <= 0 ? 0 : got / total),
      );
    } on DioException catch (e) {
      throw fromBackend ? translate(e) : _storageError(e, 'download', 'The report could not be downloaded.');
    }
  }

  Future<ReportJobStatus> _status(Future<Response<Map<String, dynamic>>> Function() call) async {
    try {
      return parseStatus((await call()).data ?? const {});
    } on DioException catch (e) {
      throw translate(e);
    }
  }

  static ReportJobStatus parseStatus(Map<String, dynamic> b) {
    VideoReportException? error;
    final err = b['error'];
    if (err is Map) {
      error = fromCode(
        err['code'] as String? ?? 'internal',
        err['message'] as String? ?? '',
        details: err['details'] is Map ? Map<String, dynamic>.from(err['details'] as Map) : const {},
      );
    }
    return ReportJobStatus(
      jobId: b['job_id'] as String? ?? '',
      status: b['status'] as String? ?? 'processing',
      step: b['step'] as String?,
      progress: ((b['progress'] as num?) ?? 0).toDouble().clamp(0.0, 1.0),
      detail: b['detail'] as String? ?? '',
      error: error,
      reportJson: b['report'] is Map ? Map<String, dynamic>.from(b['report'] as Map) : null,
      videoUrl: b['video_url'] as String?,
      thumbUrl: b['thumb_url'] as String?,
      queuePosition: (b['queue_position'] as num?)?.toInt(),
      etaSeconds: (b['eta_s'] as num?)?.toInt(),
    );
  }

  /// A backend error code as an exception.
  static VideoReportException fromCode(String code, String message, {Map<String, dynamic> details = const {}}) {
    final failure = switch (code) {
      'video_report_unavailable' => VideoReportFailure.unavailable,
      'lift_not_supported' => VideoReportFailure.liftNotSupported,
      'too_large' => VideoReportFailure.tooLarge,
      'too_long' => VideoReportFailure.tooLong,
      'job_in_progress' => VideoReportFailure.busy,
      'queue_full' => VideoReportFailure.queueFull,
      'rate_limited' => VideoReportFailure.rateLimited,
      'premium_required' => VideoReportFailure.notPro,
      'body_not_visible' => VideoReportFailure.bodyNotVisible,
      'no_reps' => VideoReportFailure.noReps,
      'bad_video' => VideoReportFailure.badVideo,
      'could_not_start' => VideoReportFailure.couldNotStart,
      'timed_out' => VideoReportFailure.workerTimedOut,
      _ => VideoReportFailure.other,
    };
    return VideoReportException(failure, message, details: details, cause: code);
  }

  /// A Dio failure as an exception, tagged with its cause and HTTP status for the logs.
  static VideoReportException translate(DioException e) {
    final status = e.response?.statusCode;
    final out = _translate(e);
    return out.withCause(
      cause: out.cause ?? (e.type == DioExceptionType.badResponse ? 'http_$status' : e.type.name),
      httpStatus: status,
    );
  }

  static VideoReportException _translate(DioException e) {
    switch (e.type) {
      case DioExceptionType.cancel:
        return const VideoReportException(VideoReportFailure.cancelled, 'Cancelled');
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const VideoReportException(VideoReportFailure.timeout, 'The server took too long.');
      case DioExceptionType.connectionError:
        return const VideoReportException(VideoReportFailure.offline, 'You are offline.');
      case DioExceptionType.unknown:
        // A socket that died under the request (the app went to the background).
        if (e.error is SocketException || e.error is HttpException) {
          return const VideoReportException(VideoReportFailure.offline, 'You are offline.');
        }
      default:
        break;
    }
    final status = e.response?.statusCode;
    final data = e.response?.data;
    var detail = data is Map ? data['detail'] : null;
    String? code;
    var message = '';
    Map<String, dynamic> details = const {};
    if (detail is Map) {
      code = detail['code'] as String?;
      message = detail['message'] as String? ?? '';
      details = {for (final en in detail.entries) '${en.key}': en.value};
    } else if (detail is String) {
      message = detail;
    }
    if (code != null) return fromCode(code, message, details: details);
    if (status == 401) return const VideoReportException(VideoReportFailure.signedOut, 'Please sign in again.');
    if (status == 402 || status == 403) {
      return const VideoReportException(VideoReportFailure.notPro, 'Video reports are part of Pro.');
    }
    if (status == 404 || status == 405) {
      return const VideoReportException(VideoReportFailure.unavailable, 'Video reports are not on the server yet.');
    }
    if (status == 429) return const VideoReportException(VideoReportFailure.rateLimited, 'Too many reports.');
    return VideoReportException(VideoReportFailure.other, e.message ?? 'Something went wrong.');
  }
}
