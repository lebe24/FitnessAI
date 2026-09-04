import 'dart:io';

import 'package:fitness/data/models/chat/chat_message_model.dart';
import 'package:fitness/data/services/chat/chat_history_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// This has to go through a real Hive box.
///
/// The bug it pins was invisible to any in-memory test: saving worked, and the
/// values only came back as `Map<dynamic, dynamic>` once they had been through
/// Hive. The cast to `Map<String, dynamic>` threw, the catch swallowed it, and
/// every reopened chat came back empty.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat_history_test');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  ChatMessageModel message(String text, {required bool fromUser}) =>
      ChatMessageModel(
        id: text.hashCode.toString(),
        message: text,
        userId: 'user-1',
        timestamp: DateTime.parse('2026-09-01T08:30:00.000Z'),
        isFromUser: fromUser,
      );

  final date = DateTime(2026, 9, 1);

  test('a saved conversation comes back after the box is reopened', () async {
    await ChatHistoryStorage.saveChatHistory('user-1', date, [
      message('how did my last session go?', fromUser: true),
      message('You moved 26,306 kg across 18 sets.', fromUser: false),
    ], context: 'agent');

    final loaded =
        await ChatHistoryStorage.loadChatHistory('user-1', date, context: 'agent');

    expect(loaded, hasLength(2), reason: 'an empty list here is the old bug');
    expect(loaded.first.message, 'how did my last session go?');
    expect(loaded.first.isFromUser, isTrue);
    expect(loaded.last.isFromUser, isFalse);
    expect(loaded.first.timestamp.toUtc(),
        DateTime.parse('2026-09-01T08:30:00.000Z'));
  });

  test('contexts are kept apart', () async {
    await ChatHistoryStorage.saveChatHistory(
        'user-1', date, [message('coach', fromUser: true)], context: 'agent');
    await ChatHistoryStorage.saveChatHistory('user-1', date,
        [message('onboarding', fromUser: true)], context: 'onboarding');

    final agent =
        await ChatHistoryStorage.loadChatHistory('user-1', date, context: 'agent');
    expect(agent.single.message, 'coach');
  });

  test('a day with no history is empty, not an error', () async {
    final loaded = await ChatHistoryStorage.loadChatHistory(
        'user-1', DateTime(2026, 8, 30));
    expect(loaded, isEmpty);
  });

  test('one unreadable entry does not discard the rest', () async {
    // Written by an older build, or corrupted — the loop must skip it.
    final box = await Hive.openBox<Map>('chat_history');
    await box.put('user-1_agent_2026-09-01', {
      'userId': 'user-1',
      'messages': [
        'not a map',
        {
          'id': '1',
          'message': 'still here',
          'userId': 'user-1',
          'timestamp': '2026-09-01T08:30:00.000Z',
          'isFromUser': true,
        },
      ],
    });

    final loaded =
        await ChatHistoryStorage.loadChatHistory('user-1', date, context: 'agent');
    expect(loaded.single.message, 'still here');
  });
}
