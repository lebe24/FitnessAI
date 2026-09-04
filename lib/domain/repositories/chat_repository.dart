import 'package:fitness/domain/models/chat_message.dart';
import 'package:fitness/domain/models/chat_response.dart';

/// Repository interface for chat functionality
abstract class ChatRepository {
  /// Connect to the WebSocket chat server
  /// [userName] is the user's name
  /// [workoutPlan] is optional workout plan data to send when connecting
  Future<void> connect(String userId, String userName, {Map<String, dynamic>? workoutPlan});

  /// Disconnect from the WebSocket chat server
  Future<void> disconnect();

  /// Rebuild the agent's picture of the user — the active plan and the
  /// training analytics — on an already-open connection.
  Future<void> refreshContext();

  /// Send a message to the chat server
  /// Returns the response from the AI agent
  Future<ChatResponseEntity> sendMessage({
    required String message,
    required String userId,
  });

  /// Stream of incoming messages from the server
  Stream<ChatMessageEntity> get messageStream;

  /// Check if the connection is active
  bool get isConnected;
}

