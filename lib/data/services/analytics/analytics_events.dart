/// Every analytics event the app sends, in one place.
///
/// Names are snake_case and past tense (something *happened*), so the PostHog
/// event list reads as a story. Keep this file the single source of truth: a
/// stray string literal at a call site is how the same action ends up recorded
/// under two names and the funnel stops adding up.
///
/// What is allowed in properties is decided by [AnalyticsSanitizer], not by
/// good intentions at the call site.
abstract final class AnalyticsEvents {
  // ── Account ────────────────────────────────────────────────────────────────
  static const signedIn = 'signed_in'; //          method
  static const signedUp = 'signed_up'; //          method
  static const signedOut = 'signed_out';
  static const accountDeleted = 'account_deleted';

  // ── Onboarding and plan generation ─────────────────────────────────────────
  static const welcomeCtaTapped = 'welcome_cta_tapped'; //             action: get_started | login
  static const onboardingStepViewed = 'onboarding_step_viewed'; //     step, index, direction
  static const onboardingStepCompleted = 'onboarding_step_completed'; // step, index
  static const onboardingAnswered = 'onboarding_answered'; //          step, value (never free text)
  static const onboardingPathChosen = 'onboarding_path_chosen'; //     path
  static const planGenerateTapped = 'plan_generate_tapped';
  static const trialOfferClosed = 'trial_offer_closed'; //             entitled
  static const planGenerationStarted = 'plan_generation_started'; // goal, days_per_week, experience
  static const planGenerated = 'plan_generated'; //                    duration_ms, goal, days_per_week
  static const planGenerationFailed = 'plan_generation_failed'; //     duration_ms, status_code

  // ── Training ───────────────────────────────────────────────────────────────
  static const workoutSaved = 'workout_saved'; //     exercise_count, duration_mins
  static const workoutCompleted = 'workout_completed'; // duration_mins, streak
  static const exerciseHistoryOpened = 'exercise_history_opened'; // sessions

  // ── Exercise page ──────────────────────────────────────────────────────────
  // All carry exercise_index, sets and muscle — never the exercise name.
  static const exerciseViewed = 'exercise_viewed';
  static const exerciseHistoryLoaded = 'exercise_history_loaded'; //  status, entries
  static const exerciseLogOpened = 'exercise_log_opened'; //          had_previous
  static const exerciseLogVoice = 'exercise_log_voice'; //            result, sets_filled
  static const exerciseLogSameAsLast = 'exercise_log_same_as_last';
  static const exerciseLogIncomplete = 'exercise_log_incomplete'; //  missing_sets
  static const exerciseLogSaved = 'exercise_log_saved'; //            used_voice, used_last_time
  static const exerciseLogSaveFailed = 'exercise_log_save_failed';
  static const exerciseLogDismissed = 'exercise_log_dismissed';
  static const exerciseCompleted = 'exercise_completed'; //          logged, seconds_on_page
  static const exerciseLeft = 'exercise_left'; //                    logged, seconds_on_page
  static const exerciseLeavePrompt = 'exercise_leave_prompt'; //     choice
  static const exerciseTutorialsLoaded = 'exercise_tutorials_loaded'; // success, cached, count
  static const exerciseTutorialOpened = 'exercise_tutorial_opened';

  // ── The exercise coach ─────────────────────────────────────────────────────
  // Modes, fixed labels and counts. Never an exercise name, a weight, how sore
  // someone said they are, or anything the coach wrote.
  static const exerciseCoachAsked = 'exercise_coach_asked'; //       mode: why | suggest | workout
  static const exerciseCoachReceived = 'exercise_coach_received'; // mode, from_model, verdict, suggestions
  static const exerciseCoachFailed = 'exercise_coach_failed'; //     mode, reason
  static const exerciseCoachUsed = 'exercise_coach_used'; //         option: recommended | alternative
  static const sessionCheckinAnswered = 'session_checkin_answered';
  static const extraExerciseAdded = 'extra_exercise_added'; //       count, to_plan, source: suggestion | workout | manual
  static const extraWorkoutGenerated = 'extra_workout_generated'; // exercises

  // ── The energy bot ─────────────────────────────────────────────────────────
  // Never a question, the bot's name, body weight or a calorie figure.
  static const energyChatOpened = 'energy_chat_opened'; //         source: session | finished
  static const energyLockedTapped = 'energy_locked_tapped';
  static const energyFinishPrompt = 'energy_finish_prompt'; //     choice: see | not_now
  static const energyEstimateShown = 'energy_estimate_shown'; //   effort, asked_duration, asked_weight
  static const energyQuestionAsked = 'energy_question_asked'; //   suggested
  static const energyAnswerReceived = 'energy_answer_received'; // from_model
  static const energyAnswerFailed = 'energy_answer_failed'; //     reason
  static const energyBotCustomised = 'energy_bot_customised'; //   mascot, renamed

