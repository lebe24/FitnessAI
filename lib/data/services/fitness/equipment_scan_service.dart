import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fitness/data/models/equipment_scan_model.dart';
import 'package:fitness/data/services/fitness/equipment_scan_log.dart';
import 'package:fitness/ui/core/constants/constant.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:supabase_flutter/supabase_flutter.dart' hide MultipartFile;

/// A scan that failed, with a sentence the person can act on.
class EquipmentScanException implements Exception {
  final String message;
  const EquipmentScanException(this.message);

  @override
  String toString() => message;
}

/// Turns whatever went wrong into one plain sentence for the scan dialog:
/// the raw Dio and platform text says nothing a gym-goer can use.
String scanFailureMessage(Object error) {
  if (error is EquipmentScanException) return error.message;

  if (error is PlatformException) {
    if (error.code.contains('denied') || error.code.contains('restricted')) {
      return 'BeFit cannot use the camera. Allow camera access in '
          'Settings, then try again.';
    }
    return 'The camera could not open. Try again.';
  }

  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The scan took too long. Check your connection and try again.';
      case DioExceptionType.connectionError:
        return 'Could not reach BeFit. Check your connection and try again.';
      default:
        break;
    }
    final code = error.response?.statusCode;
    if (code == 401) {
      return 'Your sign-in has expired. Sign out and back in, then try again.';
    }
    if (code == 413) return 'That photo was too large. Try again.';
    if (code == 429) return 'Too many scans in a row. Wait a minute and try again.';
    if (code != null && code >= 500) {
      return 'The coach could not read that photo. Move closer so the '
          'machine fills the frame and try again.';
    }
    if (code != null) return 'The scan was refused (error $code). Try again.';
  }
  return 'Something went wrong with that scan. Try again.';
}

class EquipmentScanService {
  late final Dio _dio;

  EquipmentScanService() {
    _dio = Dio(BaseOptions(
      baseUrl: Constant.backendUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
    ));
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final session = Supabase.instance.client.auth.currentSession;
        if (session != null) {
          options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        }
        handler.next(options);
      },
    ));
  }

  Future<EquipmentScanResult> scanEquipment({
    required File image,
    required String workoutDay,
    required String workoutFocus,
    required List<Map<String, dynamic>> exercises,
    EquipmentScanLog? log,
  }) async {
    final formData = FormData.fromMap({
      'image': await MultipartFile.fromFile(
        image.path,
        filename: 'equipment.jpg',
      ),
      'workout_day': workoutDay,
      'workout_focus': workoutFocus,
      'exercises_json': jsonEncode(exercises),
    });

    log?.line('sending to ${_dio.options.baseUrl} with ${exercises.length} planned '
        'exercises, focus "$workoutFocus", signed in: '
        '${Supabase.instance.client.auth.currentSession != null}');
    final response = await _dio.post(
      '/api/v1/equipment/scan',
      data: formData,
      options: Options(headers: {if (log != null) 'X-Scan-Id': log.id}),
    );
    log?.line('server replied ${response.statusCode}');
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      log?.line('reply is not a JSON object: ${data.runtimeType}');
      throw const EquipmentScanException(
          'The scan came back in a form the app could not read. Try again.');
    }
    try {
      return EquipmentScanResult.fromJson(data);
    } catch (e) {
      log?.line('could not read the reply ($e). Keys: ${data.keys.join(', ')}');
      throw const EquipmentScanException(
          'The scan came back incomplete. Try again, with the machine in clear view.');
    }
  }
}
