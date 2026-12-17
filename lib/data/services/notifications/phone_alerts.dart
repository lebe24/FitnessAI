import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Lock screen alerts for inbox notices that are due later: trial reminders
/// and training day reminders. Scheduled on the phone, so they arrive with the
/// app closed and no server push.
abstract class PhoneAlerts {
  /// Whether iOS (or Android) lets BeFit show notifications at all.
  Future<bool> allowed();
  Future<void> schedule(String id, String title, String body, DateTime at);
  Future<void> cancel(Iterable<String> ids);
}

class LocalPhoneAlerts implements PhoneAlerts {
  // Inbox alerts use 100000 to 199999, clear of motivation (8100s) and video
  // reports (8300s). The range is wide so two notices rarely share a number.
  static const int _baseId = 100000;
  static const String _channelId = 'befit_inbox';

  final FlutterLocalNotificationsPlugin _plugin;

  /// Sets up the plugin and the local time zone; the motivation service
  /// already does both, so it is passed in rather than done twice.
  final Future<void> Function() prepare;

  LocalPhoneAlerts({required this.prepare, FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  bool get _mobile => Platform.isIOS || Platform.isAndroid;

  /// A stable number for a notice id, so the same notice replaces itself.
  static int numberFor(String id) {
    var h = 0;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x7FFFFFFF;
    }
    return _baseId + h % 100000;
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      'Reminders',
      channelDescription: 'Trial and training day reminders',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<bool> allowed() async {
    if (!_mobile) return false;
    try {
      await prepare();
      if (Platform.isIOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        return (await ios?.checkPermissions())?.isEnabled ?? false;
      }
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.areNotificationsEnabled() ?? false;
    } catch (e) {
      debugPrint('LocalPhoneAlerts.allowed: $e');
      return false;
    }
  }

  @override
  Future<void> schedule(String id, String title, String body, DateTime at) async {
    if (!_mobile || !at.isAfter(DateTime.now())) return;
    try {
      await prepare();
      await _plugin.zonedSchedule(
        numberFor(id),
        title,
        body,
        tz.TZDateTime.from(at, tz.local),
        _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: id,
      );
    } catch (e) {
      // No permission, or the plugin is unavailable: the notice still waits in the inbox.
      debugPrint('LocalPhoneAlerts.schedule($id): $e');
    }
  }

  @override
  Future<void> cancel(Iterable<String> ids) async {
    if (!_mobile) return;
    try {
      await prepare();
      for (final id in ids) {
        await _plugin.cancel(numberFor(id));
      }
    } catch (e) {
      debugPrint('LocalPhoneAlerts.cancel: $e');
    }
  }
}