  // ── Workout videos ─────────────────────────────────────────────────────────
  // Counts, scores and fixed labels only — never the exercise name or anything
  // the AI wrote about the clip.
  static const exerciseVideoAdded = 'exercise_video_added'; //       source: record | library, duration_s
  static const exerciseVideoPlayed = 'exercise_video_played';
  static const exerciseVideoDeleted = 'exercise_video_deleted'; //   analysed
  static const formAnalysisStarted = 'form_analysis_started'; //     frame_count
  static const formAnalysisCompleted = 'form_analysis_completed'; // overall_score, confidence, camera_view, duration_ms
  static const formAnalysisFailed = 'form_analysis_failed'; //       reason
  static const formAnalysisResultViewed = 'form_analysis_result_viewed'; // overall_score
  static const videoReportStarted = 'video_report_started'; //       size_mb, duration_s
  static const videoReportCompleted = 'video_report_completed'; //   set_score, rep_count, duration_s
  // reason, cause, http_status, stage, server_step, retries, size_mb, took_s, will_resume, resumed, app_state
  static const videoReportFailed = 'video_report_failed';
  static const videoReportRetried = 'video_report_retried'; //       stage, reason, cause, http_status, attempt
  static const videoReportResumed = 'video_report_resumed'; //       how: launch | foreground
  static const videoReportCompressSkipped = 'video_report_compress_skipped'; // code
  static const videoReportViewed = 'video_report_viewed'; //         set_score
  static const videoReportDownloaded = 'video_report_downloaded'; // kind: video | pdf
  static const muscleVideosOpened = 'muscle_videos_opened'; //       muscle

  // ── Stats tab: goal, weight, measurements, muscles ─────────────────────────
  // Never the weight, a measurement or a target figure: only that something
  // happened, and fixed labels such as the goal type.
  static const analyticsCardTapped = 'analytics_card_tapped'; //     card: body_weight | muscle_development, locked
  static const goalSet = 'goal_set'; //                               type, has_target_weight, has_target_date, focus_count, replaced
  static const goalCleared = 'goal_cleared'; //                       type
  static const weightLogged = 'weight_logged'; //                     source: sheet | quick, backdated, has_note, offline
  static const measurementsLogged = 'measurements_logged'; //         sites
  static const goalAdviceRequested = 'goal_advice_requested'; //     forced
  static const goalAdviceReceived = 'goal_advice_received'; //       status, actions
  static const goalAdviceFailed = 'goal_advice_failed'; //           reason
  static const muscleFocusChanged = 'muscle_focus_changed'; //       muscle, focus

  // ── Workout history ────────────────────────────────────────────────────────
  static const workoutHistoryOpened = 'workout_history_opened'; //             sessions, months
  static const workoutHistoryMonthSelected = 'workout_history_month_selected'; // all
  static const workoutSessionOpened = 'workout_session_opened'; //             exercises, has_feedback

  // ── Sharing a workout ──────────────────────────────────────────────────────
  // Never what is on the picture.
  static const sessionShareOpened = 'session_share_opened'; //     bests
  static const sessionShareFinished = 'session_share_finished'; // format: story | post, outcome: shared | dismissed | unavailable
  static const sessionShareFailed = 'session_share_failed'; //     format

  // ── Workout videos page ────────────────────────────────────────────────────
  static const workoutVideosOpened = 'workout_videos_opened'; //       count, analysed
  static const workoutVideosDeletedAll = 'workout_videos_deleted_all'; // count

  // ── Adjusting the plan ─────────────────────────────────────────────────────
  static const planAdjustSubmitted = 'plan_adjust_submitted'; // goal, experience, days_per_week, changed_*, height_unit, weight_unit
  static const planAdjustBlocked = 'plan_adjust_blocked'; //     reason: missing_fields | invalid_height

  // ── Smart plan updates and the coach ───────────────────────────────────────
  static const planUpdateProposed = 'plan_update_proposed'; //           changes, deload
  static const planUpdateCoachReviewed = 'plan_update_coach_reviewed'; // reviewed, approved, softened, held
  static const planUpdateApplied = 'plan_update_applied'; //             changes, skipped, automatic
  static const planUpdateDismissed = 'plan_update_dismissed';
  static const planUpdateUndone = 'plan_update_undone';
  static const featureRequestSent = 'feature_request_sent'; // category, success
  static const sessionNoteSaved = 'session_note_saved';
  static const planNoteAdapted = 'plan_note_adapted'; // outcome, changes

