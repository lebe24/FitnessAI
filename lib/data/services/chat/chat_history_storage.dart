import 'package:fitness/data/models/chat/chat_message_model.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Helper class to save and load chat history for specific dates
class ChatHistoryStorage {
  static const String _boxName = 'chat_history';
  static Box<Map>? _box;

  static Future<Box<Map>> get _boxInstance async {
    // Reopen rather than hand back a closed handle: the cached box outlives
    // anything that closes Hive, and every call through it then throws
    // "Box has already been closed" into the catch blocks below — which look
    // exactly like having no history.
    final box = _box;
    if (box != null && box.isOpen) return box;
    return _box = await Hive.openBox<Map>(_boxName);
  }

  /// Get storage key for a specific date and chat context.
  static String _getStorageKey(String userId, DateTime date, {String context = 'chat'}) {
    final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return '${userId}_${context}_$dateStr';
  }

  /// Save chat messages for a specific date and context.
  static Future<void> saveChatHistory(
    String userId,
    DateTime date,
    List<ChatMessageModel> messages, {
    String context = 'chat',
  }) async {
    try {
      final box = await _boxInstance;
      final key = _getStorageKey(userId, date, context: context);
      final messagesJson = messages.map((msg) => msg.toJson()).toList();
      await box.put(key, {
        'userId': userId,
        'date': date.toIso8601String(),
        'messages': messagesJson,
        'lastUpdated': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('Error saving chat history: $e');
    }
  }

  /// Load chat messages for a specific date and context.
  static Future<List<ChatMessageModel>> loadChatHistory(
    String userId,
    DateTime date, {
    String context = 'chat',
  }) async {
    try {
      final box = await _boxInstance;
      final key = _getStorageKey(userId, date, context: context);
      final data = box.get(key);
      
      if (data == null) return [];
      
      final messagesJson = data['messages'] as List<dynamic>?;
      if (messagesJson == null) return [];

      return messagesJson
          .whereType<Map>()
          // Hive hands back Map<dynamic, dynamic>, so casting to
          // Map<String, dynamic> threw on every load — and the catch below
          // turned that into an empty list, silently losing the whole
          // conversation each time the chat was reopened.
          .map((json) => ChatMessageModel.fromJson(
              Map<String, dynamic>.from(json)))
          .toList();
    } catch (e) {
      debugPrint('Error loading chat history: $e');
      return [];
    }
  }

  /// Clear chat history for a specific date and context.
  static Future<void> clearChatHistory(String userId, DateTime date, {String context = 'chat'}) async {
    try {
      final box = await _boxInstance;
      final key = _getStorageKey(userId, date, context: context);
      await box.delete(key);
    } catch (e) {
      debugPrint('Error clearing chat history: $e');
    }
  }

  /// Initialize the storage box
  static Future<void> init() async {
    await _boxInstance;
  }
}


