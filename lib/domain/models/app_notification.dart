/// One message in the in-app inbox.
///
/// Some are made on the phone (trial and billing notices, streak reminders,
/// video reports, the daily AI motivation) and some come from the BeFit
/// server (messages from the team and from the AI coach). Both are shown the
/// same way; [cloud] says which, so reading or removing one is sent back to
/// the server only when it came from there.
enum NotificationKind { trial, billing, streak, coach, report, plan, team }

/// The filter chips on the inbox.
enum NotificationFilter { all, coach, streak, billing, team }

extension NotificationKindX on NotificationKind {
  NotificationFilter get filter => switch (this) {
        NotificationKind.trial || NotificationKind.billing => NotificationFilter.billing,
        NotificationKind.streak => NotificationFilter.streak,
        NotificationKind.coach || NotificationKind.report || NotificationKind.plan =>
          NotificationFilter.coach,
        NotificationKind.team => NotificationFilter.team,
      };

  static NotificationKind parse(Object? raw) => NotificationKind.values
      .firstWhere((k) => k.name == raw, orElse: () => NotificationKind.team);
}

extension NotificationFilterX on NotificationFilter {
  String get label => switch (this) {
        NotificationFilter.all => 'All',
        NotificationFilter.coach => 'Coach',
        NotificationFilter.streak => 'Streak',
        NotificationFilter.billing => 'Billing',
        NotificationFilter.team => 'BeFit team',
      };

  bool matches(AppNotification n) => this == NotificationFilter.all || n.kind.filter == this;
}

class AppNotification {
  /// Stable for notices made on the phone (for example `trial-ending-2d-2026-12-14`),
  /// so the same notice is never added twice.
  final String id;
  final NotificationKind kind;
  final String title;
  final String body;

  /// When it was, or will be, delivered. A reminder scheduled for later sits
  /// in the store with a future time and appears in the inbox when it is due.
  final DateTime at;
  final bool read;

  /// What tapping its button opens: `/billing`, `/streak`, `/workout-videos`,
  /// `/notification-settings` or `report:<videoId>`. Null for no button.
  final String? action;
  final bool cloud;

  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.at,
    this.read = false,
    this.action,
    this.cloud = false,
  });

  bool isDue(DateTime now) => !at.isAfter(now);

  AppNotification copyWith({bool? read, DateTime? at}) => AppNotification(
        id: id,
        kind: kind,
        title: title,
        body: body,
        at: at ?? this.at,
        read: read ?? this.read,
        action: action,
        cloud: cloud,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'body': body,
        'at': at.toUtc().toIso8601String(),
        'read': read,
        'action': action,
        'cloud': cloud,
      };

  /// Null when the stored map is unreadable, so one bad entry cannot empty the inbox.
  static AppNotification? fromMap(Map m) {
    final id = m['id'], title = m['title'], body = m['body'];
    final at = DateTime.tryParse('${m['at']}');
    if (id is! String || title is! String || body is! String || at == null) return null;
    return AppNotification(
      id: id,
      kind: NotificationKindX.parse(m['kind']),
      title: title,
      body: body,
      at: at.toLocal(),
      read: m['read'] == true,
      action: m['action'] is String ? m['action'] as String : null,
      cloud: m['cloud'] == true,
    );
  }

  /// A message from `GET /api/v1/notifications`.
  static AppNotification? fromServer(Map m) {
    final at = DateTime.tryParse('${m['created_at']}');
    if (m['id'] is! String || m['title'] is! String || m['body'] is! String || at == null) {
      return null;
    }
    return AppNotification(
      id: m['id'] as String,
      kind: NotificationKindX.parse(m['kind']),
      title: m['title'] as String,
      body: m['body'] as String,
      // The server writes UTC; a time with no zone is read as UTC too.
      at: (at.isUtc ? at : DateTime.utc(at.year, at.month, at.day, at.hour, at.minute, at.second))
          .toLocal(),
      read: m['read'] == true,
      action: m['action'] is String ? m['action'] as String : null,
      cloud: true,
    );
  }
}

/// The user's choices on the Notification settings screen.
class NotificationSettings {
  /// Phone alerts before a free trial turns into a paid subscription.
  final bool trialAlerts;

  /// Reminders on training days, and streak milestones.
  final bool streakAlerts;

  /// When the training day reminder goes off.
  final int reminderHour;
  final int reminderMinute;

  const NotificationSettings({
    this.trialAlerts = true,
    this.streakAlerts = true,
    this.reminderHour = 18,
    this.reminderMinute = 30,
  });

  NotificationSettings copyWith({
    bool? trialAlerts,
    bool? streakAlerts,
    int? reminderHour,
    int? reminderMinute,
  }) =>
      NotificationSettings(
        trialAlerts: trialAlerts ?? this.trialAlerts,
        streakAlerts: streakAlerts ?? this.streakAlerts,
        reminderHour: reminderHour ?? this.reminderHour,
        reminderMinute: reminderMinute ?? this.reminderMinute,
      );

  String get reminderLabel {
    final h12 = reminderHour % 12 == 0 ? 12 : reminderHour % 12;
    return '$h12:${reminderMinute.toString().padLeft(2, '0')} ${reminderHour < 12 ? 'AM' : 'PM'}';
  }

  Map<String, dynamic> toMap() => {
        'trialAlerts': trialAlerts,
        'streakAlerts': streakAlerts,
        'reminderHour': reminderHour,
        'reminderMinute': reminderMinute,
      };

  static NotificationSettings fromMap(Map m) {
    int clock(Object? v, int max, int fallback) =>
        v is int && v >= 0 && v <= max ? v : fallback;
    return NotificationSettings(
      trialAlerts: m['trialAlerts'] != false,
      streakAlerts: m['streakAlerts'] != false,
      reminderHour: clock(m['reminderHour'], 23, 18),
      reminderMinute: clock(m['reminderMinute'], 59, 30),
    );
  }
}