  // ── Home screen ────────────────────────────────────────────────────────────
  static const tabViewed = 'tab_viewed'; //                 tab: home | coach | stats | profile
  static const homeCardTapped = 'home_card_tapped'; //      card, locked
  static const scanPhotoSelected = 'scan_photo_selected'; // kind: meal | body | physique, source
  static const motivationGenerated = 'motivation_generated'; // tone, success

  // ── Scans and AI ───────────────────────────────────────────────────────────
  static const mealScanned = 'meal_scanned'; //       success
  static const bodyScanned = 'body_scanned'; //       success
  static const bodyReportSaved = 'body_report_saved'; // success
  static const bodyReportOpened = 'body_report_opened';

  // ── Equipment scan ─────────────────────────────────────────────────────────
  static const equipmentScanStarted = 'equipment_scan_started'; //     image_kb
  static const equipmentScanCancelled = 'equipment_scan_cancelled'; //  camera closed with no photo
  static const equipmentScanSucceeded = 'equipment_scan_succeeded'; //  duration_ms, confidence, category, identified, aligned, matched, suggested
  static const equipmentScanFailed = 'equipment_scan_failed'; //        stage: camera | request | reply, reason, status_code, duration_ms
  static const equipmentScanAdded = 'equipment_scan_exercises_added'; // count
  static const chatMessageSent = 'chat_message_sent'; // length, has_image

  // ── Muscle map ─────────────────────────────────────────────────────────────
  static const muscleMapOpened = 'muscle_map_opened';
  static const muscleDetailOpened = 'muscle_detail_opened'; // muscle
  static const muscleAdvisorAsked = 'muscle_advisor_asked'; //   muscle

  // ── Money ──────────────────────────────────────────────────────────────────
  static const paywallShown = 'paywall_shown'; //     feature
  static const paywallClosed = 'paywall_closed'; //   feature, purchased
  static const purchaseResult = 'purchase_result'; // outcome, product
  static const restoreResult = 'restore_result'; //   restored
  static const trialOfferShown = 'trial_offer_shown';
  static const trialEndingShown = 'trial_ending_shown';

  // ── Notifications inbox ────────────────────────────────────────────────────
  static const notificationsOpened = 'notifications_opened'; //   unread, total
  static const notificationOpened = 'notification_opened'; //     kind, action
  static const notificationRemoved = 'notification_removed'; //   kind
  static const notificationsMarkedRead = 'notifications_marked_read'; // count
  static const notificationSettingChanged = 'notification_setting_changed'; // setting, on

  // ── Privacy ────────────────────────────────────────────────────────────────
  // Sent once, just before collection stops, so the opt-out rate is visible.
  static const analyticsOptedOut = 'analytics_opted_out';
}

/// Decides what may leave the device.
///
/// The rule is *no personal data in events*. An identifier ties events together
/// (the Supabase user id); everything else describes behaviour, not people.
/// Free text — chat messages, notes, exercise names a user typed — is never
/// sent, only its length, because that text is where names, injuries and
/// health details end up.
abstract final class AnalyticsSanitizer {
  /// Property names that are dropped whatever their value.
  static const blockedKeys = <String>{
    'email',
    'name',
    'first_name',
    'last_name',
    'phone',
    'password',
    'token',
    'message',
    'text',
    'notes',
    'note',
    'image',
    'image_path',
    'photo',
    'url',
    'address',
  };

  static const _maxString = 100;

  /// Returns only the properties that are safe to send: non-null scalars with
  /// non-personal names, and strings that are short and contain no `@`.
  static Map<String, Object> clean(Map<String, Object?>? props) {
    if (props == null || props.isEmpty) return const {};
    final out = <String, Object>{};
    props.forEach((key, value) {
      if (value == null) return;
      if (blockedKeys.contains(key.toLowerCase())) return;
      if (value is bool || value is num) {
        out[key] = value;
      } else if (value is String) {
        if (value.length > _maxString) return;
        if (value.contains('@')) return; // looks like an email address
        out[key] = value;
      } else if (value is Enum) {
        out[key] = value.name;
      }
      // Lists, maps and arbitrary objects are dropped: they are how whole
      // records (a workout, a profile) end up in an analytics payload.
    });
    return out;
  }
}
