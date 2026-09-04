import 'dart:async';
import 'dart:convert';

import 'package:fitness/data/models/chat/chat_message_model.dart';
import 'package:fitness/data/models/chat/chat_response_model.dart';
import 'package:fitness/data/services/chat/agent_context_builder.dart';
import 'package:fitness/data/services/chat/chat_remote_service.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// WebSocket client for /ws/agent.
///
/// Sends the Supabase JWT so the backend can load the user's profile and
/// nutrition logs, and sends the device's own view of the active plan and
/// training analytics alongside it — see [AgentContextBuilder] for why the
/// client is the better source for those two.
class AgentWsDataSource implements ChatRemoteDataSource {
  final AgentContextBuilder _contextBuilder;

  AgentWsDataSource(this._contextBuilder);

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  final _messageController = StreamController<ChatMessageModel>.broadcast();
  bool _isConnected = false;
  String _currentUserId = '';

  @override
  Future<void> connect(
    String userId,
    String userName, {
    Map<String, dynamic>? workoutPlan, // unused — the builder resolves it
  }) async {
    if (_isConnected && _channel != null) return;
    _currentUserId = userId;

    final uri = Uri.parse(Constant.agentWsUrl);
    _channel = WebSocketChannel.connect(uri);
    await _channel!.ready;
    _isConnected = true;

    _channel!.sink.add(jsonEncode({
      'type':   'connection',
      'userId': userId,
      'token':  _token,
      ...await _contextBuilder.build(),
    }));

    _subscription = _channel!.stream.listen(
      _onData,
      onError: (error) {
        _isConnected = false;
        _messageController.addError(error);
      },
      onDone: () => _isConnected = false,
      cancelOnError: false,
    );
  }

  /// Re-send the plan and analytics on the open socket.
  ///
  /// The context is assembled once at connect, but the chat page is kept alive
  /// for the life of the app session: without this, logging a workout and
  /// coming back to the coach leaves it quoting figures from whenever the tab
  /// was first opened. A `context_update` rebuilds the agent's picture without
  /// dropping the conversation, which reconnecting would.
  @override
  Future<void> refreshContext() async {
    if (!_isConnected || _channel == null) return;
    try {
      _channel!.sink.add(jsonEncode({
        'type':   'context_update',
        'userId': _currentUserId,
        'token':  _token,
        ...await _contextBuilder.build(),
      }));
    } catch (e) {
      // A stale context is a worse answer, not a broken chat.
      debugPrint('AgentWsDataSource.refreshContext failed — $e');
    }
  }

  String get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken ?? '';

  void _onData(dynamic raw) {
    try {
      final json = jsonDecode(raw as String) as Map<String, dynamic>;
      if (json['type'] == 'typing')         return;
      if (json['type'] == 'connection_ack') return;
      if (json['type'] == 'context_ack')    return;
      if (json['type'] == 'error') {
        _messageController.addError(
          Exception(json['content'] ?? 'Unknown agent error'),
        );
        return;
      }
      if (json['type'] == 'message' ||
          json.containsKey('message') ||
          json.containsKey('content')) {
        final msg = ChatMessageModel.fromJson(json);
        if (!msg.isFromUser) _messageController.add(msg);
      }
    } catch (_) {
      _messageController.add(ChatMessageModel(
        id:         DateTime.now().millisecondsSinceEpoch.toString(),
        message:    raw.toString(),
        userId:     _currentUserId,
        timestamp:  DateTime.now(),
        isFromUser: false,
      ));
    }
  }

  @override
  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;
    await _channel?.sink.close();
    _channel    = null;
    _isConnected = false;
  }

  @override
  Future<ChatResponseModel> sendMessage({
    required String message,
    required String userId,
  }) async {
    if (!_isConnected || _channel == null) {
      throw Exception('Not connected to agent server');
    }
    _channel!.sink.add(jsonEncode({'type': 'message', 'content': message}));
    return const ChatResponseModel(message: '', planUpdated: false);
  }

  @override
  Stream<ChatMessageModel> get messageStream => _messageController.stream;

  @override
  bool get isConnected => _isConnected;

  void dispose() {
    _messageController.close();
    disconnect();
  }
}
