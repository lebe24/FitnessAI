import 'package:dio/dio.dart';
import 'package:fitness/data/services/fitness/equipment_scan_log.dart';
import 'package:fitness/data/services/fitness/equipment_scan_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _dio(DioExceptionType type, {int? status}) {
  final req = RequestOptions(path: '/api/v1/equipment/scan');
  return DioException(
    requestOptions: req,
    type: type,
    response: status == null ? null : Response(requestOptions: req, statusCode: status),
  );
}

void main() {
  group('scanFailureMessage', () {
    test('says to allow the camera when access is denied', () {
      expect(scanFailureMessage(PlatformException(code: 'camera_access_denied')),
          contains('Settings'));
    });

    test('names a timeout and a lost connection differently', () {
      expect(scanFailureMessage(_dio(DioExceptionType.receiveTimeout)), contains('too long'));
      expect(scanFailureMessage(_dio(DioExceptionType.connectionError)), contains('reach BeFit'));
    });

    test('maps the status codes the server can return', () {
      expect(scanFailureMessage(_dio(DioExceptionType.badResponse, status: 401)),
          contains('sign-in'));
      expect(scanFailureMessage(_dio(DioExceptionType.badResponse, status: 429)),
          contains('Too many'));
      expect(scanFailureMessage(_dio(DioExceptionType.badResponse, status: 500)),
          contains('Move closer'));
    });

    test('never shows raw exception text', () {
      final text = scanFailureMessage(StateError('boom'));
      expect(text, isNot(contains('boom')));
      expect(text, isNot(contains('Exception')));
    });
  });

  group('EquipmentScanLog', () {
    test('labels where and why a scan failed', () {
      expect(
          EquipmentScanLog.describe(PlatformException(code: 'camera_access_denied'),
              camera: true),
          ('camera', 'denied', null));
      expect(EquipmentScanLog.describe(_dio(DioExceptionType.receiveTimeout)),
          ('request', 'timeout', null));
      expect(EquipmentScanLog.describe(_dio(DioExceptionType.badResponse, status: 500)),
          ('request', 'http', 500));
      expect(EquipmentScanLog.describe(const EquipmentScanException('bad')),
          ('reply', 'unreadable', null));
    });
  });
}
