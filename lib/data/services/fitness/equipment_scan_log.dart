import 'package:dio/dio.dart';
import 'package:fitness/data/models/equipment_scan_model.dart';
import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

/// Follows one equipment scan from the camera to the answer.
///
/// Every console line starts with `[Scan <id>]`, and the same id is sent to the
/// server, so a scan on the phone can be matched to its lines in Cloud Run.
/// The console gets the detail. Analytics gets counts and fixed labels only:
/// never the photo, the equipment or exercise names, or error text.
class EquipmentScanLog {
  final String id;
  final Stopwatch _watch = Stopwatch();

  EquipmentScanLog([String? id])
      : id = id ?? DateTime.now().millisecondsSinceEpoch.toRadixString(36);

  void line(String text) => debugPrint('[Scan $id] $text');

  void cancelled() {
    line('camera closed without a photo');
    Analytics.track(AnalyticsEvents.equipmentScanCancelled);
  }

  void started(int imageBytes) {
    _watch
      ..reset()
      ..start();
    final kb = (imageBytes / 1024).round();
    line('photo taken, $kb KB');
    Analytics.track(AnalyticsEvents.equipmentScanStarted, {'image_kb': kb});
  }

  void succeeded(EquipmentScanResult r) {
    final identified = r.equipmentName.trim().toLowerCase() != 'unknown';
    line('result in ${_watch.elapsedMilliseconds} ms: "${r.equipmentName}" '
        '(${r.equipmentCategory}, ${r.confidence} confidence), '
        'aligned=${r.alignsWithSession}, matched=${r.matchedSessionExercises.length}, '
        'suggested=${r.suggestedExercises.length}');
    Analytics.track(AnalyticsEvents.equipmentScanSucceeded, {
      'duration_ms': _watch.elapsedMilliseconds,
      'confidence': r.confidence,
      'category': r.equipmentCategory,
      'identified': identified,
      'aligned': r.alignsWithSession,
      'matched': r.matchedSessionExercises.length,
      'suggested': r.suggestedExercises.length,
    });
  }

  /// [camera] is true when no photo was ever taken.
  void failed(Object error, {StackTrace? stack, bool camera = false}) {
    final (stage, reason, status) = describe(error, camera: camera);
    line('FAILED at $stage ($reason${status == null ? '' : ' $status'}) '
        'after ${_watch.elapsedMilliseconds} ms: $error');
    if (error is DioException && error.response?.data != null) {
      line('server said: ${_clip('${error.response!.data}')}');
    }
    if (stack != null && stage != 'request') line('$stack');
    Analytics.track(AnalyticsEvents.equipmentScanFailed, {
      'stage': stage,
      'reason': reason,
      if (status != null) 'status_code': status,
      'duration_ms': _watch.elapsedMilliseconds,
    });
  }

  void added(int count) {
    line('added $count suggested exercise(s) to the workout');
    Analytics.track(AnalyticsEvents.equipmentScanAdded, {'count': count});
  }

  /// Where a failure happened and a fixed label for why.
  @visibleForTesting
  static (String stage, String reason, int? status) describe(Object error,
      {bool camera = false}) {
    if (camera) {
      final denied = error is PlatformException &&
          (error.code.contains('denied') || error.code.contains('restricted'));
      return ('camera', denied ? 'denied' : 'unavailable', null);
    }
    if (error is DioException) {
      final status = error.response?.statusCode;
      final reason = switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout =>
          'timeout',
        DioExceptionType.connectionError => 'connection',
        _ => status != null ? 'http' : 'other',
      };
      return ('request', reason, status);
    }
    return ('reply', 'unreadable', null);
  }

  static String _clip(String text) =>
      text.length > 400 ? '${text.substring(0, 400)}…' : text;
}
