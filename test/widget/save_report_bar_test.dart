import 'dart:io';

import 'package:fitness/data/services/fitness/body_composition_service.dart';
import 'package:fitness/data/services/fitness/progress_photo_service.dart';
import 'package:fitness/ui/features/analytic/views/progress_report_widgets.dart';
import 'package:fitness/ui/features/fitness/views/body_composition_result_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _Photos extends ProgressPhotoService {
  final saved = <(String, Map<String, dynamic>, DateTime)>[];
  bool fail = false;

  @override
  Future<void> saveReport({
    required File image,
    required Map<String, dynamic> report,
    required DateTime scannedAt,
  }) async {
    if (fail) throw const FileSystemException('full');
    saved.add((image.path, report, scannedAt));
  }
}

final _result = BodyCompositionResult.fromJson({
  'analysis': {
    'physique_scores': {'overall': 55}
  }
});

Future<_Photos> _open(WidgetTester t, {bool canSave = true}) async {
  final photos = _Photos();
  await t.pumpWidget(MaterialApp(
    home: BodyCompositionResultPage(
        result: _result, imagePath: '/tmp/none.jpg', canSave: canSave, photos: photos),
  ));
  await t.pump();
  return photos;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('saving keeps the report with its picture, once', (t) async {
    final photos = await _open(t);
    await t.tap(find.text('Save report'));
    await t.pumpAndSettle();
    expect(photos.saved.single.$1, '/tmp/none.jpg');
    expect(photos.saved.single.$2, _result.rawJson);
    expect(find.text('Saved. Find it in Stats under Progress Photos.'), findsOneWidget);
    await t.tap(find.text('Saved to Progress Photos'));
    await t.pumpAndSettle();
    expect(photos.saved, hasLength(1));
  });

  testWidgets('a failed save says so and can be tried again', (t) async {
    final photos = await _open(t);
    photos.fail = true;
    await t.tap(find.text('Save report'));
    await t.pumpAndSettle();
    expect(find.text('The report could not be saved. Try again.'), findsOneWidget);
    photos.fail = false;
    await t.tap(find.text('Save report'));
    await t.pumpAndSettle();
    expect(photos.saved, hasLength(1));
  });

  testWidgets('a report read back has no save button', (t) async {
    await _open(t, canSave: false);
    expect(find.text('Save report'), findsNothing);
  });

  testWidgets('a saved photo opens its report to read, not to save again', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: ViewReportButton(report: _result, imagePath: '/tmp/none.jpg')),
    ));
    await t.tap(find.text('View report \u00b7 55/100'));
    await t.pumpAndSettle();
    expect(find.byType(BodyCompositionResultPage), findsOneWidget);
    expect(find.text('Save report'), findsNothing);
  });
}
