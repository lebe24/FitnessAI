import 'package:fitness/data/services/notifications/notification_center.dart';
import 'package:fitness/data/services/notifications/notification_cloud.dart';
import 'package:fitness/data/services/notifications/notification_feeds.dart';
import 'package:fitness/data/services/notifications/notification_store.dart';
import 'package:fitness/data/services/notifications/phone_alerts.dart';
import 'package:fitness/data/services/energy/bot_settings_store.dart';
import 'package:fitness/data/services/energy/energy_coach_service.dart';
import 'package:fitness/ui/features/energy/view_models/bot_settings_controller.dart';
import 'dart:async';
import 'package:fitness/domain/models/premium_feature.dart';
import 'package:fitness/data/models/body/scan_mapper.dart';
import 'package:fitness/data/repositories/body_tracking_repository.dart';
import 'package:fitness/data/services/body/body_tracking_remote.dart';
import 'package:fitness/data/services/body/body_tracking_store.dart';
import 'package:fitness/data/services/body/legacy_weight.dart';
import 'package:fitness/data/services/fitness/body_scan_storage.dart';
import 'package:fitness/data/services/coach/checkin_store.dart';
import 'package:fitness/data/services/coach/exercise_coach_service.dart';
import 'package:fitness/data/services/progression/coach_review_service.dart';
import 'package:fitness/data/services/progression/plan_adapt_service.dart';
import 'package:fitness/data/services/progression/session_note_store.dart';
import 'package:fitness/ui/features/analytic/view_models/analytics_view_model.dart';
import 'package:fitness/data/services/progression/progression_store.dart';
import 'package:fitness/ui/features/progression/view_models/progression_view_model.dart';
import 'package:fitness/data/repositories/auth_repository_impl.dart';
import 'package:fitness/data/repositories/workout_log_repository_impl.dart';
import 'package:fitness/data/services/workout_log/session_supabase_source.dart';
import 'package:fitness/data/services/workout_log/workout_log_remote_service.dart';
import 'package:fitness/domain/repositories/workout_log_repository.dart';
import 'package:fitness/ui/features/fitness/view_models/workout_log_view_model.dart';
import 'package:fitness/data/repositories/chat_repository_impl.dart';
import 'package:fitness/data/repositories/exercise_repository_impl.dart';
import 'package:fitness/data/repositories/home_repository_impl.dart';
import 'package:fitness/data/repositories/nutrition_repository_impl.dart';
import 'package:fitness/data/repositories/profile_repository_impl.dart';
import 'package:fitness/data/repositories/storage_repository_impl.dart';
import 'package:fitness/data/repositories/user_data_repository_impl.dart';
import 'package:fitness/data/repositories/youtube_repository_impl.dart';
import 'package:fitness/data/services/api/agent_remote_service.dart';
import 'package:fitness/data/services/api/exercise_remote_service.dart';
import 'package:fitness/data/services/api/supabase_remote_service.dart';
import 'package:fitness/data/services/api/youtube_remote_service.dart';
import 'package:fitness/data/services/auth/auth_remote_service.dart';
import 'package:fitness/data/services/chat/agent_ws_service.dart';
import 'package:fitness/data/services/chat/chat_remote_service.dart';
import 'package:fitness/data/services/workout_plan/workout_plan_remote_service.dart';
import 'package:fitness/data/services/nutrition/nutrition_local_service.dart';
import 'package:fitness/data/services/nutrition/nutrition_remote_service.dart';
import 'package:fitness/data/services/profile/profile_local_service.dart';
import 'package:fitness/data/services/profile/profile_remote_service.dart';
import 'package:fitness/data/services/storage/file_storage_service.dart';
import 'package:fitness/data/services/storage/local_storage_service.dart';
import 'package:fitness/data/services/storage/storage_init.dart';
import 'package:fitness/data/services/storage/workout_plan_sync_service.dart';
import 'package:fitness/ui/core/locale/locale_provider.dart';
import 'package:fitness/domain/repositories/auth_repository.dart';
import 'package:fitness/domain/repositories/exercise_repository.dart';
import 'package:fitness/domain/repositories/home_repository.dart';
import 'package:fitness/domain/repositories/nutrition_repository.dart';
import 'package:fitness/domain/repositories/profile_repository.dart';
import 'package:fitness/domain/repositories/storage_repository.dart';
import 'package:fitness/domain/repositories/user_data_repository.dart';
import 'package:fitness/domain/repositories/youtube_repository.dart';
import 'package:fitness/domain/use_cases/auth/delete_account.dart';
import 'package:fitness/domain/use_cases/auth/get_current_user.dart';
import 'package:fitness/domain/use_cases/auth/sign_in_email.dart';
import 'package:fitness/domain/use_cases/auth/sign_in_gmail.dart';
import 'package:fitness/domain/use_cases/auth/sign_up_email.dart';
import 'package:fitness/domain/use_cases/auth/sign_in_apple.dart';
import 'package:fitness/domain/use_cases/auth/sign_in_google.dart';
import 'package:fitness/domain/use_cases/auth/sign_out.dart';
import 'package:fitness/domain/use_cases/chat/connect_chat_usecase.dart';
import 'package:fitness/domain/use_cases/chat/disconnect_chat_usecase.dart';
import 'package:fitness/domain/use_cases/chat/send_message_usecase.dart';
import 'package:fitness/domain/use_cases/exercise/get_exercise_by_id_usecase.dart';
import 'package:fitness/domain/use_cases/exercise/search_exercises_usecase.dart';
import 'package:fitness/domain/use_cases/exercise/search_youtube_videos_usecase.dart';
import 'package:fitness/domain/use_cases/fitness/get_completed_dates_usecase.dart';
import 'package:fitness/domain/use_cases/fitness/get_user_data_usecase.dart';
import 'package:fitness/domain/use_cases/fitness/get_user_streak_usecase.dart';
import 'package:fitness/domain/use_cases/fitness/update_workout_completion_usecase.dart';
import 'package:fitness/domain/use_cases/home/get_base_info_usecase.dart';
import 'package:fitness/domain/use_cases/home/upload_image_usecase.dart';
import 'package:fitness/domain/use_cases/nutrition/analyze_food_usecase.dart';
import 'package:fitness/domain/use_cases/nutrition/delete_nutrition_analysis_usecase.dart';
import 'package:fitness/domain/use_cases/nutrition/get_all_nutrition_analyses_usecase.dart';
import 'package:fitness/domain/use_cases/nutrition/get_nutrition_analysis_by_id_usecase.dart';
import 'package:fitness/domain/use_cases/nutrition/save_nutrition_analysis_usecase.dart';
import 'package:fitness/domain/use_cases/profile/get_profile_usecase.dart';
import 'package:fitness/domain/use_cases/storage/delete_fitness_plan_usecase.dart';
import 'package:fitness/domain/use_cases/storage/get_all_fitness_plans_usecase.dart';
import 'package:fitness/domain/use_cases/storage/get_fitness_plan_by_id_usecase.dart';
import 'package:fitness/domain/use_cases/storage/get_unsynced_plans_usecase.dart';
import 'package:fitness/domain/use_cases/storage/save_fitness_plan_usecase.dart';
import 'package:fitness/domain/use_cases/storage/update_fitness_plan_usecase.dart';
import 'package:fitness/domain/use_cases/storage/update_sync_status_usecase.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:fitness/ui/features/auth/view_models/auth_view_model.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:fitness/ui/features/chat/view_models/chat_view_model.dart';
import 'package:fitness/ui/features/fitness/view_models/fitness_view_model.dart';
import 'package:fitness/data/services/motivation/motivation_notification_service.dart';
import 'package:fitness/data/services/motivation/motivation_remote_service.dart';
import 'package:fitness/ui/features/fitness/view_models/motivation_view_model.dart';
import 'package:fitness/data/services/billing/billing_remote_service.dart';
import 'package:fitness/data/services/billing/access_policy.dart';
import 'package:fitness/data/services/analytics/analytics_service.dart';
import 'package:fitness/data/services/workout_log/exercise_history_service.dart';
import 'package:fitness/data/services/video/exercise_video_storage.dart';
import 'package:fitness/data/services/video/form_analysis_runner.dart';
import 'package:fitness/data/services/video/form_analysis_service.dart';
import 'package:fitness/data/services/video/form_analysis_usage.dart';
import 'package:fitness/data/services/video/video_import_service.dart';
import 'package:fitness/data/services/video/video_report_notifier.dart';
import 'package:fitness/ui/core/routes/app_router.dart';
import 'package:fitness/ui/features/video/views/video_report_alert.dart';
import 'package:fitness/data/services/video/video_report_runner.dart';
import 'package:fitness/data/services/video/video_report_service.dart';
import 'package:fitness/data/services/video/video_report_storage.dart';
import 'package:fitness/data/services/video/video_report_usage.dart';
import 'package:fitness/data/services/video/video_tools.dart';
import 'package:fitness/data/services/billing/billing_bootstrap.dart';
import 'package:fitness/data/services/billing/complimentary_access.dart';
import 'package:fitness/data/services/billing/paywall_service.dart';
import 'package:fitness/data/services/billing/subscription_service.dart';
import 'package:fitness/ui/features/home/view_models/upload_view_model.dart';
import 'package:fitness/ui/features/nutrition/view_models/nutrition_view_model.dart';
import 'package:fitness/ui/features/profile/view_models/profile_view_model.dart';
import 'package:get_it/get_it.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final sl = GetIt.instance;

