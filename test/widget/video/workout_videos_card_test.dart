import 'package:fitness/ui/features/analytic/views/workout_videos_card.dart';
import 'package:fitness/ui/features/profile/views/workout_videos_page.dart';
import 'package:fitness/ui/features/video/views/video_catalog_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/video_test_env.dart';

void main() {
  late VideoTestEnv env;
  setUp(() async => env = await VideoTestEnv.create());
  tearDown(() async => env.dispose());

  Future<void> show(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: WorkoutVideosCard(storage: env.storage))),
    ));
    await t.pump();
    await t.pump();
  }

  testWidgets('with no videos it says how to get one', (t) async {
    await show(t);
    expect(find.text('Workout videos'), findsOneWidget);
    expect(find.text('None yet'), findsOneWidget);
    expect(find.text('Film a set to check your form'), findsOneWidget);
    expect(find.text('See all'), findsNothing);
  });

  testWidgets('shows the newest videos, with the count and size', (t) async {
    await t.runAsync(() async {
      await env.add('Squat', at: DateTime(2026, 12, 1));
      await env.add('Row', at: DateTime(2026, 12, 10));
    });
    await show(t);
    expect(find.textContaining('2 videos · '), findsOneWidget);
    expect(find.byType(VideoCatalogCard), findsNWidgets(2));
    expect(find.text('See all'), findsOneWidget);
  });

  testWidgets('past six it offers the rest, and See all opens the full list', (t) async {
    await t.runAsync(() async {
      for (var i = 0; i < 8; i++) {
        await env.add('Lift $i', at: DateTime(2026, 12, 1 + i));
      }
    });
    await show(t);
    expect(find.byType(VideoCatalogCard), findsWidgets);
    await t.scrollUntilVisible(find.text('+2'), 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)));
    expect(find.text('+2'), findsOneWidget);

    await t.tap(find.text('See all').first);
    await t.pumpAndSettle();
    expect(find.byType(WorkoutVideosPage), findsOneWidget);
  });

  testWidgets('a video saved while it is showing appears without a reload', (t) async {
    await show(t);
    expect(find.text('None yet'), findsOneWidget);
    await t.runAsync(() async => env.add('Squat'));
    await t.pump();
    await t.pump();
    expect(find.byType(VideoCatalogCard), findsOneWidget);
  });
}
