import 'dart:io';

import 'package:fitness/data/models/body/scan_mapper.dart';
import 'package:fitness/data/services/fitness/body_composition_service.dart';
import 'package:fitness/data/services/fitness/body_scan_storage.dart';
import 'package:fitness/data/services/fitness/progress_photo_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const _report = <String, dynamic>{
  'analysis': {
    'body_type': 'mesomorph',
    'physique_scores': {'overall': 55},
    'composition': {'estimated_body_fat_pct': 22.5},
    'muscle_map': {
      'upper_body': {
        'chest': {'score': 7}
      }
    },
  }
};

void main() {
  late Directory dir;
  late File camera;
  late ProgressPhotoService photos;
  final at = DateTime(2026, 11, 19, 8);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('report');
    Hive.init(dir.path);
    camera = File('${dir.path}/camera.jpg')..writeAsBytesSync([1, 2, 3]);
    photos = ProgressPhotoService(documents: () async => dir.path);
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> save() => photos.saveReport(image: camera, report: _report, scannedAt: at);

  test('keeps the report and its own copy of the picture, past a restart', () async {
    await save();
    camera.deleteSync();
    await Hive.close();
    Hive.init(dir.path);

    final photo = (await photos.getAllPhotos()).single;
    expect(photo.takenAt, at);
    expect(File(photo.localPath).readAsBytesSync(), [1, 2, 3]);
    expect(photo.report!.physiqueScores.overall, 55);
    expect(photo.report!.composition.bodyFatPct, 22.5);
    expect(photo.report!.muscleMap.upperBody.chest.score, 7);
  });

  test('saving the same scan twice keeps one', () async {
    await save();
    await save();
    expect(await photos.getAllPhotos(), hasLength(1));
  });

  test('screens are told of a save and a delete, and the picture goes too', () async {
    final before = ProgressPhotoService.changes.value;
    await save();
    final photo = (await photos.getAllPhotos()).single;
    await photos.deletePhoto(photo);
    expect(ProgressPhotoService.changes.value, before + 2);
    expect(File(photo.localPath).existsSync(), isFalse);
    expect(await photos.getAllPhotos(), isEmpty);
  });

  test('an ordinary photo has no report', () async {
    await photos.addPhoto(id: '1', relativePath: 'progress_photos/1.jpg', takenAt: at);
    expect((await photos.getAllPhotos()).single.report, isNull);
  });

  test('a missing picture saves nothing', () async {
    camera.deleteSync();
    await expectLater(save(), throwsA(isA<FileSystemException>()));
    expect(await photos.getAllPhotos(), isEmpty);
  });

  test('the last scan can still be read for Stats after a restart', () async {
    await BodyScanStorage().save(BodyCompositionResult.fromJson(_report), camera.path);
    await Hive.close();
    Hive.init(dir.path);
    final stored = (await BodyScanStorage().getAll()).first;
    expect(ScanMapper.fromStored(stored)?.overall, 55);
  });
}