Future<void> initDI() async {
  await initializeStorage();

  // ── Localization ──────────────────────────────────────────────────────────
  sl.registerLazySingleton<LocaleProvider>(() => LocaleProvider());
  await sl<LocaleProvider>().loadSaved();

  // ── Billing (RevenueCat) ──────────────────────────────────────────────────
  // Configured at launch by BillingBootstrap, which also follows sign-in and
  // sign-out. It used to be configured only from the billing page, which left
  // every other entry point running against an unconfigured SDK.
  // No-ops gracefully when REVENUECAT_IOS_API_KEY is absent from .env.
  sl.registerLazySingleton<SubscriptionService>(() => SubscriptionService());
  sl.registerLazySingleton<BillingRemoteService>(() => BillingRemoteService());
  sl.registerLazySingleton<PaywallService>(() => PaywallService(sl()));
  // Single source for "may this user open that feature". Wraps the
  // subscription state rather than duplicating any of it.
  // Session reads go straight to Supabase; writes stay on the backend.
  sl.registerLazySingleton<SessionSupabaseSource>(
      () => SessionSupabaseSource(sl<SupabaseClient>()));

  // Past logs for one exercise, shown on the exercise page. Reads straight from
  // Supabase like the analytics pages, and falls back to the backend if that
  // fails; null (not empty) means neither answered.
  sl.registerLazySingleton<ExerciseHistoryService>(() => ExerciseHistoryService(
        fetch: () async {
          try {
            return await sl<SessionSupabaseSource>().listSessions(limit: 200) ??
                await sl<WorkoutLogRemoteDataSource>().listSessions(limit: 100);
          } catch (_) {
            return null;
          }
        },
      ));

  // ── Workout videos ────────────────────────────────────────────────────────
  // Videos stay on the device; only chosen still frames go to the backend.
  sl.registerLazySingleton<VideoTools>(() => MethodChannelVideoTools());
  sl.registerLazySingleton<ExerciseVideoStorage>(() => ExerciseVideoStorage());
  sl.registerLazySingleton<FormAnalysisService>(() => FormAnalysisService());
  sl.registerLazySingleton<FormAnalysisUsage>(() => FormAnalysisUsage());
  // Video report: the clip is uploaded for a few minutes (consent notice first),
  // the finished report video comes back and the server copy is deleted.
  sl.registerLazySingleton<VideoReportService>(() => VideoReportService());
  sl.registerLazySingleton<VideoReportStorage>(() => VideoReportStorage());
  sl.registerLazySingleton<VideoReportUsage>(() => VideoReportUsage());
  sl.registerLazySingleton<VideoImportService>(
      () => VideoImportService(tools: sl(), storage: sl()));
  sl.registerLazySingleton<FormAnalysisRunner>(() => FormAnalysisRunner(
      storage: sl(), tools: sl(), service: sl(), usage: sl()));
  sl.registerLazySingleton<VideoReportRunner>(() => VideoReportRunner(
      videos: sl(), storage: sl(), service: sl(), usage: sl(), tools: sl()));
  // Repair after a crash or a cleared file; nothing waits on it.
  unawaited(sl<ExerciseVideoStorage>().cleanUp());
  // Tell the user when a report finishes, wherever they are (designs 54, 54b).
  // Listening starts before resume(), so a report finished while the app was
  // closed is announced too.
  // ── Notifications inbox (designs 44 to 46b) ───────────────────────────────
  // Registered before the report alerts, which add finished reports to it.
  sl.registerLazySingleton<NotificationCenter>(() => NotificationCenter(
        store: HiveNotificationStore(),
        cloud: DioNotificationCloud(),
        alerts: LocalPhoneAlerts(prepare: () => sl<MotivationNotificationService>().init()),
      ));
  sl.registerLazySingleton<VideoReportNotifier>(() => VideoReportNotifier());
  sl.registerLazySingleton<VideoReportAlerts>(() => VideoReportAlerts(
        runner: sl(),
        videos: sl(),
        notifier: sl(),
        reports: sl(),
        inbox: sl(),
        navigatorKey: ScreenPaths.rootNavigatorKey,
        canShow: () => ScreenPaths.pastSignIn,
      ));
  sl<VideoReportAlerts>().start();
  // The video reports that were being made when the app closed carry on.
  unawaited(sl<VideoReportRunner>().resume());

  sl.registerLazySingleton<ComplimentaryAccess>(
      () => ComplimentaryAccess(sl()));
  sl.registerLazySingleton<AccessPolicy>(
      () => AccessPolicy(sl(), sl(), devUnlocked: AccessPolicy.debugFreePro));
  sl.registerLazySingleton<BillingBootstrap>(
      () => BillingBootstrap(subs: sl(), supabase: sl(), complimentary: sl()));

  // ── Analytics (PostHog) ───────────────────────────────────────────────────
  // Real analytics only when POSTHOG_API_KEY is set; otherwise a no-op, so
  // development builds and tests send nothing. Started from main().
  sl.registerLazySingleton<AnalyticsService>(() =>
      Constant.posthogApiKey.isEmpty
          ? NoopAnalyticsService()
          : PostHogAnalyticsService(
              apiKey: Constant.posthogApiKey,
              host: Constant.posthogHost,
            ));

  // ── Motivation reminders ──────────────────────────────────────────────────
  sl.registerLazySingleton<MotivationNotificationService>(
      () => MotivationNotificationService());
  sl.registerLazySingleton<MotivationRemoteService>(
      () => MotivationRemoteService());
  sl.registerFactory<MotivationViewModel>(() => MotivationViewModel(
        remote: sl(),
        notifications: sl(),
      ));

  // Feeds the inbox from billing, the plan, the daily motivation and the
  // server. Started at the end of initDI, once everything it reads exists.
  sl.registerLazySingleton<NotificationFeeds>(() => NotificationFeeds(
        center: sl(),
        subs: sl(),
        access: sl(),
        // Looked up when the feeds are first used (at the end of initDI), after
        // Supabase.initialize below. Reading it here, earlier, would crash.
        supabase: sl<SupabaseClient>(),
      ));
  // A closure, so the feeds are not created until a schedule actually changes.
  sl<MotivationNotificationService>().onScheduled =
      (scheduled) => sl<NotificationFeeds>().motivationScheduled(scheduled);

  // Generate a one-time nonce for Google Sign-In → Supabase ID-token exchange.
  // GIDSignIn 9.x embeds the nonce hash in the ID token; Supabase verifies by
  // re-hashing the raw nonce we pass to signInWithIdToken().
  final rawNonce = List.generate(
    32,
    (_) => '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'[
        Random.secure().nextInt(62)],
  ).join();
  final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();

  sl.registerLazySingleton<String>(() => rawNonce, instanceName: 'googleNonce');

  await GoogleSignIn.instance.initialize(
    clientId: Platform.isAndroid ? Constant.oauthAndroidClient : Constant.iosClient,
    serverClientId: Constant.oauthWebClient,
    nonce: hashedNonce,
  );

  await Supabase.initialize(
    url: Constant.supabaseUrl.toString(),
    anonKey: Constant.supabaseAnonKey.toString(),
  );

  sl.registerLazySingleton(() => Supabase.instance.client);

  // ── Auth ────────────────────────────────────────────────────────────────
  sl.registerLazySingleton<AuthRemoteDataSource>(
    () => AuthRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<AuthRepository>(
    () => AuthRepositoryImpl(sl(), sl(), sl()),
  );
  sl.registerLazySingleton(() => SignInWithGoogle(sl()));
  sl.registerLazySingleton(() => SignInWithApple(sl()));
  sl.registerLazySingleton(() => SignInWithGmail(sl()));
  sl.registerLazySingleton(() => SignUpWithEmail(sl()));
  sl.registerLazySingleton(() => SignInWithEmail(sl()));
  sl.registerLazySingleton(() => SignOut(sl()));
  sl.registerLazySingleton(() => GetCurrentUser(sl()));
  sl.registerLazySingleton(() => DeleteAccount(sl()));
  sl.registerFactory(() => AuthViewModel(
        signInWithGoogle: sl(),
        signInWithApple: sl(),
        signInWithGmail: sl(),
        signUpWithEmail: sl(),
        signInWithEmail: sl(),
        signOut: sl(),
        getCurrentUser: sl(),
        deleteAccount: sl(),
      ));

  // ── Home ─────────────────────────────────────────────────────────────────
  sl.registerLazySingleton<WorkoutPlanRemoteDataSource>(
    () => WorkoutPlanRemoteDataSource(),
  );
  sl.registerLazySingleton<HomeRepository>(
    () => HomeRepositoryImpl(sl()),
  );
  sl.registerLazySingleton(() => UploadImageUseCase(sl()));
  sl.registerLazySingleton(() => GetBaseInfoUseCase(sl()));
  sl.registerFactory(() => UploadViewModel(
        uploadImageUseCase: sl(),
        getBaseInfoUseCase: sl(),
      ));

  // ── Storage ───────────────────────────────────────────────────────────────
  sl.registerLazySingleton<LocalStorageDataSource>(
    () => LocalStorageDataSourceImpl(),
  );
  sl.registerLazySingleton<FileStorageDataSource>(
    () => FileStorageDataSourceImpl(),
  );
  sl.registerLazySingleton<WorkoutPlanSyncDataSource>(
    () => WorkoutPlanSyncDataSourceImpl(),
  );
  sl.registerLazySingleton<StorageRepository>(
    () => StorageRepositoryImpl(
      localDataSource: sl(),
      fileDataSource: sl(),
      syncDataSource: sl(),
    ),
  );
  sl.registerLazySingleton(() => SaveFitnessPlanUsecase(sl()));
  sl.registerLazySingleton(() => GetAllFitnessPlansUsecase(sl()));
  sl.registerLazySingleton(() => GetFitnessPlanByIdUsecase(sl()));
  sl.registerLazySingleton(() => DeleteFitnessPlanUsecase(sl()));
  sl.registerLazySingleton(() => UpdateFitnessPlanUsecase(sl()));
  // One instance: the home screen and the programs screen show the same
  // update state, and it owns no widgets.
  sl.registerLazySingleton<CoachReviewer>(() => DioCoachReviewer());
  sl.registerLazySingleton<PlanAdapter>(() => DioPlanAdapter());
  sl.registerLazySingleton<SessionNoteStore>(() => HiveSessionNoteStore());
  sl.registerLazySingleton<ExerciseCoach>(() => DioExerciseCoach());
  sl.registerLazySingleton<CheckInStore>(() => HiveCheckInStore());
  // ── The energy bot ────────────────────────────────────────────────────────
  sl.registerLazySingleton<EnergyResponder>(() => DioEnergyCoach());
  sl.registerLazySingleton(() => BotSettingsController(HiveBotSettingsStore()));
  sl.registerLazySingleton(() => ProgressionViewModel(
        history: sl<ExerciseHistoryService>(),
        store: HiveProgressionStore(),
        updatePlan: sl(),
        coach: sl<CoachReviewer>(),
        adapter: sl<PlanAdapter>(),
        notes: sl<SessionNoteStore>(),
        coachAllowed: () => sl<AccessPolicy>().canUse(PremiumFeature.coachReview),
        activeGoal: () async => (await sl<BodyTrackingRepository>().load()).goal,
      ));

  // ── Body tracking: goal, weight log, measurements ─────────────────────────
  sl.registerLazySingleton<BodyTrackingRepository>(() => BodyTrackingRepository(
        remote: DioBodyTrackingRemote(),
        store: HiveBodyTrackingStore(),
        legacyWeightKg: LegacyWeight.readKg,
        currentUserId: () => sl<GetCurrentUser>().call()?.id,
      ));
  sl.registerLazySingleton(() => AnalyticsViewModel(
        repo: sl<BodyTrackingRepository>(),
        history: sl<ExerciseHistoryService>(),
        latestScan: () async {
          final all = await BodyScanStorage().getAll();
          return all.isEmpty ? null : ScanMapper.fromStored(all.first);
        },
        canUse: (f) => sl<AccessPolicy>().canUse(f),
      ));
  sl.registerLazySingleton(() => UpdateSyncStatusUsecase(sl()));
  sl.registerLazySingleton(() => GetUnsyncedPlansUsecase(sl()));

  // ── Fitness user data ─────────────────────────────────────────────────────
  // Redirected to use WorkoutLogRemoteDataSource — the old `user_data`
  // Supabase table does not exist; session data lives in workout_sessions.
  sl.registerLazySingleton<UserDataRepository>(
    () => UserDataRepositoryImpl(sl<WorkoutLogRemoteDataSource>()),
  );
  sl.registerLazySingleton(() => GetUserStreakUsecase(sl()));
  sl.registerLazySingleton(() => UpdateWorkoutCompletionUsecase(sl()));
  sl.registerLazySingleton(() => GetCompletedDatesUsecase(sl()));
  sl.registerLazySingleton(() => GetUserDataUsecase(sl()));
  sl.registerFactory(() => FitnessViewModel(
        getAllFitnessPlansUsecase: sl(),
        // Same pair the analytics page uses, so both derive the streak from
        // the same completed-session data.
        getUserDataUsecase: sl(),
        getCurrentUser: sl(),
      ));

  // ── Chat ──────────────────────────────────────────────────────────────────
  // Each chat context gets its own WebSocket connection + repository.
  // 'onboarding' — goal-setting / plan-building chat (decide.dart → /chat route)
  // 'workout'    — in-session coach chat (fitness page modal, has workout plan)
  // 'agent'      — personalised agent using /ws/agent (loads user data from DB)

  ChatViewModel makeChatViewModel(String context) {
    final repo = ChatRepositoryImpl(remoteDataSource: ChatRemoteDataSourceImpl());
    return ChatViewModel(
      connectChatUsecase:    ConnectChatUsecase(repo),
      disconnectChatUsecase: DisconnectChatUsecase(repo),
      sendMessageUsecase:    SendMessageUsecase(repo),
      chatRepository:        repo,
      chatContext:           context,
    );
  }

  ChatViewModel makeAgentViewModel() {
    final repo = ChatRepositoryImpl(remoteDataSource: AgentWsDataSource());
    return ChatViewModel(
      connectChatUsecase:    ConnectChatUsecase(repo),
      disconnectChatUsecase: DisconnectChatUsecase(repo),
      sendMessageUsecase:    SendMessageUsecase(repo),
      chatRepository:        repo,
      chatContext:           'agent',
    );
  }

  sl.registerFactory<ChatViewModel>(
    () => makeChatViewModel('onboarding'),
    instanceName: 'onboarding',
  );
  sl.registerFactory<ChatViewModel>(
    () => makeAgentViewModel(),
    instanceName: 'agent',
  );

  // ── Exercise API ──────────────────────────────────────────────────────────
  sl.registerLazySingleton<SupabaseRemoteDataSource>(
    () => SupabaseRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<AgentRemoteDataSource>(
    () => AgentRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<ExerciseRemoteDataSource>(
    () => ExerciseRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<ExerciseRepository>(
    () => ExerciseRepositoryImpl(remoteDataSource: sl()),
  );
  sl.registerLazySingleton(() => SearchExercisesUsecase(sl()));
  sl.registerLazySingleton(() => GetExerciseByIdUsecase(sl()));

  // ── YouTube API ───────────────────────────────────────────────────────────
  sl.registerLazySingleton<YouTubeRemoteDataSource>(
    () => YouTubeRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<YouTubeRepository>(
    () => YouTubeRepositoryImpl(remoteDataSource: sl()),
  );
  sl.registerLazySingleton(() => SearchYouTubeVideosUsecase(sl()));

  // ── Nutrition ─────────────────────────────────────────────────────────────
  sl.registerLazySingleton<NutritionRemoteDataSource>(
    () => NutritionRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<NutritionLocalDataSource>(
    () => NutritionLocalDataSourceImpl(),
  );
  sl.registerLazySingleton<NutritionRepository>(
    () => NutritionRepositoryImpl(
      remoteDataSource: sl(),
      localDataSource: sl(),
    ),
  );
  sl.registerLazySingleton(() => AnalyzeFoodUseCase(sl()));
  sl.registerLazySingleton(() => SaveNutritionAnalysisUseCase(sl()));
  sl.registerLazySingleton(() => GetAllNutritionAnalysesUseCase(sl()));
  sl.registerLazySingleton(() => GetNutritionAnalysisByIdUseCase(sl()));
  sl.registerLazySingleton(() => DeleteNutritionAnalysisUseCase(sl()));
  sl.registerFactory(() => NutritionViewModel(
        analyzeFoodUseCase: sl(),
        saveNutritionAnalysisUseCase: sl(),
        getAllNutritionAnalysesUseCase: sl(),
        getNutritionAnalysisByIdUseCase: sl(),
        deleteNutritionAnalysisUseCase: sl(),
      ));

  // ── Workout Logs ──────────────────────────────────────────────────────────
  sl.registerLazySingleton<WorkoutLogRemoteDataSource>(
    () => WorkoutLogRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<WorkoutLogRepository>(
    () => WorkoutLogRepositoryImpl(sl()),
  );
  sl.registerFactory(() => WorkoutLogViewModel(sl()));

  // ── Profile ───────────────────────────────────────────────────────────────
  sl.registerLazySingleton<ProfileLocalDataSource>(
    () => ProfileLocalDataSourceImpl(),
  );
  sl.registerLazySingleton<ProfileRemoteDataSource>(
    () => ProfileRemoteDataSourceImpl(),
  );
  sl.registerLazySingleton<ProfileRepository>(
    () => ProfileRepositoryImpl(
      localDataSource: sl(),
      remoteDataSource: sl(),
      getCurrentUser: sl(),
    ),
  );
  sl.registerLazySingleton(() => GetProfileUseCase(sl()));
  sl.registerFactory(() => ProfileViewModel(
        getProfileUseCase: sl(),
      ));

  // Last, so everything the inbox reads is registered.
  sl<NotificationFeeds>().start();
}
