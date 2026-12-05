import 'dart:async';
import 'dart:io';

import 'package:fitness/data/services/energy/bot_settings_store.dart';
import 'package:fitness/data/services/chat/chat_history_storage.dart';
import 'package:fitness/domain/energy/bot_settings.dart';
import 'package:fitness/domain/models/chat_message.dart';
import 'package:fitness/domain/models/chat_response.dart';
import 'package:fitness/domain/models/user.dart';
import 'package:fitness/domain/repositories/auth_repository.dart';
import 'package:fitness/domain/repositories/chat_repository.dart';
import 'package:fitness/domain/use_cases/auth/get_current_user.dart';
import 'package:fitness/domain/use_cases/chat/connect_chat_usecase.dart';
import 'package:fitness/domain/use_cases/chat/disconnect_chat_usecase.dart';
import 'package:fitness/domain/use_cases/chat/send_message_usecase.dart';
import 'package:fitness/ui/core/di.dart';
import 'package:fitness/ui/features/chat/view_models/chat_view_model.dart';
import 'package:fitness/ui/features/chat/views/agent_chat_page.dart';
import 'package:fitness/ui/features/energy/view_models/bot_settings_controller.dart';
import 'package:fitness/ui/features/energy/views/bot_mascot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive_flutter/hive_flutter.dart';

class _NoAuth implements AuthRepository {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Me extends GetCurrentUser {
  _Me() : super(_NoAuth());
  @override
  UserEntity? call() => UserEntity(id: 'u1', email: 'sam@example.com');
}

class _FakeChat implements ChatRepository {
  final _incoming = StreamController<ChatMessageEntity>.broadcast();
  final sent = <String>[];

  void reply(String text) => _incoming.add(ChatMessageEntity(
        id: 'r${sent.length}',
        message: text,
        userId: 'u1',
        timestamp: DateTime.now(),
        isFromUser: false,
      ));

  @override
  Future<void> connect(String userId, String userName, {Map<String, dynamic>? workoutPlan}) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<ChatResponseEntity> sendMessage({required String message, required String userId}) async {
    sent.add(message);
    return const ChatResponseEntity(message: '');
  }

  @override
  Stream<ChatMessageEntity> get messageStream => _incoming.stream;
  @override
  bool get isConnected => true;
}

/// Lets the page connect and the animations finish.
Future<void> _settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 600));
}

Future<_FakeChat> _open(WidgetTester t, BotSettings bot) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  await sl.reset();
  final chat = _FakeChat();
  sl.registerSingleton<GetCurrentUser>(_Me());
  sl.registerSingleton<BotSettingsController>(BotSettingsController(MemoryBotSettingsStore(bot)));
  sl.registerFactory<ChatViewModel>(
    () => ChatViewModel(
      connectChatUsecase: ConnectChatUsecase(chat),
      disconnectChatUsecase: DisconnectChatUsecase(chat),
      sendMessageUsecase: SendMessageUsecase(chat),
      chatRepository: chat,
      chatContext: 'agent',
    ),
    instanceName: 'agent',
  );
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const MaterialApp(home: AgentChatPage()));
  await _settle(t);
  return chat;
}

void main() {
  setUpAll(() async {
    // Opened here, outside the test clock, so the page finds the box ready.
    Hive.init(Directory.systemTemp.createTempSync('chat_test').path);
    await ChatHistoryStorage.init();
  });

  testWidgets('the header and welcome use the chosen bot, its name and its mascot', (t) async {
    await _open(t, const BotSettings(name: 'Ember', mascot: BotMascot.robot));

    expect(find.text('Ember'), findsWidgets);
    expect(find.textContaining("I'm Ember"), findsOneWidget);
    final mascots = t.widgetList<BotMascotView>(find.byType(BotMascotView));
    expect(mascots, isNotEmpty);
    expect(mascots.every((m) => m.mascot == BotMascot.robot), isTrue);
  });

  testWidgets('suggestions ask about the plan and workouts, with no stray text', (t) async {
    await _open(t, const BotSettings());

    expect(find.text('How did my last workout go?'), findsOneWidget);
    expect(find.text('Am I getting stronger?'), findsOneWidget);
    expect(find.textContaining('running pace'), findsNothing);
    expect(find.textContaining('progress? z'), findsNothing);
  });

  testWidgets('a suggestion is sent and the reply is shown under the bot name', (t) async {
    final chat = await _open(t, const BotSettings(name: 'Ember'));

    await t.tap(find.text('Show me my workout plan'));
    await _settle(t);
    expect(chat.sent, ['Show me my workout plan']);

    chat.reply('Today is lower body.');
    await _settle(t);
    await t.pump(const Duration(seconds: 4));

    expect(find.textContaining('Today is lower body'), findsOneWidget);
    expect(find.text('BeFit Coach'), findsNothing);
    expect(find.text('Ember'), findsWidgets);
  });
}
