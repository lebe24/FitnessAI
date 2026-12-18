import 'package:dio/dio.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum RequestCategory {
  feature('feature', 'Feature Idea'),
  bug('bug', 'Bug Report'),
  improvement('improvement', 'Improvement'),
  other('other', 'Other');

  final String api;
  final String label;
  const RequestCategory(this.api, this.label);
}

/// Sends a feature request to the BeFit database. The server reads who sent it
/// from the sign-in token, so a request cannot be filed under someone else.
class FeatureRequestService {
  /// The longest the server takes.
  static const maxTitle = 120;
  static const maxDetails = 2000;

  final Dio? _given;

  /// Built on first use, as it needs the app's settings loaded.
  late final Dio _dio = _given ?? _build();

  FeatureRequestService({Dio? dio}) : _given = dio;

  static Dio _build() {
    final dio = Dio(BaseOptions(
      baseUrl: Constant.backendUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ));
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) {
          options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        }
        options.headers['Content-Type'] = 'application/json';
        handler.next(options);
      },
    ));
    return dio;
  }

  /// Throws when the request was not saved.
  Future<void> send({
    required RequestCategory category,
    required String title,
    required String details,
  }) async {
    await _dio.post('/api/v1/feature-requests', data: {
      'category': category.api,
      'title': title.trim(),
      'details': details.trim(),
    });
  }
}
