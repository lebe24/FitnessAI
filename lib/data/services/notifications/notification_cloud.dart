import 'package:dio/dio.dart';
import 'package:fitness/domain/models/app_notification.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The server side of the inbox: messages from the BeFit team and the AI coach.
abstract class NotificationCloud {
  /// Newest first. Throws when the server cannot be reached; the inbox then
  /// shows what it last saw.
  Future<List<AppNotification>> fetch();
  Future<void> markRead(List<String> ids);
  Future<void> markAllRead();
  Future<void> remove(String id);
}

class DioNotificationCloud implements NotificationCloud {
  final Dio _dio;

  DioNotificationCloud({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: Constant.backendUrl,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
            )) {
    _dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final session = Supabase.instance.client.auth.currentSession;
      if (session != null) options.headers['Authorization'] = 'Bearer ${session.accessToken}';
      handler.next(options);
    }));
  }

  static const _path = '/api/v1/notifications';

  bool get _signedIn => Supabase.instance.client.auth.currentSession != null;

  @override
  Future<List<AppNotification>> fetch() async {
    if (!_signedIn) return const [];
    try {
      final res = await _dio.get(_path, queryParameters: {'limit': 50});
      final items = res.data is Map ? (res.data as Map)['items'] : null;
      if (items is! List) return const [];
      return items.whereType<Map>().map(AppNotification.fromServer).whereType<AppNotification>().toList();
    } on DioException catch (e) {
      // A server without the inbox yet has nothing to show; that is not a failure.
      if (e.response?.statusCode == 404) return const [];
      rethrow;
    }
  }

  @override
  Future<void> markRead(List<String> ids) async {
    if (ids.isEmpty || !_signedIn) return;
    await _dio.post('$_path/read', data: {'ids': ids});
  }

  @override
  Future<void> markAllRead() async {
    if (!_signedIn) return;
    await _dio.post('$_path/read', data: {'all': true});
  }

  @override
  Future<void> remove(String id) async {
    if (!_signedIn) return;
    try {
      await _dio.delete('$_path/$id');
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow; // already gone
    }
  }
}
