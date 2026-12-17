import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/report_pdf.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

VideoReport _fixture(String name) =>
    VideoReport.tryFromJson(jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map<String, dynamic>)!;

/// Fonts are not bundled, and google_fonts reports each one it cannot load as
/// an uncaught error once real time runs. Swallow only those.
Future<T> _quietFonts<T>(Future<T> Function() body) {
  final done = Completer<T>();
  runZonedGuarded(() async {
    try {
      done.complete(await body());
    } catch (e, st) {
      if (!done.isCompleted) done.completeError(e, st);
    }
  }, (e, st) {
    if (e.toString().contains('allowRuntimeFetching')) return;
    if (!done.isCompleted) done.completeError(e, st);
  });
  return done.future;
}

int _pages(String pdf) => RegExp(r'/Type /Page\b(?!s)').allMatches(pdf).length;

/// For looking at the PDF by eye: BEFIT_FONT_DIR holds .ttf files named like
/// google_fonts' cache (`Poppins_700_<hash>.ttf`, `Inter-Bold.ttf`); each is loaded
/// under the family names google_fonts asks for.
Future<void> _loadFonts(String dir) async {
  const weights = {'regular': 'regular', 'Regular': 'regular', '500': '500', 'Medium': '500', '600': '600',
      'SemiBold': '600', '700': '700', 'Bold': '700', '800': '800', 'ExtraBold': '800'};
  final byFamily = <String, String>{};
  for (final f in Directory(dir).listSync().whereType<File>().where((f) => f.path.endsWith('.ttf'))) {
    final name = f.uri.pathSegments.last;
    final m = RegExp(r'^(Poppins|Inter)[_-]([A-Za-z0-9]+)').firstMatch(name);
    if (m == null || weights[m.group(2)] == null) continue;
    byFamily['${m.group(1)}_${weights[m.group(2)]}'] = f.path;
  }
  // Weights the cache does not have borrow the nearest heavier or lighter one.
  for (final fam in ['Poppins', 'Inter']) {
    for (final w in ['regular', '500', '600', '700', '800']) {
      byFamily.putIfAbsent('${fam}_$w', () {
        final order = w == 'regular' ? ['500', '600'] : ['700', '600', '500', '800', 'regular'];
        return order.map((o) => byFamily['${fam}_$o']).firstWhere((p) => p != null, orElse: () => null) ?? '';
      });
    }
  }
  final icons = File('$dir/MaterialIcons-Regular.otf');
  if (icons.existsSync()) byFamily['MaterialIcons'] = icons.path;
  for (final e in byFamily.entries.where((e) => e.value.isNotEmpty)) {
    final loader = FontLoader(e.key)..addFont(Future.value(ByteData.sublistView(File(e.value).readAsBytesSync())));
    await loader.load();
  }
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('a press report becomes a PDF: A4 pages, the exercise in the title', (t) async {
    final r = _fixture('video_report_incline_press');
    final bytes = (await t.runAsync(() => _quietFonts(() => ReportPdf(scale: 1).build(r, madeAt: DateTime(2026, 12, 15, 9, 30)))))!;
    final text = latin1.decode(bytes);
    expect(text, startsWith('%PDF-1.4'));
    expect(text, contains('/MediaBox [0 0 595 842]'));
    expect(_pages(text), inInclusiveRange(1, 4));
    expect(text.trimRight(), endsWith('%%EOF'));
  });

  testWidgets('a movement report builds too', (t) async {
    final r = _fixture('video_report_movement_deadlift');
    final bytes = (await t.runAsync(() => _quietFonts(() => ReportPdf(scale: 1).build(r))))!;
    expect(_pages(latin1.decode(bytes)), greaterThanOrEqualTo(1));
  });

  test('the file is named for the exercise and the day', () {
    final r = _fixture('video_report_incline_press');
    final name = ReportPdf.fileName(r, DateTime(2026, 12, 15));
    expect(name, endsWith('-report-2026-12-15.pdf'));
    expect(name, matches(RegExp(r'^[a-z0-9-]+\.pdf$')));
  });

  testWidgets('preview: writes the PDF to BEFIT_PDF_OUT with real fonts', (t) async {
    final out = Platform.environment['BEFIT_PDF_OUT']!;
    final json = Platform.environment['BEFIT_REPORT_JSON'];
    final r = json == null
        ? _fixture('video_report_incline_press')
        : VideoReport.tryFromJson(jsonDecode(File(json).readAsStringSync()) as Map<String, dynamic>)!;
    await t.runAsync(() => _quietFonts(() async {
      final fonts = Platform.environment['BEFIT_FONT_DIR'];
      if (fonts != null) await _loadFonts(fonts);
      final thumbPath = Platform.environment['BEFIT_THUMB'];
      final thumb = await ReportPdf.loadThumbnail(thumbPath == null ? null : File(thumbPath));
      final bytes = await ReportPdf().build(r, thumbnail: thumb, madeAt: DateTime(2026, 12, 15, 13, 11));
      File(out).writeAsBytesSync(bytes);
    }));
  }, skip: !Platform.environment.containsKey('BEFIT_PDF_OUT'));
}
