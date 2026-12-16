import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fitness/data/services/video/pdf_writer.dart';
import 'package:fitness/domain/models/video_report.dart';
import 'package:fitness/ui/features/video/views/video_report_page.dart';
import 'package:fitness/ui/features/video/views/video_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show DateFormat;

/// Builds the video report as an A4 PDF: the same sections the app shows,
/// drawn off screen (no animation), packed onto pages with a header and footer.
class ReportPdf {
  static const double pageW = 595; // A4 in points
  static const double pageH = 842;
  static const double margin = 28;
  static const double gap = 12;
  static const _bg = Color(0xFF0A0C12);

  /// Pixels per point. 2 keeps text sharp when zoomed or printed.
  final double scale;

  /// The app's layout is drawn this much smaller on paper, as printing at 86%
  /// would: phone-sized text is large on A4, and this fits the report on fewer pages.
  final double zoom;
  ReportPdf({this.scale = 2, this.zoom = 0.86});

  Future<Uint8List> build(VideoReport report, {ui.Image? thumbnail, DateTime? madeAt}) async {
    final width = pageW - margin * 2;
    final when = madeAt ?? DateTime.now();
    Future<List<_Rendered>> renderAll() async => [
          await _render(_Header(report: report, thumbnail: thumbnail, madeAt: when), width),
          for (final w in ReportSummaryView.blocks(report)) await _render(w, width),
        ];

    // Fonts load the first time a widget asks for them. If any were still
    // loading on this pass, wait for them and draw again so the PDF has them.
    var all = await renderAll();
    if (await _fontsLoaded()) {
      for (final r in all) {
        r.image.dispose();
      }
      all = await renderAll();
    }
    final header = all.first;
    final blocks = all.sublist(1);

    // Greedy packing: a block that does not fit starts a new page. A block taller
    // than a page (very long sets) is scaled down to fit one.
    const footerH = 26.0;
    final pages = <List<_Rendered>>[[]];
    var y = margin + header.height + gap;
    for (final b in blocks) {
      final room = pageH - margin - footerH - y;
      if (b.height > room && pages.last.isNotEmpty) {
        pages.add([]);
        y = margin;
      }
      pages.last.add(b);
      y += b.height + gap;
    }

    final out = <PdfImagePage>[];
    for (var i = 0; i < pages.length; i++) {
      final footer = await _render(_Footer(page: i + 1, of: pages.length), width);
      out.add(await _page(i == 0 ? header : null, pages[i], footer));
    }
    for (final b in [header, ...blocks]) {
      b.image.dispose();
    }

    final name = report.exerciseName.isEmpty ? 'Your set' : report.exerciseName;
    return PdfImageWriter.build(out, title: '$name video report', author: 'BeFit AI');
  }

