import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// The phone notification for a finished video report, for when BeFit is in the
/// background as it finishes. In the app, the "ready" dialog does the job.
///
/// Local only: the report is followed by the app polling the server, so this can
/// fire while iOS keeps the app running in the background (usually a short while
/// after leaving it). When the app was closed or suspended, the dialog shows on
/// the next open instead. A notification with the app closed needs server push.
class VideoReportNotifier {
  static const int _baseId = 8300; // reserved id range for video reports
  static const String _channelId = 'befit_video_report';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  VideoReportNotifier({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  Future<void> _init() async {
    if (_ready) return;
    await _plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        // Never asks here: permission is asked once, where the app explains why.
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    ));
    _ready = true;
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      'Video reports',
      channelDescription: 'When a video report is ready',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  /// One notification per video, replaced if the same video finishes again.
  Future<void> show({required String videoId, required String title, required String body}) async {
    if (!(Platform.isIOS || Platform.isAndroid)) return;
    try {
      await _init();
      await _plugin.show(_baseId + (videoId.hashCode & 0xFF), title, body, _details, payload: videoId);
    } catch (e) {
      // No permission, or the plugin is unavailable: the in-app dialog still shows.
      debugPrint('VideoReportNotifier: $e');
    }
  }
}
