import 'dart:async';
import 'dart:io';

import 'package:fitness/data/models/equipment_scan_model.dart';
import 'package:fitness/data/services/fitness/equipment_scan_log.dart';
import 'package:fitness/data/services/fitness/equipment_scan_service.dart';
import 'package:fitness/domain/models/workout_plan.dart';
import 'package:fitness/ui/features/fitness/views/workout_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

const _result = EquipmentScanResult(
  equipmentName: 'Hex Dumbbells',
  equipmentCategory: 'free_weights',
  confidence: 'high',
  primaryMuscleGroups: ['chest', 'triceps'],
  alignsWithSession: true,
  alignmentReason: 'Dumbbells suit a push day.',
  matchedSessionExercises: [SessionExerciseResult(name: 'Dumbbell Press', sets: 3, reps: '8-12')],
  suggestedExercises: [
    SuggestedExerciseResult(
        name: 'Dumbbell Fly', sets: 3, reps: '10-12', targetMuscle: 'chest', why: 'Adds chest work.'),
  ],
);

class _Picker implements ImagePicker {
  final File photo;
  _Picker(this.photo);

  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #pickImage
      ? Future<XFile?>.value(XFile(photo.path))
      : super.noSuchMethod(i);
}

/// Answers only when the test says so, like a slow server.
class _Server implements EquipmentScanService {
  final answer = Completer<EquipmentScanResult>();

  @override
  Future<EquipmentScanResult> scanEquipment({
    required File image,
    required String workoutDay,
    required String workoutFocus,
    required List<Map<String, dynamic>> exercises,
    EquipmentScanLog? log,
  }) =>
      answer.future;
}

late File _photo;

Future<(_Server, List<List<Exercise>?>)> _scanning(WidgetTester t) async {
  final server = _Server();
  final closedWith = <List<Exercise>?>[];
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async => closedWith.add(await showScanEquipmentDialog(
          context,
          workoutDay: 'Friday',
          workoutFocus: 'Upper Body - Push',
          exercises: const [],
          service: server,
          picker: _Picker(_photo),
        )),
        child: const Text('open'),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  await t.tap(find.text('Open Camera'));
  await t.pump(const Duration(milliseconds: 300));
  return (server, closedWith);
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    _photo = File('${Directory.systemTemp.createTempSync('scan').path}/p.jpg')
      ..writeAsBytesSync(const [0xFF, 0xD8, 0xFF, 0xD9]);
  });

  testWidgets('a tap outside while waiting keeps the dialog, and the result appears', (t) async {
    final (server, closedWith) = await _scanning(t);
    expect(find.text('Identifying equipment…'), findsOneWidget);

    await t.tapAt(const Offset(8, 8));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Identifying equipment…'), findsOneWidget);
    expect(closedWith, isEmpty);

    server.answer.complete(_result);
    await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Hex Dumbbells'), findsOneWidget);
    expect(find.text('Dumbbell Fly'), findsOneWidget);
  });

  testWidgets('Cancel is the way out while waiting', (t) async {
    final (server, closedWith) = await _scanning(t);

    await t.tap(find.text('Cancel'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Identifying equipment…'), findsNothing);
    expect(closedWith, [null]);

    // A late answer has nowhere to go, and must not throw.
    server.answer.complete(_result);
    await t.pump(const Duration(milliseconds: 300));
  });

  testWidgets('a chosen suggestion comes back to the workout', (t) async {
    final (server, closedWith) = await _scanning(t);
    server.answer.complete(_result);
    await t.pump(const Duration(milliseconds: 300));
  
    await t.ensureVisible(find.text('Dumbbell Fly'));
    await t.tap(find.text('Dumbbell Fly'));
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(find.textContaining('to Workout'));
    await t.tap(find.textContaining('to Workout'));
    await t.pump(const Duration(milliseconds: 400));
  
    expect(closedWith.single!.map((e) => e.name), ['Dumbbell Fly']);
  });
}