  /// Waits (briefly) for fonts that started loading; true if there were any.
  static Future<bool> _fontsLoaded() async {
    try {
      final pending = await GoogleFonts.pendingFonts().timeout(const Duration(seconds: 6));
      return pending.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<PdfImagePage> _page(_Rendered? header, List<_Rendered> blocks, _Rendered footer) async {
    final w = (pageW * scale).round();
    final h = (pageH * scale).round();
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(scale);
    canvas.drawRect(const Rect.fromLTWH(0, 0, pageW, pageH), Paint()..color = _bg);
    var y = margin;
    void draw(_Rendered r, double at, {bool fit = true}) {
      final room = pageH - margin - 26 - at;
      final k = fit && r.height > room ? room / r.height : 1.0;
      final dst = Rect.fromLTWH(margin, at, r.width * k, r.height * k);
      canvas.drawImageRect(r.image, Rect.fromLTWH(0, 0, r.image.width.toDouble(), r.image.height.toDouble()), dst,
          Paint()..filterQuality = FilterQuality.high);
    }

    if (header != null) {
      draw(header, y);
      y += header.height + gap;
    }
    for (final b in blocks) {
      draw(b, y);
      y += b.height + gap;
    }
    draw(footer, pageH - margin - footer.height + 6, fit: false);

    final image = await rec.endRecording().toImage(w, h);
    footer.image.dispose();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    image.dispose();
    return PdfImagePage.fromRgba(bytes, widthPx: w, heightPx: h, widthPt: pageW, heightPt: pageH);
  }

  /// Lay [child] out [width] points wide (its own height) and paint it to an
  /// image. It is laid out at width / [zoom], then drawn at [zoom].
  Future<_Rendered> _render(Widget child, double pointsWide) async {
    final width = pointsWide / zoom;
    final boundary = RenderRepaintBoundary();
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    const tall = 12000.0;
    final renderView = RenderView(
      view: view,
      configuration: ViewConfiguration(
        logicalConstraints: BoxConstraints.tight(Size(width, tall)),
        physicalConstraints: BoxConstraints.tight(Size(width, tall)),
        devicePixelRatio: 1,
      ),
      child: RenderPositionedBox(alignment: Alignment.topLeft, child: boundary),
    );
    final pipeline = PipelineOwner()..rootNode = renderView;
    renderView.prepareInitialFrame();
    final build = BuildOwner(focusManager: FocusManager());
    final root = RenderObjectToWidgetAdapter<RenderBox>(
      container: boundary,
      child: MediaQuery(
        data: MediaQueryData(size: Size(width, tall), disableAnimations: true, textScaler: TextScaler.noScaling),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Theme(
            data: ThemeData.dark(),
            child: Material(
              type: MaterialType.transparency,
              // Unbounded height, as in the scrolling page, so each part is
              // only as tall as its content.
              child: UnconstrainedBox(
                alignment: Alignment.topLeft,
                constrainedAxis: Axis.horizontal,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      ),
    ).attachToRenderTree(build);
    build
      ..buildScope(root)
      ..finalizeTree();
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final size = boundary.size;
    final image = await boundary.toImage(pixelRatio: scale * zoom);
    // Unmount, so the widgets' state (controllers, listeners) is disposed.
    RenderObjectToWidgetAdapter<RenderBox>(container: boundary).attachToRenderTree(build, root);
    build
      ..buildScope(root)
      ..finalizeTree();
    return _Rendered(image, size.width * zoom, size.height * zoom);
  }

  /// A file name like `conventional-deadlift-report-2026-12-15.pdf`.
  static String fileName(VideoReport report, DateTime when) {
    final slug = (report.exerciseName.isEmpty ? 'video' : report.exerciseName)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return '$slug-report-${DateFormat('yyyy-MM-dd').format(when)}.pdf';
  }

  /// The PDF written to [dir] under [fileName].
  Future<File> writeTo(Directory dir, VideoReport report, {ui.Image? thumbnail, DateTime? madeAt}) async {
    final when = madeAt ?? DateTime.now();
    final bytes = await build(report, thumbnail: thumbnail, madeAt: when);
    final f = File('${dir.path}/${fileName(report, when)}');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  /// Decode a thumbnail file for the header; null if there is none or it is unreadable.
  static Future<ui.Image?> loadThumbnail(File? f) async {
    if (f == null || !f.existsSync() || f.lengthSync() == 0) return null;
    try {
      final codec = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 360);
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }
}

class _Rendered {
  final ui.Image image;
  final double width;
  final double height;
  _Rendered(this.image, this.width, this.height);
}

class _Header extends StatelessWidget {
  final VideoReport report;
  final ui.Image? thumbnail;
  final DateTime madeAt;
  const _Header({required this.report, required this.thumbnail, required this.madeAt});

  @override
  Widget build(BuildContext context) {
    final name = report.exerciseName.isEmpty ? 'Your set' : report.exerciseName;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(colors: [Color(0xFF151A10), Color(0xFF0F1218)]),
        border: Border.all(color: const Color(0xFF26301A)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: kVideoLime, borderRadius: BorderRadius.circular(6)),
                    child: Text('BEFIT AI',
                        style: GoogleFonts.poppins(
                            fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1, color: const Color(0xFF0A0C12))),
                  ),
                  const SizedBox(width: 8),
                  Text('VIDEO REPORT',
                      style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: kVideoDim)),
                ]),
                const SizedBox(height: 10),
                Text(name,
                    style: GoogleFonts.poppins(fontSize: 24, height: 1.1, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 6),
                Text(
                  '${DateFormat('d MMMM y, HH:mm').format(madeAt)} · ${report.repCount} rep${report.repCount == 1 ? '' : 's'} · one phone camera',
                  style: GoogleFonts.inter(fontSize: 11.5, color: Colors.white70),
                ),
              ],
            ),
          ),
          if (thumbnail != null) ...[
            const SizedBox(width: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 92,
                height: 92,
                child: RawImage(image: thumbnail, fit: BoxFit.cover),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final int page;
  final int of;
  const _Footer({required this.page, required this.of});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: Text('Measured from one phone camera. General fitness guidance, not medical advice.',
                style: GoogleFonts.inter(fontSize: 9, color: kVideoDim)),
          ),
          Text('$page / $of', style: GoogleFonts.inter(fontSize: 9, fontWeight: FontWeight.w600, color: kVideoDim)),
        ],
      );
}
