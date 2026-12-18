import 'package:fitness/data/services/billing/access_policy.dart';
import 'package:fitness/data/services/billing/paywall_service.dart';
import 'package:fitness/data/services/billing/subscription_service.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/fitness/views/streak_sheet.dart';
import 'package:fitness/ui/features/notifications/views/notification_settings_page.dart';
import 'package:fitness/ui/features/profile/views/billing_page.dart';
import 'package:fitness/ui/features/profile/views/workout_videos_page.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:flutter/material.dart';

// Design tokens, shared by the bell, the inbox and the settings screen.
const kNotifLime = Color(0xFFCCFF00);
const kNotifSurface = Color(0xFF0A0C12);
const kNotifCard = Color(0xFF111318);
const kNotifBorder = Color(0x14FFFFFF);
const kNotifDim = Color(0x8CFFFFFF);
const kNotifFaint = Color(0x59FFFFFF);
const kNotifDanger = Color(0xFFFF5A5F);

/// The icon and colour of each kind of notice (design 45).
({IconData icon, Color color}) notificationLook(NotificationKind kind) => switch (kind) {
      NotificationKind.trial => (icon: Icons.workspace_premium_rounded, color: const Color(0xFFFFB020)),
      NotificationKind.billing => (icon: Icons.credit_card_rounded, color: const Color(0xFFFFB020)),
      NotificationKind.streak => (icon: Icons.local_fire_department_rounded, color: const Color(0xFFFF7A1A)),
      NotificationKind.coach => (icon: Icons.auto_awesome_rounded, color: const Color(0xFF7FB2FF)),
      NotificationKind.report => (icon: Icons.videocam_rounded, color: kNotifLime),
      NotificationKind.plan => (icon: Icons.event_note_rounded, color: kNotifLime),
      NotificationKind.team => (icon: Icons.campaign_rounded, color: const Color(0xFF4FD1C5)),
    };

/// The button under a notice, or null when its action is unknown to this
/// version of the app (a server message meant for a later version, say).
String? notificationActionLabel(String? action) {
  if (action == null) return null;
  if (action.startsWith('report:')) return 'View report';
  return switch (action) {
    '/billing' => 'Open Billing',
    '/start-trial' => 'Start free trial',
    '/streak' => 'See your streak',
    '/workout-videos' => 'Open videos',
    '/notification-settings' => 'Open settings',
    _ => null,
  };
}

/// Opens what a notice points at.
Future<void> openNotificationAction(
  BuildContext context,
  String action, {
  int streak = 0,
  ExerciseVideoStorage? videos,
}) async {
  final nav = Navigator.of(context);
  if (action.startsWith('report:')) {
    final id = action.substring('report:'.length);
    final video = await (videos ?? ExerciseVideoStorage()).byId(id);
    if (!context.mounted) return;
    if (video == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('That video has been deleted, so its report is gone too.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await nav.push(MaterialPageRoute(
      builder: (_) => VideoReportPage(videoId: video.id, title: video.exerciseName),
    ));
    return;
  }
  switch (action) {
    case '/billing':
      await nav.push(MaterialPageRoute(builder: (_) => const BillingPage()));
    case '/start-trial':
      await startTrialFromInbox(context);
    case '/workout-videos':
      await nav.push(MaterialPageRoute(builder: (_) => const WorkoutVideosPage()));
    case '/notification-settings':
      await nav.push(MaterialPageRoute(builder: (_) => const NotificationSettingsPage()));
    case '/streak':
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => StreakSheet(streak: streak),
      );
  }
}

/// "Start free trial" from the inbox: straight to Apple's purchase sheet, as
/// the onboarding offer does, which states the trial and price in Apple's own
/// words. Someone already on Pro goes to Billing instead.
Future<void> startTrialFromInbox(BuildContext context) async {
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  if (!sl<AccessPolicy>().isFree) {
    await nav.push(MaterialPageRoute(builder: (_) => const BillingPage()));
    return;
  }
  final subs = sl<SubscriptionService>();
  final package = subs.defaultPackage;
  if (package == null) {
    // Plans not loaded: the paywall has its own handling for that.
    await sl<PaywallService>().present(source: 'inbox_trial_offer');
    return;
  }
  final result = await subs.purchase(package);
  if (result.shouldShowMessage && result.message != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.message!), behavior: SnackBarBehavior.floating));
  }
}
