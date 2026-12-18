import 'package:fitness/data/services/profile/feature_request_service.dart';
import 'package:fitness/ui/features/profile/views/feature_request_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _Service extends FeatureRequestService {
  final sent = <(RequestCategory, String, String)>[];
  bool fail = false;

  @override
  Future<void> send({
    required RequestCategory category,
    required String title,
    required String details,
  }) async {
    if (fail) throw Exception('offline');
    sent.add((category, title, details));
  }
}

Future<_Service> _open(WidgetTester t) async {
  t.view.physicalSize = const Size(375 * 3, 812 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final service = _Service();
  await t.pumpWidget(MaterialApp(
    // The app's own theme fills text fields white, which the page must undo.
    theme: ThemeData.dark().copyWith(
        inputDecorationTheme: const InputDecorationTheme(filled: true, fillColor: Colors.white)),
    // A screen behind, as the profile is, to show the thanks on.
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => FeatureRequestPage(service: service))),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
  return service;
}

Future<void> _fill(WidgetTester t) async {
  await t.enterText(find.byType(TextField).at(0), 'Rest timer');
  await t.enterText(find.byType(TextField).at(1), 'Count down between sets.');
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('sends the category and words, then closes', (t) async {
    final service = await _open(t);
    await t.tap(find.text('Bug Report'));
    await _fill(t);
    await t.tap(find.text('Submit Request'));
    await t.pumpAndSettle();
    expect(service.sent.single, (RequestCategory.bug, 'Rest timer', 'Count down between sets.'));
    expect(find.byType(FeatureRequestPage), findsNothing);
    expect(find.text('Thanks! Your request has been sent.'), findsOneWidget);
  });

  testWidgets('a failure keeps what was typed', (t) async {
    final service = await _open(t);
    service.fail = true;
    await _fill(t);
    await t.tap(find.text('Submit Request'));
    await t.pumpAndSettle();
    expect(find.byType(FeatureRequestPage), findsOneWidget);
    expect(find.text('Rest timer'), findsOneWidget);
    expect(find.textContaining('could not be sent'), findsOneWidget);
  });

  testWidgets('nothing is sent while a field is empty', (t) async {
    final service = await _open(t);
    await t.tap(find.text('Submit Request'));
    await t.pumpAndSettle();
    expect(service.sent, isEmpty);
  });

  testWidgets('the fields are dark with readable text', (t) async {
    await _open(t);
    for (final field in t.widgetList<TextField>(find.byType(TextField))) {
      expect(field.decoration!.filled, isFalse);
      expect(field.style!.color, Colors.white);
    }
  });
}
